-- ================================================================ Caudal: avisos v5
-- novedades_dispositivo_v5 = v4 (etiquetas_y_respuestas.sql) + lo nuevo:
--
--   `seguidores`  «Ana empezó a seguirte» / «Ana y 3 más empezaron a seguirte». Sale de
--                 seguidores_avisos (seguidores.sql ya decide qué se anota: nunca un menor ante un
--                 desconocido, sin repetir la misma pareja en 7 días). Aquí además: sin bloqueos, y solo si
--                 todavía te sigue. Cursor por id (`cursores.seguidores`) y se marca enviado = true.
--                 [{id, usuario, nombre, foto_url}] (hasta 20, el más nuevo primero) + `seguidores_total`.
--   `juegos`      {retos: [{id, usuario, nombre, foto_url}]   «Beto te retó a Adivina la canción»
--                  grupos: [{id, grupo, grupo_nombre, usuario, nombre}]   partida nueva en un grupo tuyo
--                  votar: {cuantos} o null   «Te toca votar el duelo de hoy» (como mucho 1 vez al día, de
--                         10:00 a 22:00 de Lima; cursor `juegos_votar` = el día)
--                  insignias: [{clave, juego, titulo, detalle}]}   insignia ganada
--                 Cursores: `juegos` (id de juegos_adivina), `juegos_insignias` (fecha).
--   `momento`     {dia, empezo, a_tiempo_hasta, ahora} mientras el Momento Caudal de hoy está activo (hasta
--                 2 h después de empezar) y aún no publicaste el tuyo; una vez por día (cursor `momento`).
--                 Preguntar aquí también dispara el anuncio a todos (momento_anunciar).
--   `en_vivo`     [{usuario, nombre, foto_url, emisora_id, titulo, empezo}] de las emisoras en vivo de gente
--                 que sigues o amigos, SOLO si existe emisoras_avisos_para(uuid) (la deja el SQL de la
--                 emisora). Si no existe, `en_vivo` = []. Sin cursor: el teléfono recuerda qué emisora avisó.
--
-- Ping al instante: disparadores nuevos sobre seguidores_avisos (al seguir), juegos_adivina (reto o
-- partida de grupo nuevos) y juegos_insignias (insignia ganada). No se edita ni seguidores.sql ni
-- juegos_musicales.sql: aquí solo se AÑADEN disparadores.
--
-- No cambia v2, v3 ni v4 (las usan las apps instaladas). Se pega entero en el SQL Editor DESPUÉS de
-- etiquetas_y_respuestas.sql, seguidores.sql, juegos_musicales.sql y momento_caudal.sql. Se puede ejecutar
-- de nuevo sin romper nada. Pruebas: supabase/pruebas/novedades_v5.prueba.mjs.
-- OJO: tono_donador.sql redefine novedades_dispositivo_v5 (misma salida + `tono`). Si se vuelve a pegar
-- este archivo, hay que volver a pegar tono_donador.sql después.

-- ---------------------------------------------------------------- 1. ayudas
-- ¿Son amigos? (sin auth.uid(): la v5 se llama sin sesión, solo con el token del dispositivo)
create or replace function public.aviso_son_amigos(p_x uuid, p_y uuid)
returns boolean language sql stable security definer set search_path = public as $$
    select exists (select 1 from public.amistades
                    where estado = 'aceptada' and ((de = p_x and para = p_y) or (de = p_y and para = p_x)));
$$;

-- Las emisoras en vivo de gente que sigues o amigos, si la emisora ya está instalada. Nunca falla.
create or replace function public.aviso_en_vivo(p_user uuid)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    f regprocedure := to_regprocedure('public.emisoras_avisos_para(uuid)');
    r jsonb;
begin
    if f is null then return '[]'::jsonb; end if;
    begin
        if (select prorettype from pg_proc where oid = f::oid) in ('jsonb'::regtype, 'json'::regtype) then
            execute 'select public.emisoras_avisos_para($1)::jsonb' into r using p_user;
        else
            execute 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.emisoras_avisos_para($1) x'
                into r using p_user;
        end if;
    exception when others then
        return '[]'::jsonb;
    end;
    if r is null or jsonb_typeof(r) <> 'array' then return '[]'::jsonb; end if;
    -- solo lo que hace falta, limpio, y nunca alguien con bloqueo
    return coalesce((
        select jsonb_agg(jsonb_build_object(
                   'usuario', coalesce(x ->> 'usuario', ''), 'nombre', coalesce(x ->> 'nombre', x ->> 'usuario', ''),
                   'foto_url', coalesce(x ->> 'foto_url', ''), 'emisora_id', coalesce(x ->> 'emisora_id', ''),
                   'titulo', left(coalesce(x ->> 'titulo', ''), 120), 'empezo', x -> 'empezo'))
          from (select value as x from jsonb_array_elements(r) limit 20) z
         where jsonb_typeof(x) = 'object' and coalesce(x ->> 'emisora_id', '') <> ''
           and not exists (select 1 from public.perfiles p
                            where p.usuario = x ->> 'usuario' and public.bloqueo_entre(p.id, p_user))), '[]'::jsonb);
end $$;

-- «Te toca votar el duelo de hoy»: {cuantos} si hay duelos abiertos sin mi voto, es de día en Lima (10:00 a
-- 21:59) y hoy aún no se avisó (p_cursor = el último día avisado). Si no, null.
create or replace function public.aviso_votar(p_user uuid, p_ahora timestamptz, p_cursor text)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    hoy date := (p_ahora at time zone 'America/Lima')::date;
    n int;
begin
    if p_cursor is not distinct from hoy::text
       or extract(hour from (p_ahora at time zone 'America/Lima')) not between 10 and 21 then
        return null;
    end if;
    begin
        perform public.duelos_tic(p_ahora);   -- que el cuadro de esta semana exista
    exception when others then null;
    end;
    select count(*)::int into n
      from public.duelos_cruces c
     where c.ganador is null and p_ahora >= public.duelos_desde(c.semana, c.ronda)
       and p_ahora < public.duelos_hasta(c.semana, c.ronda)
       and not exists (select 1 from public.duelos_votos v where v.cruce = c.id and v.user_id = p_user);
    return case when n > 0 then jsonb_build_object('cuantos', n) end;
end $$;

-- ---------------------------------------------------------------- 2. novedades_dispositivo_v5
create or replace function public.novedades_dispositivo_v5(p_token uuid, p_desde jsonb default '{}'::jsonb)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    r jsonb;
    yo uuid;
    d jsonb := case when jsonb_typeof(p_desde) = 'object' then p_desde else '{}'::jsonb end;
    ahora timestamptz := now();
    hoy date := (now() at time zone 'America/Lima')::date;
    c_seg bigint; segs jsonb := '[]'::jsonb; seg_total int := 0; seg_max bigint;
    c_jue bigint; retos jsonb := '[]'::jsonb; partidas jsonb := '[]'::jsonb;
    c_vot text; votar jsonb; c_ins timestamptz; insig jsonb := '[]'::jsonb;
    c_mom text; mom jsonb; h timestamptz;
    vivo jsonb := '[]'::jsonb;
begin
    r := public.novedades_dispositivo_v4(p_token, p_desde);
    if r is null then return null; end if;
    select user_id into yo from public.dispositivos_aviso where token = p_token;
    if yo is null then return r; end if;

    -- ---- seguidores nuevos (la primera vez solo se toma el punto de partida)
    begin c_seg := (d ->> 'seguidores')::bigint; exception when others then c_seg := null; end;
    select max(id) into seg_max from public.seguidores_avisos where para = yo;
    if c_seg is not null then
        select coalesce(jsonb_agg(jsonb_build_object('id', z.id, 'usuario', z.usuario, 'nombre', z.nombre,
                                                     'foto_url', z.foto) order by z.id desc), '[]'::jsonb)
          into segs
          from (select sa.id, p.usuario, coalesce(nullif(p.nombre, ''), p.usuario) as nombre,
                       coalesce(p.foto_url, '') as foto
                  from public.seguidores_avisos sa join public.perfiles p on p.id = sa.de
                 where sa.para = yo and sa.id > c_seg
                   and not public.bloqueo_entre(yo, sa.de)
                   and exists (select 1 from public.seguidores s where s.quien = sa.de and s.a = yo)
                   and (public.es_mayor(sa.de) or public.aviso_son_amigos(sa.de, yo))
                 order by sa.id desc limit 20) z;
        select count(*)::int into seg_total
          from public.seguidores_avisos sa
         where sa.para = yo and sa.id > c_seg
           and not public.bloqueo_entre(yo, sa.de)
           and exists (select 1 from public.seguidores s where s.quien = sa.de and s.a = yo)
           and (public.es_mayor(sa.de) or public.aviso_son_amigos(sa.de, yo));
        c_seg := greatest(c_seg, coalesce(seg_max, c_seg));
    else
        c_seg := coalesce(seg_max, 0);
    end if;
    update public.seguidores_avisos set enviado = true where para = yo and id <= c_seg and not enviado;

    -- ---- juegos: retos de Adivina y partidas nuevas de mis grupos
    begin c_jue := (d ->> 'juegos')::bigint; exception when others then c_jue := null; end;
    if c_jue is not null then
        select coalesce(jsonb_agg(jsonb_build_object('id', z.id, 'usuario', z.usuario, 'nombre', z.nombre,
                                                     'foto_url', z.foto) order by z.id), '[]'::jsonb)
          into retos
          from (select a.id, p.usuario, coalesce(nullif(p.nombre, ''), p.usuario) as nombre,
                       coalesce(p.foto_url, '') as foto
                  from public.juegos_adivina a join public.perfiles p on p.id = a.creador
                 where a.id > c_jue and a.modo = 'duelo' and a.rival = yo and not a.resuelto and a.vence > ahora
                   and not public.bloqueo_entre(a.creador, yo)
                   and not exists (select 1 from public.juegos_adivina_jugadores j
                                    where j.partida = a.id and j.user_id = yo and (j.terminado is not null or j.rechazado))
                 order by a.id limit 10) z;
        select coalesce(jsonb_agg(jsonb_build_object('id', z.id, 'grupo', z.grupo, 'grupo_nombre', z.gnombre,
                                                     'usuario', z.usuario, 'nombre', z.nombre) order by z.id), '[]'::jsonb)
          into partidas
          from (select a.id, a.grupo, g.nombre as gnombre, p.usuario,
                       coalesce(nullif(p.nombre, ''), p.usuario) as nombre
                  from public.juegos_adivina a
                  join public.grupos g on g.id = a.grupo
                  join public.grupo_miembros m on m.grupo = a.grupo and m.user_id = yo
                  join public.perfiles p on p.id = a.creador
                 where a.id > c_jue and a.modo = 'grupo' and a.creador <> yo and a.vence > ahora and not g.cerrado
                   and not public.bloqueo_entre(a.creador, yo)
                   and not exists (select 1 from public.juegos_adivina_jugadores j
                                    where j.partida = a.id and j.user_id = yo and j.terminado is not null)
                 order by a.id limit 10) z;
    end if;
    select greatest(coalesce(c_jue, 0), coalesce(max(id), 0)) into c_jue from public.juegos_adivina;

    -- ---- «Te toca votar el duelo de hoy»: una vez al día, de 10:00 a 22:00 de Lima
    c_vot := d ->> 'juegos_votar';
    votar := public.aviso_votar(yo, ahora, c_vot);
    if votar is not null then c_vot := hoy::text; end if;

    -- ---- insignias de los juegos (la primera vez solo se toma el punto de partida)
    begin c_ins := (d ->> 'juegos_insignias')::timestamptz; exception when others then c_ins := null; end;
    if c_ins is not null then
        select coalesce(jsonb_agg(jsonb_build_object('clave', z.clave, 'juego', z.juego, 'titulo', z.titulo,
                                                     'detalle', z.detalle) order by z.ganada), '[]'::jsonb),
               coalesce(max(z.ganada), c_ins)
          into insig, c_ins
          from (select i.clave, i.juego, i.titulo, i.detalle, i.ganada from public.juegos_insignias i
                 where i.user_id = yo and i.ganada > c_ins order by i.ganada limit 10) z;
    else
        c_ins := ahora;
    end if;

    -- ---- Momento Caudal (y, si toca, el anuncio a todos)
    begin
        perform public.momento_anunciar(ahora);
        c_mom := d ->> 'momento';
        h := public.momento_hora(hoy);
        if ahora >= h and ahora < h + interval '2 hours' and c_mom is distinct from hoy::text
           and not exists (select 1 from public.momentos where user_id = yo and dia = hoy) then
            mom := jsonb_build_object(
                'dia', hoy,
                'empezo', (extract(epoch from h) * 1000)::bigint,
                'a_tiempo_hasta', (extract(epoch from h + public.momento_ventana()) * 1000)::bigint,
                'ahora', (extract(epoch from ahora) * 1000)::bigint);
            c_mom := hoy::text;
        end if;
    exception when others then
        mom := null;
    end;

    -- ---- emisoras en vivo (solo si la emisora ya existe en esta base)
    vivo := public.aviso_en_vivo(yo);

    return r || jsonb_build_object(
        'seguidores', segs,
        'seguidores_total', seg_total,
        'juegos', jsonb_build_object('retos', retos, 'grupos', partidas, 'votar', votar, 'insignias', insig),
        'momento', mom,
        'en_vivo', vivo,
        'cursores', coalesce(r -> 'cursores', '{}'::jsonb) || jsonb_strip_nulls(jsonb_build_object(
            'seguidores', c_seg, 'juegos', c_jue, 'juegos_votar', c_vot, 'juegos_insignias', c_ins,
            'momento', c_mom)));
end $$;

-- ---------------------------------------------------------------- 3. ping al instante
-- Al seguir: el aviso «X empezó a seguirte» queda en seguidores_avisos (seguidores.sql); aquí, el ping.
create or replace function public.aviso_seguidor_trg()
returns trigger language plpgsql security definer set search_path = public as $$
begin
    begin
        if not public.bloqueo_entre(new.para, new.de) then
            perform public.aviso_al_instante(new.para);
        end if;
    exception when others then null;
    end;
    return null;
end $$;
drop trigger if exists aviso_seguidor on public.seguidores_avisos;
create trigger aviso_seguidor after insert on public.seguidores_avisos
    for each row execute function public.aviso_seguidor_trg();

-- Reto de Adivina (al rival) o partida nueva de un grupo (a los miembros, como mucho 200).
create or replace function public.aviso_juego_trg()
returns trigger language plpgsql security definer set search_path = public as $$
declare u uuid;
begin
    begin
        if new.modo = 'duelo' and new.rival is not null and not public.bloqueo_entre(new.creador, new.rival) then
            perform public.aviso_al_instante(new.rival);
        elsif new.modo = 'grupo' and new.grupo is not null then
            for u in select m.user_id from public.grupo_miembros m
                      where m.grupo = new.grupo and m.user_id <> new.creador
                        and not public.bloqueo_entre(m.user_id, new.creador)
                      limit 200 loop
                perform public.aviso_al_instante(u);
            end loop;
        end if;
    exception when others then null;
    end;
    return null;
end $$;
drop trigger if exists aviso_juego on public.juegos_adivina;
create trigger aviso_juego after insert on public.juegos_adivina
    for each row execute function public.aviso_juego_trg();

create or replace function public.aviso_insignia_juego_trg()
returns trigger language plpgsql security definer set search_path = public as $$
begin
    begin
        perform public.aviso_al_instante(new.user_id);
    exception when others then null;
    end;
    return null;
end $$;
drop trigger if exists aviso_insignia_juego on public.juegos_insignias;
create trigger aviso_insignia_juego after insert on public.juegos_insignias
    for each row execute function public.aviso_insignia_juego_trg();

-- ---------------------------------------------------------------- 4. permisos
-- como la v2/v3/v4: el teléfono pregunta sin sesión, solo con el token del dispositivo
revoke execute on function public.novedades_dispositivo_v5(uuid, jsonb) from public;
grant execute on function public.novedades_dispositivo_v5(uuid, jsonb) to anon, authenticated;
do $$
declare f text;
begin
    -- ayudas internas y disparadores: nadie los llama desde la app
    foreach f in array array[
        'aviso_son_amigos(uuid, uuid)', 'aviso_en_vivo(uuid)', 'aviso_votar(uuid, timestamptz, text)', 'aviso_seguidor_trg()', 'aviso_juego_trg()',
        'aviso_insignia_juego_trg()']
    loop
        execute format('revoke execute on function public.%s from public, anon, authenticated', f);
    end loop;
end $$;
