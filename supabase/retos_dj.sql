-- ================================================================ Caudal: Retos de DJ semanales
-- Cada semana (de lunes a domingo, hora de Lima) hay 5 canciones obligatorias. Quien quiera graba un set
-- en los Platos que las use, lo comparte en la Comunidad (como siempre) y lo inscribe en el reto. La gente
-- escucha los sets y vota (hasta 3 por semana). Al terminar la semana queda el ranking y los tres primeros
-- ganan su insignia (oro, plata, bronce).
--
-- Las semanas se crean SOLAS: la primera persona que abre el reto en una semana nueva la crea (y cierra las
-- que ya pasaron, repartiendo sus insignias). Si el proyecto tiene pg_cron, además se programa una tarea que
-- lo hace cada lunes de madrugada aunque nadie entre. Nadie tiene que «crear» nada a mano.
--
-- De dónde salen las 5 canciones (siempre sin repetir las de las 12 semanas anteriores):
--   1. de retos_dj_banco, si el equipo de Caudal cargó canciones ahí (se cargan desde la base);
--   2. si no alcanzan, de las canciones con más «me gusta» de la comunidad en los últimos 60 días;
--   3. si tampoco alcanzan, de los «me gusta» de siempre.
-- El orden es al azar pero fijo para cada semana (md5 de la semana y la canción): sale lo mismo
-- aunque dos personas abran el reto a la vez.
--
-- Se pega entero en el SQL Editor de Supabase DESPUÉS de esquema.sql y social.sql (perfiles, me_gusta,
-- canciones_subidas, moderadores, es_mayor, hay_bloqueo, son_amigos). Se puede repetir.
--
-- Reglas que pone la base (no dependen de la app):
--   · Nadie lee ni escribe las tablas directamente: todo entra por las funciones de abajo, con sesión.
--   · Para inscribirse, el set tiene que ser una canción que TÚ subiste a la Comunidad ESTA semana (no
--     retirada) y su lista de temas tiene que incluir las 5 obligatorias. La base no puede oír el audio:
--     la lista la arma la app con lo que se cargó en los Platos y la gente juzga al escuchar.
--   · Un set por persona y semana (inscribir otro lo cambia y sus votos vuelven a cero).
--   · Votos: hasta 3 sets por semana, nunca el propio, solo mientras la semana está abierta.
--   · Los sets que siguen en revisión solo los ve su autor; los ocultados por moderación, tampoco.
--   · Bloqueos: no ves ni votas los sets de alguien con bloqueo de por medio.
--   · Menores (o sin fecha de nacimiento): participan y votan como todos, pero a quien no es su amigo su
--     set le aparece sin nombre ni foto («Un DJ de la comunidad»), también en el ranking y las insignias.

-- ---------------------------------------------------------------- tablas
create table if not exists public.retos_dj (
    semana     date primary key check (extract(isodow from semana) = 1),   -- el lunes de esa semana
    -- [{video_id, titulo, artista, miniatura, duracion}] (5)
    canciones  jsonb not null check (jsonb_typeof(canciones) = 'array' and jsonb_array_length(canciones) = 5),
    origen     text not null default 'comunidad' check (origen in ('banco', 'comunidad', 'mezcla')),
    creado     timestamptz not null default now(),
    cerrado    timestamptz                                                  -- cuándo se repartieron las insignias
);

-- canciones que el equipo de Caudal propone para los retos (se cargan desde la base)
create table if not exists public.retos_dj_banco (
    video_id   text primary key check (video_id ~ '^[A-Za-z0-9_-]{11}$'),
    titulo     text not null check (length(titulo) between 1 and 200),
    artista    text not null default '' check (length(artista) <= 200),
    miniatura  text not null default '' check (length(miniatura) <= 500),
    duracion   int not null default 0 check (duracion between 0 and 86400),
    creado     timestamptz not null default now()
);

create table if not exists public.retos_dj_sets (
    id         bigint generated always as identity primary key,
    semana     date not null references public.retos_dj (semana) on delete cascade,
    autor      uuid not null references auth.users (id) on delete cascade,
    subida     uuid not null references public.canciones_subidas (id) on delete cascade,
    titulo     text not null default '' check (length(titulo) <= 80),
    temas      text[] not null default '{}' check (cardinality(temas) <= 100),
    votos      int not null default 0,
    oculto     boolean not null default false,
    creado     timestamptz not null default now(),
    unique (semana, autor),
    unique (semana, subida)
);
create index if not exists retos_dj_sets_ranking on public.retos_dj_sets (semana, votos desc, creado);

create table if not exists public.retos_dj_votos (
    set_id     bigint not null references public.retos_dj_sets (id) on delete cascade,
    votante    uuid not null references auth.users (id) on delete cascade,
    semana     date not null,
    creado     timestamptz not null default now(),
    primary key (set_id, votante)
);
create index if not exists retos_dj_votos_votante on public.retos_dj_votos (votante, semana);

create table if not exists public.retos_dj_insignias (
    semana     date not null references public.retos_dj (semana) on delete cascade,
    user_id    uuid not null references auth.users (id) on delete cascade,
    puesto     smallint not null check (puesto between 1 and 3),
    votos      int not null default 0,
    set_id     bigint,
    titulo     text not null default '',
    primary key (semana, user_id),
    unique (semana, puesto)
);
create index if not exists retos_dj_insignias_usuario on public.retos_dj_insignias (user_id, semana desc);

alter table public.retos_dj           enable row level security;
alter table public.retos_dj_banco     enable row level security;
alter table public.retos_dj_sets      enable row level security;
alter table public.retos_dj_votos     enable row level security;
alter table public.retos_dj_insignias enable row level security;
revoke all on public.retos_dj, public.retos_dj_banco, public.retos_dj_sets, public.retos_dj_votos,
              public.retos_dj_insignias from anon, authenticated;

-- ---------------------------------------------------------------- ayudas
-- El lunes (hora de Lima) de la semana de ese instante.
create or replace function public.reto_dj_semana_de(p_t timestamptz)
returns date language sql stable set search_path = public as $$
    select date_trunc('week', (p_t at time zone 'America/Lima'))::date;
$$;

-- Cuándo empieza y termina la semana (instantes reales).
create or replace function public.reto_dj_inicio(p_semana date)
returns timestamptz language sql stable set search_path = public as $$
    select (p_semana::timestamp) at time zone 'America/Lima';
$$;
create or replace function public.reto_dj_fin(p_semana date)
returns timestamptz language sql stable set search_path = public as $$
    select ((p_semana + 7)::timestamp) at time zone 'America/Lima';
$$;

create or replace function public.reto_dj_abierto(p_semana date)
returns boolean language sql stable set search_path = public as $$
    select now() >= public.reto_dj_inicio(p_semana) and now() < public.reto_dj_fin(p_semana);
$$;

-- Una canción del reto, limpia, desde los datos de una pista de Caudal.
create or replace function public.reto_dj_cancion(p_vid text, d jsonb)
returns jsonb language sql immutable set search_path = public as $$
    select jsonb_build_object(
        'video_id', p_vid,
        'titulo', left(coalesce(nullif(btrim(d ->> 'titulo'), ''), 'Sin título'), 200),
        'artista', left(coalesce(nullif(btrim(d ->> 'artista'), ''), d -> 'artistas' -> 0 ->> 'nombre', ''), 200),
        'miniatura', case when coalesce(d ->> 'miniatura', '') ~ '^https://(i[0-9]?\.ytimg\.com|lh[0-9]\.googleusercontent\.com|yt[0-9]\.ggpht\.com)/[^[:space:]"''<>]*$'
                          and length(d ->> 'miniatura') <= 500
                          then d ->> 'miniatura' else 'https://i.ytimg.com/vi/' || p_vid || '/hqdefault.jpg' end,
        'duracion', case when coalesce(d ->> 'duracion', '') ~ '^[0-9]{1,5}(\.[0-9]+)?$'
                         then least(86400, (d ->> 'duracion')::numeric)::int else 0 end);
$$;

-- Crea la semana si no existe. Devuelve true si ya existe (o se creó), false si no hay canciones suficientes.
create or replace function public.reto_dj_crear_semana(p_semana date)
returns boolean language plpgsql volatile security definer set search_path = public as $$
declare
    usadas text[];
    elegidas jsonb := '[]'::jsonb;
    vids text[] := '{}';
    r record;
    del_banco int := 0;
begin
    if p_semana is null or extract(isodow from p_semana) <> 1 then return false; end if;
    if exists (select 1 from public.retos_dj where semana = p_semana) then return true; end if;
    -- dos personas a la vez: una crea y la otra espera y la encuentra hecha
    perform pg_advisory_xact_lock(hashtext('reto-dj-semana'), hashtext(p_semana::text));
    if exists (select 1 from public.retos_dj where semana = p_semana) then return true; end if;
    select coalesce(array_agg(distinct x ->> 'video_id'), '{}') into usadas
      from public.retos_dj, jsonb_array_elements(canciones) x
     where semana between p_semana - 84 and p_semana - 1;

    -- 1. el banco
    for r in select b.video_id, jsonb_build_object('titulo', b.titulo, 'artista', b.artista,
                                                   'miniatura', b.miniatura, 'duracion', b.duracion) d
               from public.retos_dj_banco b
              where not (b.video_id = any (usadas))
              order by md5(p_semana::text || b.video_id) limit 5 loop
        elegidas := elegidas || jsonb_build_array(public.reto_dj_cancion(r.video_id, r.d));
        vids := vids || r.video_id;
        del_banco := del_banco + 1;
    end loop;

    -- 2 y 3. lo que más gusta en la comunidad (últimos 60 días; si no alcanza, de siempre)
    for dias in 1..2 loop
        exit when cardinality(vids) >= 5;
        for r in select g.vid, g.d from (
                     select substr(m.clave, 4) vid,
                            (array_agg(m.datos order by m.fecha desc))[1] d,
                            count(distinct m.user_id) n
                       from public.me_gusta m
                      where m.clave ~ '^yt:[A-Za-z0-9_-]{11}$'
                        and (dias = 2 or m.fecha > now() - interval '60 days')
                      group by m.clave
                      order by count(distinct m.user_id) desc, m.clave
                      limit 80) g
                  where not (g.vid = any (usadas)) and not (g.vid = any (vids))
                  order by md5(p_semana::text || g.vid)
                  limit 5 - cardinality(vids) loop
            elegidas := elegidas || jsonb_build_array(public.reto_dj_cancion(r.vid, r.d));
            vids := vids || r.vid;
        end loop;
    end loop;

    if cardinality(vids) < 5 then return false; end if;
    insert into public.retos_dj (semana, canciones, origen)
    values (p_semana, elegidas, case when del_banco = 5 then 'banco' when del_banco = 0 then 'comunidad' else 'mezcla' end)
    on conflict (semana) do nothing;
    return true;
end $$;

-- ¿Ve quien llama este set? (el suyo siempre; los demás si está publicado, sin ocultar y sin bloqueo)
create or replace function public.reto_dj_set_visible(s public.retos_dj_sets)
returns boolean language sql stable security definer set search_path = public as $$
    select s.autor = auth.uid()
        or (not s.oculto
            and exists (select 1 from public.canciones_subidas c where c.id = s.subida and c.estado = 'publicada')
            and not public.hay_bloqueo(auth.uid(), s.autor));
$$;

-- Quién es el autor, como lo puede ver quien llama (los menores, sin nombre para quien no es su amigo).
create or replace function public.reto_dj_autor(p_autor uuid)
returns jsonb language sql stable security definer set search_path = public as $$
    select case
        when p_autor = auth.uid() or public.es_mayor(p_autor) or public.son_amigos(auth.uid(), p_autor)
            then (select jsonb_build_object('id', p.id, 'usuario', p.usuario, 'nombre', p.nombre,
                                            'foto_url', p.foto_url, 'anonimo', false)
                    from public.perfiles p where p.id = p_autor)
        else jsonb_build_object('id', null, 'usuario', '', 'nombre', 'Un DJ de la comunidad',
                                'foto_url', null, 'anonimo', true)
    end;
$$;

-- Un set como lo ve quien llama.
create or replace function public.reto_dj_set_json(s public.retos_dj_sets, p_puesto int)
returns jsonb language sql stable security definer set search_path = public as $$
    select jsonb_build_object(
        'id', s.id, 'semana', s.semana, 'titulo', s.titulo, 'votos', s.votos, 'puesto', p_puesto,
        'mio', s.autor = auth.uid(),
        'vote', exists (select 1 from public.retos_dj_votos v where v.set_id = s.id and v.votante = auth.uid()),
        'creado', s.creado,
        'autor', public.reto_dj_autor(s.autor),
        'subida', (select jsonb_build_object('id', c.id, 'titulo', c.titulo, 'artista', c.artista,
                                             'duracion', c.duracion, 'ruta', c.ruta, 'portada', c.portada,
                                             'estado', c.estado, 'usuario',
                                             case when (public.reto_dj_autor(s.autor) ->> 'anonimo')::boolean then ''
                                                  else (select usuario from public.perfiles where id = s.autor) end)
                     from public.canciones_subidas c where c.id = s.subida));
$$;

-- Reparte las insignias de una semana que ya terminó (una sola vez).
create or replace function public.reto_dj_cerrar(p_semana date)
returns void language plpgsql volatile security definer set search_path = public as $$
declare
    r public.retos_dj;
begin
    select * into r from public.retos_dj where semana = p_semana for update;
    if not found or r.cerrado is not null or now() < public.reto_dj_fin(p_semana) then return; end if;
    insert into public.retos_dj_insignias (semana, user_id, puesto, votos, set_id, titulo)
    select p_semana, x.autor, x.n, x.votos, x.id, x.titulo
      from (select s.autor, s.votos, s.id, s.titulo,
                   row_number() over (order by s.votos desc, s.creado, s.id)::smallint n
              from public.retos_dj_sets s
             where s.semana = p_semana and not s.oculto and s.votos > 0
               and exists (select 1 from public.canciones_subidas c where c.id = s.subida and c.estado = 'publicada')) x
     where x.n <= 3
    on conflict do nothing;
    update public.retos_dj set cerrado = now() where semana = p_semana;
end $$;

-- Lo que hace falta cada vez: crear la semana actual y cerrar las pasadas. Devuelve la semana actual.
create or replace function public.reto_dj_tic()
returns date language plpgsql volatile security definer set search_path = public as $$
declare
    hoy date := public.reto_dj_semana_de(now());
    s date;
begin
    for s in select semana from public.retos_dj
              where cerrado is null and semana < hoy order by semana limit 20 loop
        perform public.reto_dj_cerrar(s);
    end loop;
    perform public.reto_dj_crear_semana(hoy);
    return hoy;
end $$;

-- Una semana entera como la ve quien llama.
create or replace function public.reto_dj_json(p_semana date)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    r public.retos_dj;
    yo uuid := auth.uid();
    abierto boolean := public.reto_dj_abierto(p_semana);
begin
    select * into r from public.retos_dj where semana = p_semana;
    if not found then
        return jsonb_build_object('semana', p_semana, 'existe', false, 'abierto', abierto,
            'desde', (extract(epoch from public.reto_dj_inicio(p_semana)) * 1000)::bigint,
            'hasta', (extract(epoch from public.reto_dj_fin(p_semana)) * 1000)::bigint);
    end if;
    return jsonb_build_object(
        'semana', r.semana, 'existe', true, 'abierto', abierto, 'cerrado', r.cerrado is not null,
        'desde', (extract(epoch from public.reto_dj_inicio(r.semana)) * 1000)::bigint,
        'hasta', (extract(epoch from public.reto_dj_fin(r.semana)) * 1000)::bigint,
        'ahora', (extract(epoch from clock_timestamp()) * 1000)::bigint,
        'canciones', r.canciones,
        'votos_max', 3,
        'mis_votos', (select count(*) from public.retos_dj_votos v where v.votante = yo and v.semana = r.semana),
        'participantes', (select count(*) from public.retos_dj_sets s where s.semana = r.semana and not s.oculto),
        'mi_set', (select public.reto_dj_set_json(s, null) from public.retos_dj_sets s
                    where s.semana = r.semana and s.autor = yo),
        -- ranking: más votos primero; a igualdad, quien se inscribió antes
        'sets', coalesce((select jsonb_agg(public.reto_dj_set_json(x.s, x.n) order by x.n)
                            from (select s, row_number() over (order by s.votos desc, s.creado, s.id)::int n
                                    from public.retos_dj_sets s
                                   where s.semana = r.semana and public.reto_dj_set_visible(s)
                                   order by s.votos desc, s.creado, s.id limit 100) x), '[]'::jsonb),
        'insignias', coalesce((select jsonb_agg(jsonb_build_object('puesto', i.puesto, 'votos', i.votos,
                                                                   'titulo', i.titulo, 'set_id', i.set_id,
                                                                   'autor', public.reto_dj_autor(i.user_id))
                                                order by i.puesto)
                                 from public.retos_dj_insignias i
                                where i.semana = r.semana and not public.hay_bloqueo(yo, i.user_id)), '[]'::jsonb));
end $$;

-- ---------------------------------------------------------------- leer
-- El reto de esta semana (lo crea si hace falta). Si no hay canciones suficientes: existe = false.
create or replace function public.reto_dj_actual()
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    hoy date;
begin
    if auth.uid() is null then raise exception 'Entra con tu cuenta para ver el reto de DJ.'; end if;
    hoy := public.reto_dj_tic();
    return public.reto_dj_json(hoy);
end $$;

-- Una semana pasada (con su ranking final e insignias).
create or replace function public.reto_dj_semana(p_semana date)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
begin
    if auth.uid() is null then raise exception 'Entra con tu cuenta para ver el reto de DJ.'; end if;
    perform public.reto_dj_tic();
    return public.reto_dj_json(public.reto_dj_semana_de(public.reto_dj_inicio(p_semana) + interval '1 hour'));
end $$;

-- Las últimas semanas, de la más nueva a la más vieja, con su ganador.
create or replace function public.reto_dj_semanas(p_cuantas int default 8)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare yo uuid := auth.uid();
begin
    if yo is null then raise exception 'Entra con tu cuenta para ver el reto de DJ.'; end if;
    perform public.reto_dj_tic();
    return coalesce((select jsonb_agg(jsonb_build_object(
                'semana', r.semana, 'abierto', public.reto_dj_abierto(r.semana), 'cerrado', r.cerrado is not null,
                'participantes', (select count(*) from public.retos_dj_sets s where s.semana = r.semana and not s.oculto),
                'ganador', (select jsonb_build_object('autor', public.reto_dj_autor(i.user_id), 'votos', i.votos,
                                                      'titulo', i.titulo)
                              from public.retos_dj_insignias i
                             where i.semana = r.semana and i.puesto = 1 and not public.hay_bloqueo(yo, i.user_id)))
             order by r.semana desc)
           from (select * from public.retos_dj order by semana desc
                  limit greatest(1, least(coalesce(p_cuantas, 8), 52))) r), '[]'::jsonb);
end $$;

-- Mis canciones subidas ESTA semana que pueden ser el set del reto (no retiradas).
create or replace function public.reto_dj_mis_sets()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare yo uuid := auth.uid();
begin
    if yo is null then raise exception 'Entra con tu cuenta para participar en el reto.'; end if;
    return coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'titulo', c.titulo, 'artista', c.artista,
                                                         'duracion', c.duracion, 'estado', c.estado,
                                                         'ruta', c.ruta, 'portada', c.portada, 'creado', c.creado)
                                      order by c.creado desc)
                       from public.canciones_subidas c
                      where c.user_id = yo and c.estado <> 'retirada'
                        and c.creado >= public.reto_dj_inicio(public.reto_dj_semana_de(now()))), '[]'::jsonb);
end $$;

-- Las insignias de una persona (mismas reglas que su perfil: amigos, o perfil público de mayor de edad).
create or replace function public.reto_dj_insignias_de(p_usuario text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    p public.perfiles;
    yo uuid := auth.uid();
begin
    if yo is null then return null; end if;
    select * into p from public.perfiles where usuario = lower(btrim(replace(coalesce(p_usuario, ''), '@', '')));
    if p.id is null or public.hay_bloqueo(yo, p.id) then return null; end if;
    if not (p.id = yo or public.son_amigos(yo, p.id) or (p.perfil_publico and public.es_mayor(p.id))) then
        return null;
    end if;
    return coalesce((select jsonb_agg(jsonb_build_object('semana', i.semana, 'puesto', i.puesto, 'votos', i.votos,
                                                         'titulo', i.titulo) order by i.semana desc, i.puesto)
                       from public.retos_dj_insignias i where i.user_id = p.id), '[]'::jsonb);
end $$;

-- ---------------------------------------------------------------- participar
-- Inscribe (o cambia) mi set de esta semana. p_temas: los video_id de las canciones que suenan en el set.
create or replace function public.reto_dj_participar(p_subida uuid, p_temas text[], p_titulo text default null)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    hoy date;
    r public.retos_dj;
    c public.canciones_subidas;
    v_temas text[];
    faltan int;
    previo public.retos_dj_sets;
    t text;
begin
    if yo is null then raise exception 'Entra con tu cuenta para participar en el reto.'; end if;
    hoy := public.reto_dj_tic();
    select * into r from public.retos_dj where semana = hoy;
    if not found then raise exception 'El reto de esta semana todavía no tiene canciones. Vuelve más tarde.'; end if;
    perform pg_advisory_xact_lock(hashtext('reto-dj-participar'), hashtext(yo::text));
    select * into c from public.canciones_subidas where id = p_subida;
    if not found or c.user_id <> yo then
        raise exception 'Elige un set que hayas subido tú a la Comunidad.';
    end if;
    if c.estado = 'retirada' then raise exception 'Ese set fue retirado de la Comunidad: elige otro.'; end if;
    if c.creado < public.reto_dj_inicio(hoy) then
        raise exception 'El set tiene que estar grabado y subido esta semana.';
    end if;
    select coalesce(array_agg(distinct x), '{}') into v_temas
      from unnest(coalesce(p_temas, '{}'::text[])) x where x ~ '^[A-Za-z0-9_-]{11}$';
    if cardinality(v_temas) > 100 then raise exception 'Esa lista de temas es demasiado larga.'; end if;
    select count(*) into faltan from jsonb_array_elements(r.canciones) o where not ((o ->> 'video_id') = any (v_temas));
    if faltan > 0 then
        raise exception 'A tu set le % % de las 5 canciones del reto.', case when faltan = 1 then 'falta' else 'faltan' end, faltan;
    end if;
    t := left(btrim(regexp_replace(coalesce(nullif(btrim(p_titulo), ''), c.titulo), '[[:space:][:cntrl:]]+', ' ', 'g')), 80);
    select * into previo from public.retos_dj_sets where semana = hoy and autor = yo for update;
    if found then
        if previo.subida <> c.id then
            delete from public.retos_dj_votos where set_id = previo.id;
            update public.retos_dj_sets set subida = c.id, temas = v_temas, titulo = t, votos = 0, creado = now()
             where id = previo.id;
        else
            update public.retos_dj_sets set temas = v_temas, titulo = t where id = previo.id;
        end if;
    else
        if exists (select 1 from public.retos_dj_sets where semana = hoy and subida = c.id) then
            raise exception 'Ese set ya está inscrito.';
        end if;
        insert into public.retos_dj_sets (semana, autor, subida, titulo, temas) values (hoy, yo, c.id, t, v_temas);
    end if;
    return public.reto_dj_json(hoy);
end $$;

-- Saca mi set del reto de esta semana.
create or replace function public.reto_dj_retirar()
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    hoy date;
begin
    if yo is null then raise exception 'Entra con tu cuenta para participar en el reto.'; end if;
    hoy := public.reto_dj_tic();
    if not public.reto_dj_abierto(hoy) then raise exception 'Esta semana ya terminó.'; end if;
    delete from public.retos_dj_sets where semana = hoy and autor = yo;
    return public.reto_dj_json(hoy);
end $$;

-- Votar (true) o quitar el voto (false) a un set de esta semana.
create or replace function public.reto_dj_votar(p_set bigint, p_voto boolean default true)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    s public.retos_dj_sets;
begin
    if yo is null then raise exception 'Entra con tu cuenta para votar.'; end if;
    perform public.reto_dj_tic();
    select * into s from public.retos_dj_sets where id = p_set for update;
    if not found or not public.reto_dj_set_visible(s) then raise exception 'Ese set ya no está en el reto.'; end if;
    if s.autor = yo then raise exception 'No puedes votar tu propio set.'; end if;
    if not public.reto_dj_abierto(s.semana) then raise exception 'Las votaciones de esa semana ya cerraron.'; end if;
    perform pg_advisory_xact_lock(hashtext('reto-dj-votar'), hashtext(yo::text));
    if coalesce(p_voto, true) then
        if not exists (select 1 from public.retos_dj_votos where set_id = s.id and votante = yo) then
            if (select count(*) from public.retos_dj_votos where votante = yo and semana = s.semana) >= 3 then
                raise exception 'Ya usaste tus 3 votos de esta semana. Quita uno para votar otro set.';
            end if;
            insert into public.retos_dj_votos (set_id, votante, semana) values (s.id, yo, s.semana);
        end if;
    else
        delete from public.retos_dj_votos where set_id = s.id and votante = yo;
    end if;
    update public.retos_dj_sets set votos = (select count(*) from public.retos_dj_votos v where v.set_id = s.id)
     where id = s.id;
    return public.reto_dj_json(s.semana);
end $$;

-- Moderación: ocultar (o volver a mostrar) un set. Solo el equipo de moderación de Caudal.
create or replace function public.reto_dj_ocultar(p_set bigint, p_oculto boolean default true)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    s public.retos_dj_sets;
begin
    if auth.uid() is null or not exists (select 1 from public.moderadores where user_id = auth.uid()) then
        raise exception 'Solo el equipo de moderación puede hacer eso.';
    end if;
    update public.retos_dj_sets set oculto = coalesce(p_oculto, true) where id = p_set returning * into s;
    if not found then raise exception 'Ese set ya no está en el reto.'; end if;
    return public.reto_dj_json(s.semana);
end $$;

-- ---------------------------------------------------------------- tarea semanal (si hay pg_cron)
do $$
begin
    if exists (select 1 from pg_extension where extname = 'pg_cron') then
        begin
            execute $c$select cron.schedule('caudal-retos-dj', '5 5 * * 1', 'select public.reto_dj_tic()')$c$;
        exception when others then
            raise notice 'No se pudo programar la tarea semanal del reto (se crea igual al abrirlo): %', sqlerrm;
        end;
    end if;
end $$;

-- ---------------------------------------------------------------- permisos
revoke all on function public.reto_dj_semana_de(timestamptz), public.reto_dj_inicio(date), public.reto_dj_fin(date),
    public.reto_dj_abierto(date), public.reto_dj_cancion(text, jsonb), public.reto_dj_crear_semana(date),
    public.reto_dj_set_visible(public.retos_dj_sets), public.reto_dj_autor(uuid),
    public.reto_dj_set_json(public.retos_dj_sets, int), public.reto_dj_cerrar(date), public.reto_dj_tic(),
    public.reto_dj_json(date)
    from public, anon, authenticated;

revoke all on function public.reto_dj_actual(), public.reto_dj_semana(date), public.reto_dj_semanas(int),
    public.reto_dj_mis_sets(), public.reto_dj_insignias_de(text), public.reto_dj_participar(uuid, text[], text),
    public.reto_dj_retirar(), public.reto_dj_votar(bigint, boolean), public.reto_dj_ocultar(bigint, boolean)
    from public, anon;
grant execute on function public.reto_dj_actual(), public.reto_dj_semana(date), public.reto_dj_semanas(int),
    public.reto_dj_mis_sets(), public.reto_dj_insignias_de(text), public.reto_dj_participar(uuid, text[], text),
    public.reto_dj_retirar(), public.reto_dj_votar(bigint, boolean), public.reto_dj_ocultar(bigint, boolean)
    to authenticated;
