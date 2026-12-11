-- ================================================================ Caudal: «Momento Caudal»
-- Como BeReal, pero musical. Una vez al día, a una hora sorpresa entre las 10:00 y las 22:00 (hora de
-- Lima), todos reciben «¡Es el Momento Caudal! Comparte lo que suena en 2 minutos». Compartir = publicar
-- la canción que suena (o una elegida) con un texto corto opcional.
--
-- Reglas:
--   · La hora la decide ESTA base al azar la primera vez que alguien pregunta por ese día y la guarda en
--     momento_dias (que nadie puede leer). Ninguna función dice la hora antes de que llegue: antes de
--     empezar solo se responde «todavía no». Así la app no puede saberla por adelantado.
--   · Un Momento por persona y día. Si se publica pasados los 2 minutos (+15 s de margen de red), sale
--     marcado «tarde» (con cuánto tarde). Se puede publicar desde que empieza hasta el final del día.
--   · Caduca a las 24 h de publicarse.
--   · Los Momentos de tus amigos y de la gente que sigues solo se ven DESPUÉS de publicar el tuyo del
--     Momento en curso (el de hoy si ya empezó; si no, el de ayer). Antes se ve cuántos hay, sin nada más.
--   · Quién se ve: tú, tus amigos y la gente que sigues, siempre que puedas ver su perfil social
--     (perfil_social_visible: amigos, o perfil público de mayor de edad; nunca con bloqueo). Un menor solo
--     lo ven sus amigos.
--   · Me gusta: quien puede verlo (y ya publicó el suyo). El total lo ve cualquiera que lo vea; quién lo
--     dio solo el dueño, sin bloqueados y sin enseñar a un menor que no es su amigo.
--   · Racha: días seguidos con Momento. Se ve en el perfil de quien se puede ver.
--
-- Aviso: novedades_dispositivo_v5 (novedades_v5.sql) trae `momento` mientras está activo. Ping al
-- instante SIN pg_cron: la primera vez que alguien pregunta después de la hora (cualquier teléfono que
-- revisa avisos o abre Caudal), momento_anunciar() marca el día como anunciado y manda el ping vacío a
-- todos los dispositivos. Si la base tiene pg_cron, además se revisa cada minuto (momento_tic).
--
-- RPC para la app (con sesión):
--   momento_estado()                    → {activo, dia, empezo, a_tiempo_hasta, ahora, mio, racha, mejor}
--   momento_publicar(p_cancion, p_texto) → el Momento publicado (momento_json)
--   momento_feed()                      → {dia, bloqueado, cuantos, quienes, momentos, mio}
--   momento_me_gusta(p_id, p_si)        → el Momento como lo ve quien llama
--   momento_borrar()                    → borra el mío de hoy (la racha no se pierde)
--   momento_racha_de(p_usuario)         → {racha, mejor, hoy} o null si no se puede ver
--
-- Se pega en el SQL Editor DESPUÉS de perfil_social.sql y seguidores.sql (y de notificaciones_v2.sql
-- para el ping). Solo AÑADE y se puede ejecutar de nuevo sin romper nada.
-- Pruebas: supabase/pruebas/momento_caudal.prueba.mjs.

-- ---------------------------------------------------------------- 1. tablas
create table if not exists public.momento_dias (
    dia        date primary key,                -- día de Lima
    hora       timestamptz not null,            -- cuándo empieza (secreto hasta que llega)
    anunciado  timestamptz,                     -- cuándo se mandó el ping a todos
    creado     timestamptz not null default now()
);

create table if not exists public.momentos (
    id         bigint generated always as identity primary key,
    user_id    uuid not null references auth.users (id) on delete cascade,
    dia        date not null,
    cancion    jsonb not null,
    texto      text not null default '' check (length(texto) <= 80),
    tarde      boolean not null default false,
    retraso_s  int not null default 0 check (retraso_s >= 0),   -- segundos desde que empezó
    creado     timestamptz not null default now(),
    vence      timestamptz not null,
    unique (user_id, dia)
);
create index if not exists momentos_vence on public.momentos (vence desc);
create index if not exists momentos_dia on public.momentos (dia, user_id);

create table if not exists public.momentos_likes (
    momento  bigint not null references public.momentos (id) on delete cascade,
    quien    uuid not null references auth.users (id) on delete cascade,
    creado   timestamptz not null default now(),
    primary key (momento, quien)
);
create index if not exists momentos_likes_quien on public.momentos_likes (quien, creado desc);

create table if not exists public.momento_rachas (
    user_id     uuid primary key references auth.users (id) on delete cascade,
    racha       int not null default 0,
    mejor       int not null default 0,
    ultimo_dia  date
);

alter table public.momento_dias   enable row level security;
alter table public.momentos       enable row level security;
alter table public.momentos_likes enable row level security;
alter table public.momento_rachas enable row level security;
revoke all on public.momento_dias, public.momentos, public.momentos_likes, public.momento_rachas
    from anon, authenticated;

-- ---------------------------------------------------------------- 2. el momento del día
-- Constantes: 2 minutos para llegar a tiempo, 15 s de margen de red.
create or replace function public.momento_ventana() returns interval language sql immutable as $$
    select interval '2 minutes'
$$;
create or replace function public.momento_margen() returns interval language sql immutable as $$
    select interval '15 seconds'
$$;

create or replace function public.momento_dia_de(p_t timestamptz)
returns date language sql stable as $$
    select (p_t at time zone 'America/Lima')::date
$$;

-- La hora del Momento de ese día. La primera vez se sortea (10:00:00 a 21:59:59, hora de Lima) y se
-- guarda; después siempre es la misma. Ayuda interna (nunca se llama desde la app).
create or replace function public.momento_hora(p_dia date)
returns timestamptz language plpgsql volatile security definer set search_path = public as $$
declare h timestamptz;
begin
    select hora into h from public.momento_dias where dia = p_dia;
    if h is not null then return h; end if;
    insert into public.momento_dias (dia, hora)
    values (p_dia, (p_dia::timestamp + make_interval(secs => 36000 + floor(random() * 43200)::int))
                   at time zone 'America/Lima')
    on conflict (dia) do nothing;
    select hora into h from public.momento_dias where dia = p_dia;
    return h;
end $$;

-- El Momento en curso: el de hoy si ya empezó; si no, el de ayer. (dia, hora)
create or replace function public.momento_actual(p_ahora timestamptz, out dia date, out hora timestamptz)
language plpgsql volatile security definer set search_path = public as $$
declare hoy date := public.momento_dia_de(p_ahora);
begin
    hora := public.momento_hora(hoy);
    if p_ahora >= hora then
        dia := hoy;
    else
        dia := hoy - 1;
        hora := public.momento_hora(hoy - 1);
    end if;
end $$;

-- Ping vacío a todos los dispositivos, una sola vez por día, cuando ya empezó (y no hace más de 2 h).
-- Devuelve cuántos pings mandó. Nunca falla. Ayuda interna.
create or replace function public.momento_anunciar(p_ahora timestamptz default now())
returns int language plpgsql volatile security definer set search_path = public as $$
declare
    hoy date := public.momento_dia_de(p_ahora);
    h timestamptz := public.momento_hora(hoy);
    t uuid;
    n int := 0;
begin
    if p_ahora < h or p_ahora > h + interval '2 hours' then return 0; end if;
    update public.momento_dias set anunciado = p_ahora where dia = hoy and anunciado is null;
    if not found then return 0; end if;
    for t in select token from public.dispositivos_aviso order by usado desc nulls last limit 20000 loop
        begin
            perform realtime.send('{}'::jsonb, 'novedad', public.aviso_tema(t), false);
            n := n + 1;
        exception when others then
            null;
        end;
    end loop;
    return n;
exception when others then
    return n;
end $$;

-- Lo que hace pg_cron cada minuto (si existe): anunciar y limpiar lo viejo.
create or replace function public.momento_tic()
returns void language plpgsql volatile security definer set search_path = public as $$
begin
    perform public.momento_anunciar(now());
    delete from public.momentos where vence < now() - interval '1 day';
    delete from public.momento_dias where dia < public.momento_dia_de(now()) - 30;
end $$;

-- ---------------------------------------------------------------- 3. quién ve qué
-- ¿Quien llama puede ver los Momentos de esta persona? Yo, mis amigos y la gente que sigo, siempre que
-- pueda ver su perfil social (nunca con bloqueo; un menor solo ante sus amigos).
create or replace function public.momento_autor_visible(p_autor uuid)
returns boolean language sql stable security definer set search_path = public as $$
    select auth.uid() is not null and p_autor is not null and (
        p_autor = auth.uid()
        or (public.perfil_social_visible(p_autor)
            and (public.son_amigos(auth.uid(), p_autor)
                 or exists (select 1 from public.seguidores s where s.quien = auth.uid() and s.a = p_autor))));
$$;

-- ¿Ya publiqué el Momento en curso? (lo que desbloquea ver los de los demás)
create or replace function public.momento_desbloqueado(p_dia date)
returns boolean language sql stable security definer set search_path = public as $$
    select exists (select 1 from public.momentos where user_id = auth.uid() and dia = p_dia);
$$;

-- La racha viva de una persona: cuenta si publicó hoy o ayer; si no, ya se cortó.
create or replace function public.momento_racha_viva(p_user uuid)
returns int language sql stable security definer set search_path = public as $$
    select coalesce((select case when r.ultimo_dia >= public.momento_dia_de(now()) - 1 then r.racha else 0 end
                       from public.momento_rachas r where r.user_id = p_user), 0);
$$;

-- Un Momento como lo ve quien llama.
create or replace function public.momento_json(m public.momentos)
returns jsonb language sql stable security definer set search_path = public as $$
    select jsonb_build_object(
        'id', m.id, 'dia', m.dia, 'cancion', m.cancion, 'texto', m.texto, 'tarde', m.tarde,
        'retraso_s', m.retraso_s, 'creado', m.creado, 'vence', m.vence,
        'es_mio', m.user_id = auth.uid(),
        'usuario', p.usuario, 'nombre', coalesce(nullif(p.nombre, ''), p.usuario),
        'foto_url', coalesce(p.foto_url, ''),
        'racha', public.momento_racha_viva(m.user_id),
        'me_gusta', exists (select 1 from public.momentos_likes l where l.momento = m.id and l.quien = auth.uid()),
        'total_likes', (select count(*)::int from public.momentos_likes l
                         where l.momento = m.id and not public.bloqueo_entre(l.quien, m.user_id)))
    || case when m.user_id = auth.uid() then jsonb_build_object(
        'personas', coalesce((
            select jsonb_agg(jsonb_build_object('usuario', q.usuario, 'nombre', coalesce(nullif(q.nombre, ''), q.usuario),
                                                'foto_url', coalesce(q.foto_url, '')) order by l.creado desc)
              from public.momentos_likes l join public.perfiles q on q.id = l.quien
             where l.momento = m.id and not public.bloqueo_entre(l.quien, m.user_id)
               and (public.son_amigos(m.user_id, l.quien) or public.es_mayor(l.quien))), '[]'::jsonb))
       else '{}'::jsonb end
    from public.perfiles p where p.id = m.user_id;
$$;

-- ---------------------------------------------------------------- 4. lo que llama la app
-- Cómo está el Momento ahora. Antes de que empiece no dice NADA de la hora.
create or replace function public.momento_estado()
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    ahora timestamptz := now();
    hoy date := public.momento_dia_de(now());
    h timestamptz;
    mio public.momentos;
    base jsonb;
begin
    if yo is null then return null; end if;
    perform public.momento_anunciar(ahora);
    h := public.momento_hora(hoy);
    base := jsonb_build_object(
        'ahora', (extract(epoch from ahora) * 1000)::bigint,
        'racha', public.momento_racha_viva(yo),
        'mejor', coalesce((select mejor from public.momento_rachas where user_id = yo), 0));
    if ahora < h then
        return base || jsonb_build_object('activo', false, 'dia', hoy);
    end if;
    select * into mio from public.momentos where user_id = yo and dia = hoy;
    return base || jsonb_build_object(
        'activo', true, 'dia', hoy,
        'empezo', (extract(epoch from h) * 1000)::bigint,
        'a_tiempo_hasta', (extract(epoch from h + public.momento_ventana()) * 1000)::bigint,
        'mio', case when mio.id is null then null else public.momento_json(mio) end);
end $$;

-- Publicar mi Momento de hoy: la canción (como en las notas) y un texto corto opcional.
create or replace function public.momento_publicar(p_cancion jsonb, p_texto text default '')
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    ahora timestamptz := now();
    hoy date := public.momento_dia_de(now());
    h timestamptz;
    c jsonb := public.perfil_cancion_limpia(p_cancion);
    t text := left(btrim(regexp_replace(coalesce(p_texto, ''), '\s+', ' ', 'g')), 80);
    m public.momentos;
    r public.momento_rachas;
begin
    if yo is null then raise exception 'Inicia sesión para compartir tu Momento.'; end if;
    if c is null then raise exception 'Elige una canción para tu Momento.'; end if;
    h := public.momento_hora(hoy);
    if ahora < h then raise exception 'El Momento Caudal de hoy todavía no llega. Te avisaremos.'; end if;
    perform pg_advisory_xact_lock(hashtext('momento'), hashtext(yo::text));
    if exists (select 1 from public.momentos where user_id = yo and dia = hoy) then
        raise exception 'Ya compartiste tu Momento de hoy.';
    end if;
    delete from public.momentos where user_id = yo and vence < ahora - interval '1 day';
    insert into public.momentos (user_id, dia, cancion, texto, tarde, retraso_s, vence)
    values (yo, hoy, c, t, ahora > h + public.momento_ventana() + public.momento_margen(),
            greatest(0, floor(extract(epoch from ahora - h)))::int, ahora + interval '24 hours')
    returning * into m;
    -- la racha: seguida si el último fue ayer; si no, empieza de nuevo
    select * into r from public.momento_rachas where user_id = yo for update;
    if r.user_id is null then
        insert into public.momento_rachas (user_id, racha, mejor, ultimo_dia) values (yo, 1, 1, hoy);
    elsif r.ultimo_dia is distinct from hoy then
        update public.momento_rachas
           set racha = case when r.ultimo_dia = hoy - 1 then r.racha + 1 else 1 end,
               mejor = greatest(r.mejor, case when r.ultimo_dia = hoy - 1 then r.racha + 1 else 1 end),
               ultimo_dia = hoy
         where user_id = yo;
    end if;
    return public.momento_json(m);
end $$;

-- Borrar mi Momento de hoy (por si me equivoqué de canción). La racha del día se queda.
create or replace function public.momento_borrar()
returns boolean language plpgsql volatile security definer set search_path = public as $$
declare yo uuid := auth.uid();
begin
    if yo is null then raise exception 'Inicia sesión.'; end if;
    delete from public.momentos where user_id = yo and dia = public.momento_dia_de(now());
    return found;
end $$;

-- Los Momentos de hoy de mis amigos y de la gente que sigo. Bloqueados hasta que publique el mío.
create or replace function public.momento_feed()
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    actual record;
    abierto boolean;
    mio public.momentos;
begin
    if yo is null then return null; end if;
    select * into actual from public.momento_actual(now());
    abierto := public.momento_desbloqueado(actual.dia);
    select * into mio from public.momentos where user_id = yo and dia = actual.dia;
    return jsonb_build_object(
        'dia', actual.dia,
        'bloqueado', not abierto,
        'mio', case when mio.id is null then null else public.momento_json(mio) end,
        'cuantos', (select count(*)::int from public.momentos m
                     where m.vence > now() and m.user_id <> yo and public.momento_autor_visible(m.user_id)),
        -- quiénes publicaron (solo la foto y el nombre, como el borroso de BeReal)
        'quienes', coalesce((select jsonb_agg(jsonb_build_object('usuario', z.usuario, 'nombre', z.nombre,
                                                                 'foto_url', z.foto) order by z.creado desc)
            from (select p.usuario, coalesce(nullif(p.nombre, ''), p.usuario) as nombre,
                         coalesce(p.foto_url, '') as foto, m.creado
                    from public.momentos m join public.perfiles p on p.id = m.user_id
                   where m.vence > now() and m.user_id <> yo and public.momento_autor_visible(m.user_id)
                   order by m.creado desc limit 8) z), '[]'::jsonb),
        'momentos', case when not abierto then '[]'::jsonb else coalesce((
            select jsonb_agg(public.momento_json(z) order by z.creado desc)
              from (select m.* from public.momentos m
                     where m.vence > now() and m.user_id <> yo and public.momento_autor_visible(m.user_id)
                     order by m.creado desc limit 100) z), '[]'::jsonb) end);
end $$;

-- Dar (p_si) o quitar el me gusta a un Momento que puedo ver (y solo si ya publiqué el mío).
create or replace function public.momento_me_gusta(p_id bigint, p_si boolean default true)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    m public.momentos;
    actual record;
begin
    if yo is null then raise exception 'Inicia sesión para dar me gusta.'; end if;
    select * into m from public.momentos where id = p_id and vence > now();
    if m.id is null or not public.momento_autor_visible(m.user_id) then
        raise exception 'Ese Momento ya no está.';
    end if;
    if m.user_id = yo then raise exception 'No puedes darle me gusta a tu propio Momento.'; end if;
    select * into actual from public.momento_actual(now());
    if not public.momento_desbloqueado(actual.dia) then
        raise exception 'Comparte tu Momento para ver y reaccionar a los de tus amigos.';
    end if;
    if coalesce(p_si, true) then
        if (select count(*) from public.momentos_likes where quien = yo and creado > now() - interval '1 hour') >= 200 then
            raise exception 'Diste muchos me gusta seguidos. Espera un rato.';
        end if;
        insert into public.momentos_likes (momento, quien) values (m.id, yo) on conflict do nothing;
    else
        delete from public.momentos_likes where momento = m.id and quien = yo;
    end if;
    return public.momento_json(m);
end $$;

-- La racha de alguien (para su perfil). Null si no se puede ver su perfil.
create or replace function public.momento_racha_de(p_usuario text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    otro uuid;
    r public.momento_rachas;
begin
    if auth.uid() is null then return null; end if;
    select id into otro from public.perfiles where usuario = lower(btrim(replace(coalesce(p_usuario, ''), '@', '')));
    if otro is null or not public.perfil_social_visible(otro) then return null; end if;
    select * into r from public.momento_rachas where user_id = otro;
    return jsonb_build_object(
        'racha', public.momento_racha_viva(otro),
        'mejor', coalesce(r.mejor, 0),
        'hoy', r.ultimo_dia is not null and r.ultimo_dia = public.momento_dia_de(now()));
end $$;

-- ---------------------------------------------------------------- 5. tarea por minuto (si hay pg_cron)
do $$
begin
    if exists (select 1 from pg_extension where extname = 'pg_cron') then
        begin
            execute $c$select cron.schedule('caudal-momento', '* * * * *', 'select public.momento_tic()')$c$;
        exception when others then
            raise notice 'No se pudo programar el Momento Caudal (se anuncia igual con el primer aviso): %', sqlerrm;
        end;
    end if;
end $$;

-- ---------------------------------------------------------------- 6. permisos
do $$
declare f text;
begin
    foreach f in array array[
        'momento_estado()', 'momento_publicar(jsonb, text)', 'momento_feed()', 'momento_me_gusta(bigint, boolean)',
        'momento_borrar()', 'momento_racha_de(text)']
    loop
        execute format('revoke all on function public.%s from public, anon', f);
        execute format('grant execute on function public.%s to authenticated', f);
    end loop;
    -- ayudas internas: nadie las llama desde la app (la hora es secreta)
    foreach f in array array[
        'momento_ventana()', 'momento_margen()', 'momento_dia_de(timestamptz)', 'momento_hora(date)',
        'momento_actual(timestamptz)', 'momento_anunciar(timestamptz)', 'momento_tic()',
        'momento_autor_visible(uuid)', 'momento_desbloqueado(date)', 'momento_racha_viva(uuid)',
        'momento_json(public.momentos)']
    loop
        execute format('revoke all on function public.%s from public, anon, authenticated', f);
    end loop;
end $$;
