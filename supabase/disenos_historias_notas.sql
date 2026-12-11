-- ================================================================ Caudal: diseños de historias y notas
-- Las historias ganan 10 diseños nuevos (además de la carátula y los 6 degradados de siempre) y las notas
-- musicales pasan a tener diseño propio que elige quien la publica.
--
--   Historias: vinilo, neon, cristal, polaroid, ecualizador, cassette, minimal, holograma, revista, ondas.
--   Notas:     clasica (la de siempre), degradado, neon, cristal, vinilo, pastel, noche, fuego, holograma, minimal.
--
-- Las apps viejas no conocen los diseños nuevos: dibujan su estilo por defecto (la carátula / la nota de
-- siempre), así que nada se rompe. publicar_nota gana p_estilo (opcional, al final).
-- Va DESPUÉS de etiquetas_y_respuestas.sql. Se puede ejecutar de nuevo sin romper nada.
-- Pruebas: supabase/pruebas/etiquetas_y_respuestas.prueba.mjs (sección «Diseños»).

-- ---------------------------------------------------------------- historias
create or replace function public.historia_estilos()
returns text[] language sql immutable as $$
    select array['portada', 'aurora', 'atardecer', 'sakura', 'oceano', 'bosque', 'medianoche',
                 'vinilo', 'neon', 'cristal', 'polaroid', 'ecualizador', 'cassette', 'minimal', 'holograma',
                 'revista', 'ondas']
$$;

-- ---------------------------------------------------------------- notas
create or replace function public.nota_estilos()
returns text[] language sql immutable as $$
    select array['clasica', 'degradado', 'neon', 'cristal', 'vinilo', 'pastel', 'noche', 'fuego', 'holograma', 'minimal']
$$;

alter table public.notas_perfil add column if not exists estilo text not null default 'clasica';
alter table public.notas_perfil drop constraint if exists notas_perfil_estilo_valido;
alter table public.notas_perfil add constraint notas_perfil_estilo_valido check (estilo = any(public.nota_estilos()));

create or replace function public.nota_json(n public.notas_perfil)
returns jsonb language sql stable security definer set search_path = public as $$
    select jsonb_build_object(
        'id', n.id, 'cancion', n.cancion, 'texto', n.texto, 'creado', n.creado, 'vence', n.vence,
        'estilo', n.estilo,
        'es_mia', n.user_id = auth.uid(),
        'mi_reaccion', (select r.emoji from public.notas_reacciones r where r.nota = n.id and r.quien = auth.uid()),
        'total_reacciones', (select count(*)::int from public.notas_reacciones r
                              where r.nota = n.id and not public.bloqueo_entre(r.quien, n.user_id)),
        'reacciones', case when n.user_id = auth.uid() then coalesce((
            select jsonb_agg(jsonb_build_object('usuario', p.usuario, 'nombre', p.nombre, 'foto_url', p.foto_url,
                                                'emoji', r.emoji) order by r.creado desc)
              from public.notas_reacciones r join public.perfiles p on p.id = r.quien
             where r.nota = n.id and not public.bloqueo_entre(r.quien, n.user_id)), '[]'::jsonb)
            else '[]'::jsonb end,
        'etiquetas', public.etiquetas_json(null, n.id))
$$;

drop function if exists public.publicar_nota(jsonb, text, text[]);
create or replace function public.publicar_nota(p_cancion jsonb, p_texto text default '', p_etiquetas text[] default null,
    p_estilo text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    c jsonb := public.perfil_cancion_limpia(p_cancion);
    t text := left(btrim(regexp_replace(coalesce(p_texto, ''), '\s+', ' ', 'g')), 60);
    est text := lower(btrim(coalesce(p_estilo, '')));
    hoy date := (now() at time zone 'America/Lima')::date;
    vieja public.notas_perfil;
    n public.notas_perfil;
    cambios int := 1;
begin
    if yo is null then raise exception 'Inicia sesión para publicar una nota.'; end if;
    if c is null then raise exception 'Elige una canción para tu nota.'; end if;
    if not (est = any(public.nota_estilos())) then est := 'clasica'; end if;
    select * into vieja from public.notas_perfil where user_id = yo for update;
    if vieja.id is not null and vieja.dia = hoy then
        cambios := vieja.cambios_dia + 1;
        if cambios > 20 then raise exception 'Hoy ya cambiaste tu nota muchas veces. Prueba mañana.'; end if;
    end if;
    delete from public.notas_perfil where user_id = yo;   -- sus reacciones y etiquetas se van con ella
    insert into public.notas_perfil (user_id, cancion, texto, cambios_dia, dia, estilo)
    values (yo, c, btrim(t), cambios, hoy, est) returning * into n;
    perform set_config('caudal.perfil_social_interno', '1', true);
    update public.perfiles set nota_alguna_vez = true where id = yo and not nota_alguna_vez;
    perform set_config('caudal.perfil_social_interno', '', true);
    perform public.revisar_perfil_completo_de(yo);
    perform public.etiquetar(null, n.id, p_etiquetas, 5);
    return public.nota_json(n);
end $$;

revoke execute on function public.publicar_nota(jsonb, text, text[], text) from public, anon;
grant execute on function public.publicar_nota(jsonb, text, text[], text) to authenticated;
grant execute on function public.nota_estilos() to anon, authenticated;
