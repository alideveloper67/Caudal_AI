-- ================================================================ Caudal: notificaciones v2 (sin Firebase)
-- Amplía las notificaciones con la app cerrada (notificaciones_dispositivo.sql) y añade el aviso «al instante».
--
--   1. novedades_dispositivo_v2(token, desde): lo mismo que novedades_dispositivo (solicitudes y chats sin
--      leer) MÁS: me gusta a tu perfil, reacciones a tu nota musical, canciones nuevas en tu mural,
--      mensajes y menciones (@usuario) en tus grupos y el resumen semanal de tu perfil (domingo desde las
--      18:00 y lunes, hora de Lima). Lo llaman el revisor de Android (WorkManager), el servicio «Avisos al
--      instante» y la app abierta. Sin sesión: solo con el token del dispositivo.
--      `desde` son los cursores que devolvió la llamada anterior (`cursores`); la primera vez (sin cursor)
--      no devuelve nada viejo de lo nuevo: solo arranca el cursor, para no llenar el teléfono de avisos.
--   2. Aviso al instante: cuando pasa algo que avisa (mensaje, solicitud, me gusta, reacción, mural,
--      grupo) un disparador manda por Supabase Realtime (Broadcast) un ping VACÍO al tema de cada
--      dispositivo de esa persona. El tema sale de un hash del token del dispositivo (no se adivina) y el
--      ping no lleva nombres ni textos: el teléfono, al oírlo, llama a novedades_dispositivo_v2.
--      Si Realtime falla, los disparadores no hacen fallar nada (y el revisor de 15 min sigue).
--
-- NO cambia novedades_dispositivo (las apps instaladas la usan). Todo se respeta con bloqueos (en
-- cualquier sentido): quien está bloqueado no genera avisos ni sale en ellos.
--
-- Se pega entero en el SQL Editor de Supabase DESPUÉS de esquema.sql, social.sql, grupos.sql,
-- perfil_social.sql y notificaciones_dispositivo.sql. Se puede ejecutar de nuevo sin romper nada.
-- Pruebas: supabase/pruebas/notificaciones_v2.prueba.mjs.

-- ---------------------------------------------------------------- tema de Realtime de un dispositivo
-- 'av-' + sha256 de «caudal-aviso:<token>» en hexadecimal. El teléfono calcula lo mismo (ConexionAtenta.kt).
create or replace function public.aviso_tema(p_token uuid)
returns text language sql immutable as $$
    select 'av-' || encode(sha256(convert_to('caudal-aviso:' || lower(p_token::text), 'UTF8')), 'hex')
$$;

-- Manda el ping a todos los dispositivos de una persona. Nunca falla (sin Realtime no pasa nada).
create or replace function public.aviso_al_instante(p_user uuid)
returns void language plpgsql volatile security definer set search_path = public as $$
declare t uuid;
begin
    if p_user is null then return; end if;
    for t in select token from public.dispositivos_aviso where user_id = p_user limit 5 loop
        begin
            perform realtime.send('{}'::jsonb, 'novedad', public.aviso_tema(t), false);
        exception when others then
            null;
        end;
    end loop;
end $$;

-- ---------------------------------------------------------------- disparadores (uno por cosa que avisa)
create or replace function public.aviso_mensaje_trg()
returns trigger language plpgsql security definer set search_path = public as $$
declare c public.chats; otro uuid;
begin
    begin
        select * into c from public.chats where id = new.chat;
        otro := case when c.a = new.autor then c.b else c.a end;
        if otro is not null and not public.bloqueo_entre(otro, new.autor) then
            perform public.aviso_al_instante(otro);
        end if;
    exception when others then null;
    end;
    return null;
end $$;
drop trigger if exists aviso_mensaje on public.mensajes;
create trigger aviso_mensaje after insert on public.mensajes
    for each row execute function public.aviso_mensaje_trg();

create or replace function public.aviso_solicitud_trg()
returns trigger language plpgsql security definer set search_path = public as $$
begin
    begin
        if new.estado = 'pendiente' and (tg_op = 'INSERT' or old.estado is distinct from 'pendiente')
           and not public.bloqueo_entre(new.para, new.de) then
            perform public.aviso_al_instante(new.para);
        end if;
    exception when others then null;
    end;
    return null;
end $$;
drop trigger if exists aviso_solicitud on public.amistades;
create trigger aviso_solicitud after insert or update of estado on public.amistades
    for each row execute function public.aviso_solicitud_trg();

create or replace function public.aviso_like_trg()
returns trigger language plpgsql security definer set search_path = public as $$
begin
    begin
        if not public.bloqueo_entre(new.a, new.quien) then
            perform public.aviso_al_instante(new.a);
        end if;
    exception when others then null;
    end;
    return null;
end $$;
drop trigger if exists aviso_like on public.likes_perfil;
create trigger aviso_like after insert on public.likes_perfil
    for each row execute function public.aviso_like_trg();

create or replace function public.aviso_reaccion_trg()
returns trigger language plpgsql security definer set search_path = public as $$
declare dueno uuid;
begin
    begin
        select user_id into dueno from public.notas_perfil where id = new.nota;
        if dueno is not null and not public.bloqueo_entre(dueno, new.quien) then
            perform public.aviso_al_instante(dueno);
        end if;
    exception when others then null;
    end;
    return null;
end $$;
drop trigger if exists aviso_reaccion on public.notas_reacciones;
create trigger aviso_reaccion after insert or update of emoji on public.notas_reacciones
    for each row execute function public.aviso_reaccion_trg();

create or replace function public.aviso_mural_trg()
returns trigger language plpgsql security definer set search_path = public as $$
begin
    begin
        if not public.bloqueo_entre(new.perfil, new.autor) then
            perform public.aviso_al_instante(new.perfil);
        end if;
    exception when others then null;
    end;
    return null;
end $$;
drop trigger if exists aviso_mural on public.mural_perfil;
create trigger aviso_mural after insert on public.mural_perfil
    for each row execute function public.aviso_mural_trg();

-- ¿El texto menciona a @usuario? (palabra completa: @ana no cuenta en @anaclara)
create or replace function public.texto_menciona(p_texto text, p_usuario text)
returns boolean language sql immutable as $$
    select coalesce(p_texto, '') <> '' and coalesce(p_usuario, '') <> ''
       and lower(p_texto) ~ ('(^|[^a-z0-9._-])@' || regexp_replace(lower(p_usuario), '([.-])', '\\\1', 'g')
                             || '($|[^a-z0-9_-]|\.($|[^a-z0-9_-]))')
$$;

-- En un grupo solo se avisa al que aún no tenía nada sin leer (el primer mensaje de una racha) o al
-- que mencionan: así un grupo de 200 personas no manda 200 pings por cada mensaje.
create or replace function public.aviso_grupo_trg()
returns trigger language plpgsql security definer set search_path = public as $$
declare u uuid;
begin
    begin
        for u in
            select m.user_id
              from public.grupo_miembros m
              join public.perfiles p on p.id = m.user_id
             where m.grupo = new.grupo and m.user_id is distinct from new.autor
               and exists (select 1 from public.dispositivos_aviso d where d.user_id = m.user_id)
               and not public.bloqueo_entre(m.user_id, new.autor)
               and (public.texto_menciona(new.texto, p.usuario)
                    or not exists (select 1 from public.grupo_mensajes x
                                    where x.grupo = new.grupo and x.id < new.id and x.creado > m.leido
                                      and x.autor is distinct from m.user_id))
             limit 500
        loop
            perform public.aviso_al_instante(u);
        end loop;
    exception when others then null;
    end;
    return null;
end $$;
drop trigger if exists aviso_grupo on public.grupo_mensajes;
create trigger aviso_grupo after insert on public.grupo_mensajes
    for each row execute function public.aviso_grupo_trg();

-- ---------------------------------------------------------------- lo que pasó (por token)
create or replace function public.novedades_dispositivo_v2(p_token uuid, p_desde jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid;
    mi_usuario text;
    d jsonb := case when jsonb_typeof(p_desde) = 'object' then p_desde else '{}'::jsonb end;
    ahora timestamptz := now();
    lima timestamp := now() at time zone 'America/Lima';
    c_likes timestamptz;
    c_reac timestamptz;
    c_mural bigint;
    likes jsonb := '[]'::jsonb;
    reac jsonb := '[]'::jsonb;
    mural jsonb := '[]'::jsonb;
    resumen jsonb := null;
    clave_semana text := null;
    n_likes int := 0;
begin
    select user_id into yo from public.dispositivos_aviso where token = p_token;
    if yo is null then
        return null;
    end if;
    update public.dispositivos_aviso set usado = ahora where token = p_token;
    select usuario into mi_usuario from public.perfiles where id = yo;

    -- cursores que llegan (si no se entienden, se toman como «sin cursor»)
    begin c_likes := (d ->> 'likes')::timestamptz; exception when others then c_likes := null; end;
    begin c_reac := (d ->> 'reacciones')::timestamptz; exception when others then c_reac := null; end;
    begin c_mural := (d ->> 'mural')::bigint; exception when others then c_mural := null; end;

    -- me gusta a mi perfil
    if c_likes is not null then
        select count(*)::int into n_likes from public.likes_perfil l
         where l.a = yo and l.creado > c_likes and not public.bloqueo_entre(yo, l.quien);
        select coalesce(jsonb_agg(jsonb_build_object('usuario', x.usuario, 'nombre', x.nombre, 'creado', x.creado)
                                  order by x.creado desc), '[]'::jsonb), coalesce(max(x.creado), c_likes)
          into likes, c_likes
          from (select p.usuario, coalesce(nullif(p.nombre, ''), p.usuario) as nombre, l.creado
                  from public.likes_perfil l join public.perfiles p on p.id = l.quien
                 where l.a = yo and l.creado > c_likes and not public.bloqueo_entre(yo, l.quien)
                 order by l.creado desc limit 20) x;
    else
        c_likes := ahora;
    end if;

    -- reacciones a mi nota (la vigente)
    if c_reac is not null then
        select coalesce(jsonb_agg(jsonb_build_object('nota', x.nota, 'usuario', x.usuario, 'nombre', x.nombre,
                                                     'emoji', x.emoji, 'creado', x.creado)
                                  order by x.creado desc), '[]'::jsonb), coalesce(max(x.creado), c_reac)
          into reac, c_reac
          from (select r.nota, p.usuario, coalesce(nullif(p.nombre, ''), p.usuario) as nombre, r.emoji, r.creado
                  from public.notas_reacciones r
                  join public.notas_perfil n on n.id = r.nota
                  join public.perfiles p on p.id = r.quien
                 where n.user_id = yo and n.vence > ahora and r.creado > c_reac
                   and not public.bloqueo_entre(yo, r.quien)
                 order by r.creado desc limit 20) x;
    else
        c_reac := ahora;
    end if;

    -- canciones nuevas en mi mural
    if c_mural is not null then
        select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'usuario', x.usuario, 'nombre', x.nombre,
                                                     'titulo', x.titulo, 'mensaje', x.mensaje,
                                                     'de_cumple', x.de_cumple) order by x.id desc), '[]'::jsonb),
               greatest(coalesce(max(x.id), c_mural), c_mural)
          into mural, c_mural
          from (select m.id, p.usuario, coalesce(nullif(p.nombre, ''), p.usuario) as nombre,
                       left(coalesce(m.cancion ->> 'titulo', ''), 80) as titulo, left(m.mensaje, 90) as mensaje,
                       m.de_cumple
                  from public.mural_perfil m join public.perfiles p on p.id = m.autor
                 where m.perfil = yo and m.id > c_mural and not m.oculto
                   and not public.bloqueo_entre(yo, m.autor)
                 order by m.id desc limit 20) x;
    else
        select coalesce(max(id), 0) into c_mural from public.mural_perfil where perfil = yo;
    end if;

    -- resumen semanal: domingo desde las 18:00 y todo el lunes (hora de Lima); una vez por semana
    if extract(isodow from lima) = 7 and extract(hour from lima) >= 18 then
        clave_semana := to_char(lima::date, 'IYYY-IW');
    elsif extract(isodow from lima) = 1 then
        clave_semana := to_char(lima::date - 1, 'IYYY-IW');
    end if;
    if clave_semana is not null and (d ->> 'resumen') is distinct from clave_semana then
        resumen := jsonb_build_object(
            'clave', clave_semana,
            'visitas', (select count(distinct quien)::int from public.actividad_perfil
                         where perfil = yo and tipo = 'visita' and creado > ahora - interval '7 days'
                           and not public.bloqueo_entre(yo, quien)),
            'escuchas', (select count(distinct quien)::int from public.actividad_perfil
                          where perfil = yo and tipo in ('play_nota', 'play_presentacion')
                            and creado > ahora - interval '7 days' and not public.bloqueo_entre(yo, quien)),
            'reacciones', (select count(distinct quien)::int from public.actividad_perfil
                            where perfil = yo and tipo = 'reaccion_nota' and creado > ahora - interval '7 days'
                              and not public.bloqueo_entre(yo, quien)));
    end if;

    return jsonb_build_object(
        'ahora', ahora,
        'usuario', mi_usuario,
        'solicitudes', coalesce((
            select jsonb_agg(jsonb_build_object('id', s.id, 'usuario', p.usuario,
                                                'nombre', coalesce(nullif(p.nombre, ''), p.usuario)))
            from (select a.id, a.de from public.amistades a
                   where a.para = yo and a.estado = 'pendiente' and not public.bloqueo_entre(yo, a.de)
                   order by a.creado desc limit 5) s
            join public.perfiles p on p.id = s.de), '[]'::jsonb),
        'mensajes', coalesce((
            select jsonb_agg(x) from (
                select jsonb_build_object(
                           'chat', c.id,
                           'ultimo', max(m.id),
                           'cuantos', count(*),
                           'usuario', o.usuario,
                           'nombre', coalesce(nullif(o.nombre, ''), o.usuario),
                           'texto', left(coalesce((select case when n.pista is not null then '♪ ' || coalesce(n.pista->>'titulo', 'Una canción')
                                                              when n.lista is not null then 'Te compartió una lista'
                                                              else n.texto end
                                                   from public.mensajes n where n.chat = c.id and n.autor <> yo
                                                   order by n.id desc limit 1), ''), 90)) x
                from public.chats c
                join public.perfiles o on o.id = case when c.a = yo then c.b else c.a end
                join public.mensajes m on m.chat = c.id and m.autor <> yo
                     and m.creado > case when c.a = yo then c.leido_a else c.leido_b end
                where yo in (c.a, c.b) and not public.bloqueo_entre(c.a, c.b)
                group by c.id, o.nombre, o.usuario
                order by max(m.id) desc limit 5) t), '[]'::jsonb),
        'likes', likes,
        'likes_total', n_likes,
        'reacciones', reac,
        'mural', mural,
        'grupos', coalesce((
            select jsonb_agg(g.j order by g.ultimo desc) from (
                select max(x.id) as ultimo,
                       jsonb_build_object(
                           'grupo', gr.id, 'nombre', gr.nombre, 'ultimo', max(x.id), 'cuantos', count(*),
                           'menciones', count(*) filter (where public.texto_menciona(x.texto, mi_usuario)),
                           'autor', (select coalesce(nullif(p.nombre, ''), p.usuario)
                                       from public.grupo_mensajes z join public.perfiles p on p.id = z.autor
                                      where z.id = max(x.id)),
                           'texto', (select left(case when z.audio is not null then '🎤 Nota de voz'
                                                      when z.pista is not null then '♪ ' || coalesce(z.pista ->> 'titulo', 'Una canción')
                                                      else z.texto end, 90)
                                       from public.grupo_mensajes z where z.id = max(x.id))) as j
                  from public.grupo_miembros gm
                  join public.grupos gr on gr.id = gm.grupo and not gr.cerrado
                  join public.grupo_mensajes x on x.grupo = gm.grupo and x.creado > gm.leido
                       and x.autor is distinct from yo and not x.oculto
                       and not public.bloqueo_entre(yo, x.autor)
                 where gm.user_id = yo
                 group by gr.id, gr.nombre
                 order by max(x.id) desc limit 10) g), '[]'::jsonb),
        'resumen', resumen,
        'cursores', jsonb_build_object('likes', c_likes, 'reacciones', c_reac, 'mural', c_mural,
                                       'resumen', coalesce(clave_semana, d ->> 'resumen')));
end $$;

-- ---------------------------------------------------------------- permisos
revoke execute on function public.novedades_dispositivo_v2(uuid, jsonb) from public;
grant execute on function public.novedades_dispositivo_v2(uuid, jsonb) to anon, authenticated;
do $$
declare f text;
begin
    -- ayudas internas: nadie las llama desde la app
    foreach f in array array[
        'aviso_al_instante(uuid)', 'aviso_mensaje_trg()', 'aviso_solicitud_trg()', 'aviso_like_trg()',
        'aviso_reaccion_trg()', 'aviso_mural_trg()', 'aviso_grupo_trg()', 'texto_menciona(text, text)',
        'aviso_tema(uuid)']
    loop
        execute format('revoke execute on function public.%s from public, anon, authenticated', f);
    end loop;
end $$;
