-- ================================================================ Caudal: etiquetas y respuestas desde el aviso
-- Dos cosas:
--
--   1. ETIQUETAR amigos en una historia o en tu nota musical (como en Instagram). Solo se etiqueta a
--      amigos, sin bloqueos de por medio, como mucho 10 por historia y 5 por nota. Quien ve la historia
--      o la nota ve a quién etiquetaron solo si puede ver el perfil social de esa persona (así un menor
--      etiquetado no sale ante desconocidos). La persona etiquetada recibe un aviso («Beto te etiquetó
--      en su historia»), al instante si tiene el aviso al instante encendido.
--      publicar_historia y publicar_nota ganan un parámetro final opcional p_etiquetas (nombres de
--      usuario). Las apps instaladas siguen llamándolas igual que antes (sin ese parámetro).
--
--   2. Mensajes como en WhatsApp: novedades_dispositivo_v4 = v3 + en cada chat y grupo sin leer la foto
--      y los últimos mensajes (para la notificación con la conversación) + las etiquetas nuevas.
--      responder_desde_aviso y leer_desde_aviso: responder o marcar como leído desde la notificación,
--      sin abrir la app, solo con el token del dispositivo (el mismo que ya lee los avisos). Aplican las
--      mismas reglas que la app (amigos, bloqueos, silenciados en grupos...) porque se hacen «como» esa
--      persona.
--
-- No cambia novedades_dispositivo, _v2 ni _v3 (las usan las apps instaladas). Se pega entero en el SQL
-- Editor DESPUÉS de historias.sql, likes_respuestas.sql y notificaciones_v2.sql. Se puede ejecutar de
-- nuevo sin romper nada. Pruebas: supabase/pruebas/etiquetas_y_respuestas.prueba.mjs.

-- ---------------------------------------------------------------- 1. tabla de etiquetas
create table if not exists public.etiquetas (
    id        bigint generated always as identity primary key,
    historia  bigint references public.historias (id) on delete cascade,
    nota      bigint references public.notas_perfil (id) on delete cascade,
    de        uuid not null references auth.users (id) on delete cascade,
    para      uuid not null references auth.users (id) on delete cascade,
    creado    timestamptz not null default now(),
    check ((historia is null) <> (nota is null)),
    check (de <> para)
);
create unique index if not exists etiquetas_historia_para on public.etiquetas (historia, para) where historia is not null;
create unique index if not exists etiquetas_nota_para on public.etiquetas (nota, para) where nota is not null;
create index if not exists etiquetas_para on public.etiquetas (para, id desc);

alter table public.etiquetas enable row level security;
revoke all on public.etiquetas from anon, authenticated;

-- Guarda las etiquetas de lo que acaba de publicar quien llama. Se queda solo con amigos sin bloqueo
-- (los demás nombres se ignoran) y avisa al instante a cada etiquetado. Ayuda interna.
create or replace function public.etiquetar(p_historia bigint, p_nota bigint, p_usuarios text[], p_tope int)
returns void language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    u uuid;
begin
    if yo is null or p_usuarios is null or cardinality(p_usuarios) = 0 then return; end if;
    for u in
        select p.id from public.perfiles p
         where lower(p.usuario) in (select distinct lower(btrim(ltrim(x, '@')))
                                      from unnest(p_usuarios[1:30]) x where btrim(coalesce(x, '')) <> '')
           and p.id <> yo
           and public.son_amigos(yo, p.id) and not public.bloqueo_entre(yo, p.id)
         order by p.usuario
         limit greatest(p_tope, 0)
    loop
        insert into public.etiquetas (historia, nota, de, para) values (p_historia, p_nota, yo, u)
        on conflict do nothing;
        perform public.aviso_al_instante(u);
    end loop;
end $$;

-- A quién etiquetaron, tal como lo ve quien llama: [{usuario, nombre, foto_url}].
create or replace function public.etiquetas_json(p_historia bigint, p_nota bigint)
returns jsonb language sql stable security definer set search_path = public as $$
    select coalesce(jsonb_agg(jsonb_build_object('usuario', p.usuario,
                                                 'nombre', coalesce(nullif(p.nombre, ''), p.usuario),
                                                 'foto_url', coalesce(p.foto_url, ''))
                              order by e.id), '[]'::jsonb)
      from public.etiquetas e join public.perfiles p on p.id = e.para
     where ((p_historia is not null and e.historia = p_historia) or (p_nota is not null and e.nota = p_nota))
       and (e.para = auth.uid() or public.perfil_social_visible(e.para))
       and not public.bloqueo_entre(e.de, e.para);
$$;

-- ---------------------------------------------------------------- 2. historias y notas con etiquetas
-- historia_json / nota_json: lo de siempre + `etiquetas`.
create or replace function public.historia_json(h public.historias)
returns jsonb language sql stable security definer set search_path = public as $$
    select jsonb_build_object(
        'id', h.id, 'cancion', h.cancion, 'inicio', h.inicio, 'largo', 15, 'texto', h.texto,
        'emoji', h.emoji, 'estilo', h.estilo, 'letra', h.letra, 'creado', h.creado, 'vence', h.vence,
        'es_mia', h.user_id = auth.uid(),
        'vista', h.user_id = auth.uid()
                 or exists (select 1 from public.historias_vistas v where v.historia = h.id and v.quien = auth.uid()),
        'etiquetas', public.etiquetas_json(h.id, null))
    || case when h.user_id = auth.uid() then jsonb_build_object(
        'vistas', (select count(*)::int from public.historias_vistas v
                    where v.historia = h.id and not public.bloqueo_entre(v.quien, h.user_id)))
       else '{}'::jsonb end;
$$;

create or replace function public.nota_json(n public.notas_perfil)
returns jsonb language sql stable security definer set search_path = public as $$
    select jsonb_build_object(
        'id', n.id, 'cancion', n.cancion, 'texto', n.texto, 'creado', n.creado, 'vence', n.vence,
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

-- publicar_historia con p_etiquetas. Se cambia la firma (se borra la de 6 parámetros): con las dos a la
-- vez, PostgREST no sabría cuál usar cuando una app vieja manda solo los 6 de siempre.
drop function if exists public.publicar_historia(jsonb, integer, text, text, text, jsonb);
create or replace function public.publicar_historia(p_cancion jsonb, p_inicio integer default 0,
    p_texto text default '', p_emoji text default null, p_estilo text default 'portada',
    p_letra jsonb default '[]'::jsonb, p_etiquetas text[] default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    c jsonb := public.perfil_cancion_limpia(p_cancion);
    t text := left(btrim(regexp_replace(coalesce(p_texto, ''), '\s+', ' ', 'g')), 80);
    e text := nullif(btrim(coalesce(p_emoji, '')), '');
    est text := lower(btrim(coalesce(p_estilo, '')));
    hoy date := (now() at time zone 'America/Lima')::date;
    hechas int;
    h public.historias;
begin
    if yo is null then raise exception 'Inicia sesión para publicar una historia.'; end if;
    if c is null then raise exception 'Elige una canción para tu historia.'; end if;
    -- lo caducado se va (lo mío ya, lo de todos pasado un día)
    delete from public.historias where user_id = yo and vence <= now();
    delete from public.historias where vence < now() - interval '1 day';
    if (select count(*) from public.historias where user_id = yo and vence > now()) >= 10 then
        raise exception 'Ya tienes 10 historias activas. Borra una o espera a que alguna caduque.';
    end if;
    select publicadas into hechas from public.historias_dia where user_id = yo and dia = hoy for update;
    if coalesce(hechas, 0) >= 20 then
        raise exception 'Hoy ya publicaste muchas historias. Prueba mañana.';
    end if;
    if e is not null and not (e = any(public.historia_emojis())) then e := null; end if;
    if not (est = any(public.historia_estilos())) then est := 'portada'; end if;
    insert into public.historias (user_id, cancion, inicio, texto, emoji, estilo, letra)
    values (yo, c, least(greatest(coalesce(p_inicio, 0), 0), 600), t, e, est, public.historia_letra_limpia(p_letra))
    returning * into h;
    insert into public.historias_dia (user_id, dia, publicadas) values (yo, hoy, 1)
    on conflict (user_id, dia) do update set publicadas = public.historias_dia.publicadas + 1;
    delete from public.historias_dia where user_id = yo and dia < hoy - 2;
    perform public.etiquetar(h.id, null, p_etiquetas, 10);
    return public.historia_json(h);
end $$;

drop function if exists public.publicar_nota(jsonb, text);
create or replace function public.publicar_nota(p_cancion jsonb, p_texto text default '', p_etiquetas text[] default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    c jsonb := public.perfil_cancion_limpia(p_cancion);
    t text := left(btrim(regexp_replace(coalesce(p_texto, ''), '\s+', ' ', 'g')), 60);
    hoy date := (now() at time zone 'America/Lima')::date;
    vieja public.notas_perfil;
    n public.notas_perfil;
    cambios int := 1;
begin
    if yo is null then raise exception 'Inicia sesión para publicar una nota.'; end if;
    if c is null then raise exception 'Elige una canción para tu nota.'; end if;
    select * into vieja from public.notas_perfil where user_id = yo for update;
    if vieja.id is not null and vieja.dia = hoy then
        cambios := vieja.cambios_dia + 1;
        if cambios > 20 then raise exception 'Hoy ya cambiaste tu nota muchas veces. Prueba mañana.'; end if;
    end if;
    delete from public.notas_perfil where user_id = yo;   -- sus reacciones y etiquetas se van con ella
    insert into public.notas_perfil (user_id, cancion, texto, cambios_dia, dia)
    values (yo, c, btrim(t), cambios, hoy) returning * into n;
    perform set_config('caudal.perfil_social_interno', '1', true);
    update public.perfiles set nota_alguna_vez = true where id = yo and not nota_alguna_vez;
    perform set_config('caudal.perfil_social_interno', '', true);
    perform public.revisar_perfil_completo_de(yo);
    perform public.etiquetar(null, n.id, p_etiquetas, 5);
    return public.nota_json(n);
end $$;

-- ---------------------------------------------------------------- 3. hacerse pasar por el dueño del token
-- Para responder desde el aviso se usan las funciones de siempre (grupo_enviar, marcar_leido...), que leen
-- quién llama de auth.uid(): aquí se pone esa persona solo para lo que queda de esta petición.
create or replace function public.aviso_como(p_token uuid)
returns uuid language plpgsql volatile security definer set search_path = public as $$
declare yo uuid;
begin
    select user_id into yo from public.dispositivos_aviso where token = p_token;
    if yo is null then raise exception 'Este teléfono ya no tiene la sesión abierta en Caudal.'; end if;
    update public.dispositivos_aviso set usado = now() where token = p_token;
    perform set_config('request.jwt.claim.sub', yo::text, true);
    perform set_config('request.jwt.claims', jsonb_build_object('sub', yo, 'role', 'authenticated')::text, true);
    return yo;
end $$;

-- Responde a un chat (p_tipo 'chat', p_id = id del chat) o a un grupo ('grupo', p_id = id del grupo)
-- desde la notificación. Devuelve {ok, id}. Lanza un error legible si no se puede.
create or replace function public.responder_desde_aviso(p_token uuid, p_tipo text, p_id text, p_texto text)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := public.aviso_como(p_token);
    t text := left(btrim(replace(coalesce(p_texto, ''), E'\r', '')), 2000);
    c public.chats;
    m bigint;
    g jsonb;
begin
    if t = '' then raise exception 'Escribe algo para responder.'; end if;
    if p_tipo = 'chat' then
        select * into c from public.chats where id = p_id::uuid and yo in (a, b);
        if c.id is null then raise exception 'Ese chat ya no está.'; end if;
        if not public.son_amigos(c.a, c.b) or public.hay_bloqueo(c.a, c.b) then
            raise exception 'Ya no pueden escribirse.';
        end if;
        if (select count(*) from public.mensajes
             where autor = yo and creado > now() - interval '1 minute') >= 30 then
            raise exception 'Mandaste muchos mensajes seguidos. Espera un momento.';
        end if;
        insert into public.mensajes (chat, autor, texto, creado)
        values (c.id, yo, t, clock_timestamp()) returning id into m;
        perform public.marcar_leido(c.id);
        return jsonb_build_object('ok', true, 'id', m);
    elsif p_tipo = 'grupo' then
        g := public.grupo_enviar(p_id::uuid, t);
        perform public.grupo_leido(p_id::uuid);
        return jsonb_build_object('ok', true, 'id', g ->> 'id');
    end if;
    raise exception 'No se puede responder a esto.';
end $$;

-- «Marcar como leído» desde la notificación.
create or replace function public.leer_desde_aviso(p_token uuid, p_tipo text, p_id text)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare yo uuid := public.aviso_como(p_token);
begin
    if p_tipo = 'chat' then
        perform public.marcar_leido(p_id::uuid);
    elsif p_tipo = 'grupo' then
        if exists (select 1 from public.grupo_miembros where grupo = p_id::uuid and user_id = yo) then
            perform public.grupo_leido(p_id::uuid);
        end if;
    end if;
    return jsonb_build_object('ok', true);
end $$;

-- ---------------------------------------------------------------- 4. novedades_dispositivo_v4
-- v3 + en cada chat: `foto_url` del otro y `recientes` (hasta 6 mensajes sin leer, del más viejo al más
-- nuevo: {texto, ms}); en cada grupo: `recientes` con {autor, foto_url, texto, ms}; y `etiquetas` nuevas
-- [{id, tipo: historia|nota, usuario, nombre, foto_url}] con su cursor (`cursores.etiquetas`).
create or replace function public.aviso_texto_mensaje(n public.mensajes)
returns text language sql stable as $$
    select left(case when n.pista is not null and n.pista ? 'historia' then '↪ Respondió a tu historia'
                     when n.pista is not null and n.pista ? 'nota' then '↪ Respondió a tu nota'
                     when n.pista is not null then '♪ ' || coalesce(n.pista ->> 'titulo', 'Una canción')
                     when n.lista is not null then 'Te compartió una lista'
                     else n.texto end, 300)
$$;

create or replace function public.novedades_dispositivo_v4(p_token uuid, p_desde jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    r jsonb;
    yo uuid;
    d jsonb := case when jsonb_typeof(p_desde) = 'object' then p_desde else '{}'::jsonb end;
    c_et bigint;
    et jsonb := '[]'::jsonb;
    men jsonb := '[]'::jsonb;
    gru jsonb := '[]'::jsonb;
    x jsonb;
begin
    r := public.novedades_dispositivo_v3(p_token, p_desde);
    if r is null then return null; end if;
    select user_id into yo from public.dispositivos_aviso where token = p_token;
    if yo is null then return r; end if;

    -- chats: la foto del otro y los últimos mensajes sin leer
    for x in select value from jsonb_array_elements(coalesce(r -> 'mensajes', '[]'::jsonb)) loop
        men := men || jsonb_build_array(x || jsonb_build_object(
            'foto_url', (select coalesce(p.foto_url, '') from public.chats c
                           join public.perfiles p on p.id = case when c.a = yo then c.b else c.a end
                          where c.id = (x ->> 'chat')::uuid),
            'recientes', coalesce((
                select jsonb_agg(jsonb_build_object('texto', z.t, 'ms', z.ms) order by z.id)
                  from (select n.id, public.aviso_texto_mensaje(n) as t,
                               (extract(epoch from n.creado) * 1000)::bigint as ms
                          from public.mensajes n join public.chats c on c.id = n.chat
                         where n.chat = (x ->> 'chat')::uuid and n.autor <> yo
                           and n.creado > case when c.a = yo then c.leido_a else c.leido_b end
                         order by n.id desc limit 6) z), '[]'::jsonb)));
    end loop;

    -- grupos: los últimos mensajes sin leer, con autor y foto
    for x in select value from jsonb_array_elements(coalesce(r -> 'grupos', '[]'::jsonb)) loop
        gru := gru || jsonb_build_array(x || jsonb_build_object(
            'recientes', coalesce((
                select jsonb_agg(jsonb_build_object('autor', z.autor, 'foto_url', z.foto, 'texto', z.t, 'ms', z.ms)
                                 order by z.id)
                  from (select m.id, coalesce(nullif(p.nombre, ''), p.usuario) as autor,
                               coalesce(p.foto_url, '') as foto,
                               left(case when m.audio is not null then '🎤 Nota de voz'
                                         when m.pista is not null then '♪ ' || coalesce(m.pista ->> 'titulo', 'Una canción')
                                         else m.texto end, 300) as t,
                               (extract(epoch from m.creado) * 1000)::bigint as ms
                          from public.grupo_mensajes m
                          join public.grupo_miembros gm on gm.grupo = m.grupo and gm.user_id = yo
                          join public.perfiles p on p.id = m.autor
                         where m.grupo = (x ->> 'grupo')::uuid and m.creado > gm.leido
                           and m.autor is distinct from yo and not m.oculto
                           and not public.bloqueo_entre(yo, m.autor)
                         order by m.id desc limit 6) z), '[]'::jsonb)));
    end loop;

    -- etiquetas nuevas (la primera vez solo se toma el punto de partida)
    begin c_et := (d ->> 'etiquetas')::bigint; exception when others then c_et := null; end;
    if c_et is not null then
        select coalesce(jsonb_agg(jsonb_build_object('id', z.id, 'tipo', z.tipo, 'usuario', z.usuario,
                                                     'nombre', z.nombre, 'foto_url', z.foto) order by z.id), '[]'::jsonb),
               greatest(coalesce(max(z.id), c_et), c_et)
          into et, c_et
          from (select e.id, case when e.historia is not null then 'historia' else 'nota' end as tipo,
                       p.usuario, coalesce(nullif(p.nombre, ''), p.usuario) as nombre, coalesce(p.foto_url, '') as foto
                  from public.etiquetas e join public.perfiles p on p.id = e.de
                 where e.para = yo and e.id > c_et and not public.bloqueo_entre(yo, e.de)
                 order by e.id limit 20) z;
    else
        select coalesce(max(id), 0) into c_et from public.etiquetas where para = yo;
    end if;

    return r || jsonb_build_object(
        'mensajes', men,
        'grupos', gru,
        'etiquetas', et,
        'cursores', coalesce(r -> 'cursores', '{}'::jsonb) || jsonb_build_object('etiquetas', c_et));
end $$;

-- ---------------------------------------------------------------- 5. aviso al instante de las etiquetas
-- (etiquetar ya hace el ping; esto es por si alguien inserta a mano)

-- ---------------------------------------------------------------- 6. permisos
revoke execute on function public.publicar_historia(jsonb, integer, text, text, text, jsonb, text[]) from public, anon;
grant execute on function public.publicar_historia(jsonb, integer, text, text, text, jsonb, text[]) to authenticated;
revoke execute on function public.publicar_nota(jsonb, text, text[]) from public, anon;
grant execute on function public.publicar_nota(jsonb, text, text[]) to authenticated;
revoke execute on function public.novedades_dispositivo_v4(uuid, jsonb) from public;
grant execute on function public.novedades_dispositivo_v4(uuid, jsonb) to anon, authenticated;
revoke execute on function public.responder_desde_aviso(uuid, text, text, text) from public;
grant execute on function public.responder_desde_aviso(uuid, text, text, text) to anon, authenticated;
revoke execute on function public.leer_desde_aviso(uuid, text, text) from public;
grant execute on function public.leer_desde_aviso(uuid, text, text) to anon, authenticated;
do $$
declare f text;
begin
    -- ayudas internas: nadie las llama desde la app
    foreach f in array array[
        'etiquetar(bigint, bigint, text[], integer)', 'aviso_como(uuid)', 'aviso_texto_mensaje(public.mensajes)']
    loop
        execute format('revoke execute on function public.%s from public, anon, authenticated', f);
    end loop;
end $$;
grant execute on function public.etiquetas_json(bigint, bigint) to authenticated;
