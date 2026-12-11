-- ================================================================ Caudal: perfil v2
-- Lo que necesita el perfil rediseñado (app y escritorio):
--
--   1. La música que suena SOLA al entrar a un perfil es solo de donadores. perfil_social(text) añade:
--        · 'suena_sola'    true solo si el DUEÑO del perfil tiene beneficios vigentes (es_premium:
--                          donador, fundador, moderador o pase de prueba), hay presentación y quien mira
--                          no es el dueño. En cualquier otro caso, false: la app solo ofrece un botón.
--        · 'dueno_premium' si el dueño tiene beneficios ahora (lo mismo que decide lo de arriba).
--        · 'amigos'        cuántos amigos tiene (para la fila de cifras del perfil).
--      La canción de fondo de donador (cancion_perfil_donador) ya no se entrega sin beneficios: no cambia.
--      Todo lo demás de perfil_social queda IGUAL (misma firma, mismas claves y mismas reglas de quién ve).
--   2. Reportar un perfil (menú «⋯»): reportar_perfil(p_usuario, p_motivo). Uno por persona y perfil (si se
--      repite, se actualiza el motivo), como mucho 20 reportes por hora, nunca el propio y nunca sin sesión.
--      Lo lee el equipo de Caudal con perfiles_reportados().
--
-- ORDEN: se pega DESPUÉS de perfil_social.sql (y de premium.sql / titulo_moderador.sql, que definen
-- es_premium). Si algún día se vuelve a pegar perfil_social.sql, hay que volver a pegar este archivo
-- (perfil_social.sql trae la versión anterior de la función, sin las claves nuevas; la app nueva, sin ellas,
-- simplemente no deja sonar nada solo). Se puede ejecutar de nuevo sin romper nada.
-- Pruebas: supabase/pruebas/perfil_v2.prueba.mjs.

-- ---------------------------------------------------------------- 1. perfil_social con 'suena_sola'
create or replace function public.perfil_social(p_usuario text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    p public.perfiles;
    l public.logros;
    n public.notas_perfil;
    propio boolean;
    amigo boolean;
    premium boolean;
    pres jsonb;
    vit jsonb := '[]'::jsonb;
    x jsonb;
    li public.listas;
    racha jsonb := null;
    res jsonb;
begin
    if yo is null then return null; end if;
    select * into p from public.perfiles where usuario = lower(btrim(coalesce(p_usuario, '')));
    if p.id is null or not public.perfil_social_visible(p.id) then return null; end if;
    propio := p.id = yo;
    amigo := not propio and public.son_amigos(yo, p.id);
    premium := coalesce(public.es_premium(p.id), false);

    select * into n from public.notas_perfil where user_id = p.id and vence > now();

    pres := p.presentacion;
    -- sin presentación elegida, quien puede ver la portada de donador oye esa canción
    if pres is null and (propio or amigo) and premium and p.portada_cancion is not null then
        pres := public.perfil_cancion_limpia(p.portada_cancion);
        if pres is not null then pres := pres || jsonb_build_object('inicio', 0, 'de_portada', true); end if;
    end if;

    if propio or p.mostrar_top then
        select * into l from public.logros where user_id = p.id;
        if l.user_id is not null then
            racha := jsonb_build_object(
                'actual', public.racha_en_curso(l.dias),
                'record', greatest(coalesce((l.contadores ->> 'racha_max')::int, 0), public.racha_en_curso(l.dias)));
        end if;
    end if;

    for x in select value from jsonb_array_elements(coalesce(p.vitrina_musica, '[]'::jsonb)) loop
        if x ->> 'tipo' = 'lista' then
            select * into li from public.listas where id = (x ->> 'id')::uuid and user_id = p.id;
            continue when li.id is null or (not propio and not li.publica);
            vit := vit || jsonb_build_array(jsonb_build_object(
                'tipo', 'lista', 'id', li.id, 'nombre', li.nombre, 'publica', li.publica,
                'total', (select count(*)::int from public.lista_items i where i.lista_id = li.id),
                'miniatura', coalesce((select coalesce(i.datos ->> 'miniatura', i.datos ->> 'portada', '')
                                         from public.lista_items i where i.lista_id = li.id
                                        order by i.orden, i.agregada limit 1), '')));
        else
            vit := vit || jsonb_build_array(x);
        end if;
    end loop;

    res := jsonb_build_object(
        'es_mio', propio,
        'nota', case when n.id is null then null else public.nota_json(n) end,
        'presentacion', pres,
        'racha', racha,
        'animo', case when p.animo_emoji is null then null
                      else jsonb_build_object('emoji', p.animo_emoji, 'color', p.animo_color) end,
        'vitrina', vit,
        'mural_abierto', p.mural_abierto,
        'puedo_escribir_mural', amigo and p.mural_abierto,
        'cumple_hoy', case when propio or amigo then public.cumple_es_hoy(p.id) else false end,
        'completo', p.perfil_completo is not null,
        'aro', p.perfil_completo is not null and p.usar_aro_completo,
        -- perfil v2
        'dueno_premium', premium,
        'suena_sola', premium and pres is not null and not propio,
        'amigos', (select count(*)::int from public.amistades a
                    where a.estado = 'aceptada' and (a.de = p.id or a.para = p.id)));
    if propio then
        res := res || jsonb_build_object(
            'pasos', public.perfil_pasos(p),
            'ocultar_visitas', p.ocultar_visitas,
            'usar_aro_completo', p.usar_aro_completo);
    end if;
    return res;
end $$;

revoke execute on function public.perfil_social(text) from public, anon;
grant execute on function public.perfil_social(text) to authenticated;

-- ---------------------------------------------------------------- 2. reportar un perfil
create table if not exists public.perfil_reportes (
    perfil  uuid not null references auth.users (id) on delete cascade,
    quien   uuid not null references auth.users (id) on delete cascade,
    motivo  text not null default '' check (char_length(motivo) <= 200),
    creado  timestamptz not null default now(),
    primary key (perfil, quien),
    check (perfil <> quien)
);
create index if not exists perfil_reportes_quien on public.perfil_reportes (quien, creado);
-- sin políticas: nadie la lee ni la escribe directo, solo con las funciones de abajo
alter table public.perfil_reportes enable row level security;
revoke all on table public.perfil_reportes from anon, authenticated;

create or replace function public.reportar_perfil(p_usuario text, p_motivo text default '')
returns text language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    p public.perfiles;
    motivo text := left(btrim(coalesce(p_motivo, '')), 200);
begin
    if yo is null then raise exception 'Inicia sesión para reportar.'; end if;
    select * into p from public.perfiles where usuario = lower(btrim(coalesce(p_usuario, '')));
    if p.id is null then raise exception 'No encontramos ese perfil.'; end if;
    if p.id = yo then raise exception 'No puedes reportar tu propio perfil.'; end if;
    -- un reporte repetido solo actualiza el motivo (no cuenta para el límite)
    if not exists (select 1 from public.perfil_reportes where perfil = p.id and quien = yo)
       and (select count(*) from public.perfil_reportes
             where quien = yo and creado > now() - interval '1 hour') >= 20 then
        raise exception 'Ya enviaste muchos reportes. Espera un rato y vuelve a intentarlo.';
    end if;
    insert into public.perfil_reportes (perfil, quien, motivo)
    values (p.id, yo, motivo)
    on conflict (perfil, quien) do update set motivo = excluded.motivo;
    return 'Gracias por avisar. El equipo de Caudal revisará este perfil.';
end $$;

-- Para el equipo de Caudal (fundador_caudal o moderador): los perfiles con reportes, los más reportados primero.
create or replace function public.perfiles_reportados()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
    if auth.uid() is null or not exists (select 1 from public.titulos_especiales
                                          where user_id = auth.uid()
                                            and titulo in ('fundador_caudal', 'moderador_caudal')) then
        raise exception 'Solo el equipo de Caudal puede ver esto.';
    end if;
    return coalesce((
        select jsonb_agg(jsonb_build_object('usuario', p.usuario, 'nombre', p.nombre, 'reportes', x.n,
                                            'motivos', x.motivos, 'ultimo', x.ultimo)
                         order by x.n desc, x.ultimo desc)
          from (select perfil, count(*)::int as n, jsonb_agg(motivo order by creado desc) as motivos,
                       max(creado) as ultimo
                  from public.perfil_reportes group by perfil) x
          join public.perfiles p on p.id = x.perfil), '[]'::jsonb);
end $$;

revoke execute on function public.reportar_perfil(text, text), public.perfiles_reportados() from public, anon;
grant execute on function public.reportar_perfil(text, text), public.perfiles_reportados() to authenticated;
