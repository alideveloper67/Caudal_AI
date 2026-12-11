-- ================================================================ Caudal: dificultades de «Adivina la canción»
-- Tres dificultades al crear una partida (solo, duelo o grupo; en duelo y grupo todos juegan la MISMA):
--
--   · Fácil   : suenan 12 s desde el comienzo de la letra (entre el segundo 10 y el 17, donde suele
--               empezar la primera estrofa). Las opciones falsas son de artistas distintos. Puntos ×0,75.
--   · Normal  : suenan 8 s de un punto cualquiera de la mitad de la canción (entre el 25 % y el 60 %),
--               como antes pero con 3 s más. Opciones engañosas. Puntos ×1.
--   · Difícil : suenan 5 s del estribillo (ver abajo) y las opciones son lo más parecidas posible.
--               Puntos ×1,5.
--
-- El estribillo: el servidor de Caudal no analiza audio ni guarda letras sincronizadas (no hay tabla de
-- letras en supabase/*.sql; las letras viven en el teléfono). Por eso se usa la mejor señal que hay: la
-- duración. El primer estribillo de una canción popular suele caer entre el 30 % y el 45 % de su
-- duración (después de la primera estrofa y el pre-coro), así que el fragmento difícil empieza ahí,
-- nunca en los primeros 10 s ni en los últimos 20 s. Las canciones sin duración conocida solo salen si
-- no hay otras (y entonces suenan desde el comienzo).
--
-- Opciones engañosas (Normal y Difícil): las 3 falsas se eligen primero del MISMO artista (de todo lo
-- que se escucha en Caudal, no solo de las 300 populares); si no tiene suficientes, de canciones
-- parecidas: mismo género (juego_genero_de), artistas que la misma gente escucha (escuchas de 30 días)
-- y popularidad parecida. Nunca dos versiones de la misma canción: el título se compara «limpio»
-- (sin «(Letra)», «Lyrics», «Live», «Remix», «Official Video», «feat. …», tildes ni signos) y si uno
-- contiene al otro también cuenta como la misma. En Fácil, cada opción es de un artista distinto.
--
-- Rapidez (crear partida tardaba ~3 s; con género, más): ahora
--   · juegos_catalogo guarda cada canción con su título y artista limpios y su género (este último se
--     calcula una sola vez por canción); se pone al día leyendo SOLO las escuchas nuevas (por id).
--   · juegos_banco_cache guarda 10 minutos la lista de las 800 más escuchadas (la cuenta de personas
--     por canción era lo lento); «lo que escuchan tus amigos» se cuenta siempre al momento.
--
-- Canción que no suena: si el teléfono no puede sonar el fragmento (video borrado, bloqueado en el
-- país...), la app pide adivina_cambiar(partida, n): esa pregunta se cambia por otra SOLO para quien la
-- pide, solo si aún no vio las opciones (no hay ventaja: no sabe cuáles eran) y como mucho 3 veces por
-- partida. No cuenta como fallo.
--
-- Compatibilidad con las apps ya publicadas (3.1.0): adivina_crear se rehace con un parámetro más,
-- p_dificultad, con valor por defecto 'normal' (se borra la versión de 5 parámetros para que PostgREST
-- no tenga dos candidatas). La llamada vieja (p_modo, p_fuente, p_genero, p_rival, p_grupo) sigue
-- funcionando y crea partidas normales. adivina_pregunta sigue mandando 'fragmento_s', que esas apps
-- ya respetan.
--
-- Se pega en el SQL Editor de Supabase DESPUÉS de juegos_musicales.sql. Se puede repetir. Si algún día
-- se vuelve a pegar juegos_musicales.sql, hay que pegar este otra vez después (aquél vuelve a crear la
-- versión de 5 parámetros).
-- Pruebas: supabase/pruebas/adivina_dificultad.prueba.mjs.

-- ================================================================ 1. tablas
alter table public.juegos_adivina add column if not exists dificultad text not null default 'normal';
do $$
begin
    if not exists (select 1 from pg_constraint where conname = 'juegos_adivina_dificultad_valida') then
        alter table public.juegos_adivina add constraint juegos_adivina_dificultad_valida
            check (dificultad in ('facil', 'normal', 'dificil'));
    end if;
end $$;
-- la pregunta que le tocó a esta persona si se cambió porque no sonaba (null = la de la partida)
alter table public.juegos_adivina_turnos add column if not exists cambio jsonb;
alter table public.juegos_adivina_jugadores add column if not exists cambios smallint not null default 0;

-- Cada canción que se escucha en Caudal, limpia y lista para comparar.
create table if not exists public.juegos_catalogo (
    vid           text primary key check (vid ~ '^[A-Za-z0-9_-]{11}$'),
    cancion       jsonb not null,               -- juego_cancion(): video_id, titulo, artista, miniatura, duracion
    titulo_base   text not null,                -- adivina_titulo_base(titulo)
    artista_base  text not null,                -- adivina_artista_base(artista)
    datos_genero  jsonb not null default '{}'::jsonb, -- lo que juego_genero_de necesita (sin nada personal)
    genero        text,
    genero_listo  boolean not null default false,
    con_escucha   boolean not null default false, -- alguien la escuchó de verdad (no solo un me gusta)
    visto         timestamptz not null default now()
);
create index if not exists juegos_catalogo_artista on public.juegos_catalogo (artista_base);

create table if not exists public.juegos_catalogo_marca (
    id              smallint primary key default 1 check (id = 1),
    ultima_escucha  bigint not null default 0,  -- id de la última escucha ya leída
    actualizado     timestamptz not null default now()
);

create table if not exists public.juegos_banco_cache (
    clave      text primary key,
    calculado  timestamptz not null default now(),
    filas      jsonb not null
);

alter table public.juegos_catalogo       enable row level security;
alter table public.juegos_catalogo_marca enable row level security;
alter table public.juegos_banco_cache    enable row level security;
revoke all on public.juegos_catalogo, public.juegos_catalogo_marca, public.juegos_banco_cache from anon, authenticated;

-- ================================================================ 2. comparar canciones
-- El título «limpio»: sin tildes, sin lo que va entre paréntesis o corchetes, sin «feat. …» y sin las
-- etiquetas de las subidas (letra, lyrics, live, remix, official video...). Si no queda nada, el título
-- plano.
create or replace function public.adivina_titulo_base(t text)
returns text language sql immutable set search_path = public as $$
    select coalesce(nullif(btrim(regexp_replace(regexp_replace(regexp_replace(regexp_replace(
               public.juego_plano(t),
               '[\(\[\{][^\)\]\}]*[\)\]\}]', ' ', 'g'),
               '\s(feat|ft|featuring|prod)(\.|\s).*$', ' ', 'g'),
               '(^|[^a-z0-9])(official|oficial|video|videoclip|audio|lyrics|lyric|letra|letras|live|en vivo|remix|'
               'remastered|remaster|remasterizado|version|acoustic|acustico|karaoke|cover|slowed|reverb|sped up|'
               'visualizer|visualizador|hd|hq|4k|explicit|clip)(?=$|[^a-z0-9])', ' ', 'g'),
               '[^a-z0-9]+', ' ', 'g')), ''),
           -- títulos sin letras latinas (coreano, japonés...): el título plano tal cual
           btrim(regexp_replace(public.juego_plano(t), '\s+', ' ', 'g')));
$$;

-- El artista principal «limpio»: el primero antes de «,», «&», «x», «feat.»...; sin «- Topic» ni «VEVO».
create or replace function public.adivina_artista_base(a text)
returns text language sql immutable set search_path = public as $$
    select coalesce(nullif(btrim(regexp_replace(regexp_replace(regexp_replace(
               public.juego_plano(a),
               '\s*(,|&|\+|\sx\s|\sfeat(\.|\s)|\sft(\.|\s)|\sfeaturing\s|\scon\s).*$', ''),
               '(\s-\s)?\stopic$|vevo$|\s(oficial|official)$', ''),
               '[^a-z0-9]+', ' ', 'g')), ''),
           btrim(regexp_replace(public.juego_plano(a), '\s+', ' ', 'g')));
$$;

-- ¿Son la misma canción (o casi)? Mismo título limpio, o uno contiene al otro como palabras enteras
-- («Hello» y «Adele Hello»). Ante la duda, sí: una opción menos nunca estropea la pregunta.
create or replace function public.adivina_parecidas(a text, b text)
returns boolean language sql immutable as $$
    select coalesce(a, '') = coalesce(b, '')
        or coalesce(least(length(a), length(b)) >= 4
            and (position(' ' || b || ' ' in ' ' || a || ' ') > 0 or position(' ' || a || ' ' in ' ' || b || ' ') > 0), false);
$$;

-- Lo que juego_genero_de necesita de una pista (sin rutas ni nada personal).
create or replace function public.adivina_datos_genero(d jsonb)
returns jsonb language sql immutable as $$
    select jsonb_strip_nulls(jsonb_build_object(
        'titulo', left(d ->> 'titulo', 200), 'artista', left(d ->> 'artista', 200),
        'artistas', case when jsonb_typeof(d -> 'artistas') = 'array'
                         then jsonb_build_array(jsonb_build_object('nombre', left(d -> 'artistas' -> 0 ->> 'nombre', 200))) end,
        'album', case when jsonb_typeof(d -> 'album') = 'object' then jsonb_build_object('nombre', left(d -> 'album' ->> 'nombre', 200))
                      when jsonb_typeof(d -> 'album') = 'string' then to_jsonb(left(d ->> 'album', 200)) end,
        'subtitulo', left(d ->> 'subtitulo', 200), 'genero', left(d ->> 'genero', 60)));
$$;

-- ================================================================ 3. reglas de cada dificultad
create or replace function public.adivina_dificultad_valida(p text)
returns text language sql immutable as $$
    select case when lower(btrim(coalesce(p, ''))) in ('', 'normal') then 'normal'
                when lower(btrim(p)) in ('facil', 'fácil') then 'facil'
                when lower(btrim(p)) in ('dificil', 'difícil') then 'dificil' end;
$$;

create or replace function public.adivina_dificultad_nombre(p text)
returns text language sql immutable as $$
    select case p when 'facil' then 'Fácil' when 'dificil' then 'Difícil' else 'Normal' end;
$$;

-- Cuánto valen los puntos de cada acierto.
create or replace function public.adivina_factor(p text)
returns numeric language sql immutable as $$
    select case p when 'facil' then 0.75 when 'dificil' then 1.5 else 1.0 end;
$$;

-- Segundos que suena el fragmento.
create or replace function public.adivina_fragmento_s(p text)
returns int language sql immutable as $$
    select case p when 'facil' then 12 when 'dificil' then 5 else 8 end;
$$;

-- Desde qué segundo suena. p_azar entre 0 y 1 (random() al armar; fijo en las pruebas).
--   fácil  : entre el 10 y el 17 (el comienzo de la letra), sin pasar del final
--   normal : entre el 25 % y el 60 % (como antes), nunca en los últimos 15 s
--   difícil: entre el 30 % y el 45 % (el primer estribillo), nunca en los primeros 10 s ni en los últimos 20 s
create or replace function public.adivina_inicio(p_dificultad text, p_duracion int, p_azar double precision)
returns int language sql immutable as $$
    select case
        when coalesce(p_duracion, 0) < 60 then 0
        when p_dificultad = 'facil' then greatest(0, least(10 + floor(p_azar * 8)::int, p_duracion - 12 - 10))
        when p_dificultad = 'dificil' then greatest(10, least(floor(p_duracion * (0.30 + p_azar * 0.15))::int, p_duracion - 5 - 20))
        else greatest(10, least(floor(p_duracion * (0.25 + p_azar * 0.35))::int, p_duracion - 15))
    end;
$$;

-- ================================================================ 4. el catálogo al día
-- Lee las escuchas nuevas (por id, como mucho p_lote) y las guarda limpias. Si otra partida ya lo está
-- haciendo, no espera: sigue con lo que hay.
create or replace function public.adivina_catalogo_al_dia(p_lote int default 4000)
returns int language plpgsql volatile security definer set search_path = public as $$
declare
    desde bigint;
    hasta bigint;
    n int := 0;
begin
    if not pg_try_advisory_xact_lock(hashtext('adivina-catalogo')) then return 0; end if;
    insert into public.juegos_catalogo_marca (id) values (1) on conflict do nothing;
    select ultima_escucha into desde from public.juegos_catalogo_marca where id = 1;
    with lote as (
        select e.id, e.clave, e.datos from public.escuchas e
         where e.id > desde order by e.id limit greatest(coalesce(p_lote, 4000), 1)
    ), una as (
        select distinct on (substr(l.clave, 4)) substr(l.clave, 4) v, l.datos d
          from lote l
         where l.clave ~ '^yt:[A-Za-z0-9_-]{11}$' and nullif(btrim(coalesce(l.datos ->> 'titulo', '')), '') is not null
         order by substr(l.clave, 4), l.id desc
    ), limpia as (
        select u.v, public.juego_cancion(u.v, u.d) c, u.d from una u
    ), guardadas as (
        insert into public.juegos_catalogo (vid, cancion, titulo_base, artista_base, datos_genero, con_escucha)
        select l.v, l.c, public.adivina_titulo_base(l.c ->> 'titulo'), public.adivina_artista_base(l.c ->> 'artista'),
               public.adivina_datos_genero(l.d), true
          from limpia l
        on conflict (vid) do update set visto = now(), con_escucha = true
        returning 1
    )
    select (select max(id) from lote), (select count(*) from guardadas) into hasta, n;
    if hasta is not null then
        update public.juegos_catalogo_marca set ultima_escucha = hasta, actualizado = now() where id = 1;
    end if;
    -- lo que nadie escucha hace mucho se va (las escuchas duran 30 días)
    if random() < 0.02 then
        delete from public.juegos_catalogo where visto < now() - interval '120 days';
    end if;
    return n;
end $$;

-- Mete en el catálogo las canciones que falten (de una lista de ids) con sus datos de escuchas o me gusta.
create or replace function public.adivina_catalogo_completar(p_vids text[])
returns void language plpgsql volatile security definer set search_path = public as $$
declare
    faltan text[];
begin
    select coalesce(array_agg(v), '{}') into faltan from unnest(p_vids) v
     where not exists (select 1 from public.juegos_catalogo k where k.vid = v);
    if cardinality(faltan) = 0 then return; end if;
    insert into public.juegos_catalogo (vid, cancion, titulo_base, artista_base, datos_genero, con_escucha)
    select x.v, public.juego_cancion(x.v, x.d), public.adivina_titulo_base(public.juego_cancion(x.v, x.d) ->> 'titulo'),
           public.adivina_artista_base(public.juego_cancion(x.v, x.d) ->> 'artista'), public.adivina_datos_genero(x.d), x.escucha
      from (
        select distinct on (y.v) y.v, y.d, y.escucha from (
            select substr(e.clave, 4) v, e.datos d, true escucha, e.fecha
              from public.escuchas e where e.clave = any (select 'yt:' || f from unnest(faltan) f)
            union all
            select substr(m.clave, 4), m.datos, false, m.fecha
              from public.me_gusta m where m.clave = any (select 'yt:' || f from unnest(faltan) f)
        ) y
        where nullif(btrim(coalesce(y.d ->> 'titulo', '')), '') is not null
        order by y.v, y.escucha desc, y.fecha desc
      ) x
    on conflict (vid) do nothing;
end $$;

-- ================================================================ 5. de dónde salen las preguntas
-- Las canciones que pueden salir, como adivina_banco() pero rápido y con lo necesario para comparar:
-- [{vid, c (canción), gente, rk (puesto), tb, ab, g (género), vivo}] ordenado de más a menos gente.
--   popular: las 300 más escuchadas (30 días) o guardadas (90 días) en Caudal
--   genero : de las 800 más escuchadas, las de ese género
--   amigos : lo mismo pero solo de mis amigos que muestran sus estadísticas (se cuenta al momento)
create or replace function public.adivina_banco_rapido(p_fuente text, p_genero text, p_yo uuid)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    amigos uuid[];
    top jsonb;
    vids text[];
    salida jsonb;
begin
    if p_fuente = 'amigos' then
        select coalesce(array_agg(f), '{}') into amigos
          from public.juego_amigos_de(p_yo) f
          join public.perfiles p on p.id = f
         where coalesce(p.mostrar_top, true);
    else
        select filas into top from public.juegos_banco_cache where clave = 'top800' and calculado > now() - interval '10 minutes';
    end if;
    if top is null then
        with crudo as (
            select e.user_id, substr(e.clave, 4) v
              from public.escuchas e
             where e.clave ~ '^yt:[A-Za-z0-9_-]{11}$' and e.fecha > now() - interval '30 days' and e.fecha <= now() + interval '5 minutes'
               and (p_fuente <> 'amigos' or e.user_id = any (amigos))
            union all
            select m.user_id, substr(m.clave, 4)
              from public.me_gusta m
             where m.clave ~ '^yt:[A-Za-z0-9_-]{11}$' and m.fecha > now() - interval '90 days'
               and (p_fuente <> 'amigos' or m.user_id = any (amigos))
        ), juntas as (
            select c.v, count(distinct c.user_id)::int n from crudo c group by c.v
             order by count(distinct c.user_id) desc, c.v limit 800
        )
        select coalesce(jsonb_agg(jsonb_build_object('vid', j.v, 'gente', j.n) order by j.n desc, j.v), '[]'::jsonb) into top from juntas j;
        if p_fuente <> 'amigos' then
            insert into public.juegos_banco_cache (clave, calculado, filas) values ('top800', now(), top)
                on conflict (clave) do update set calculado = excluded.calculado, filas = excluded.filas;
        end if;
    end if;
    select coalesce(array_agg(t ->> 'vid'), '{}') into vids from jsonb_array_elements(top) t;
    perform public.adivina_catalogo_completar(vids);
    -- el género se calcula una sola vez por canción
    update public.juegos_catalogo k set genero = public.juego_genero_de(k.datos_genero), genero_listo = true
     where k.vid = any (vids) and not k.genero_listo;
    select coalesce(jsonb_agg(x.fila order by x.rk), '[]'::jsonb) into salida from (
        select jsonb_build_object('vid', k.vid, 'c', k.cancion, 'gente', (t.value ->> 'gente')::int, 'rk', t.ordinality,
                                  'tb', k.titulo_base, 'ab', k.artista_base, 'g', k.genero, 'vivo', k.con_escucha) fila,
               t.ordinality rk
          from jsonb_array_elements(top) with ordinality t
          join public.juegos_catalogo k on k.vid = t.value ->> 'vid'
         where (p_fuente = 'genero' and k.genero = p_genero)
            or (p_fuente <> 'genero' and t.ordinality <= 300)
    ) x;
    return salida;
end $$;

-- Arma p_total preguntas de una dificultad. p_ya: canciones que ya están en la partida ({vid, tb}),
-- para no repetirlas (al cambiar una pregunta). Null si no hay canciones suficientes.
create or replace function public.adivina_armar_dificultad(p_fuente text, p_genero text, p_yo uuid, p_total int,
                                                           p_dificultad text, p_ya jsonb default '[]'::jsonb)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    dif text := coalesce(public.adivina_dificultad_valida(p_dificultad), 'normal');
    banco jsonb;
    elegidas jsonb := '[]'::jsonb;
    vistos jsonb := coalesce(p_ya, '[]'::jsonb);
    salida jsonb := '[]'::jsonb;
    b jsonb;
    q jsonb;
    falsas jsonb;
    usados_ab text[];
    opciones jsonb;
    c record;
    pos int;
    dur int;
    frag int := public.adivina_fragmento_s(dif);
    q_ab text;
    q_g text;
    q_rk int;
begin
    perform public.adivina_catalogo_al_dia(4000);
    banco := public.adivina_banco_rapido(p_fuente, p_genero, p_yo);
    if jsonb_array_length(banco) < greatest(p_total, 4) then return null; end if;

    -- las preguntas: al azar, primero las que alguien escuchó de verdad y tienen duración conocida;
    -- nunca dos que sean la misma canción (otra subida, «(Letra)», «Live»...)
    for b in select value from jsonb_array_elements(banco)
              order by (coalesce((value ->> 'vivo')::boolean, false) and coalesce((value -> 'c' ->> 'duracion')::int, 0) >= 60) desc,
                       random() loop
        exit when jsonb_array_length(elegidas) >= p_total;
        if exists (select 1 from jsonb_array_elements(vistos) e
                    where e ->> 'vid' = b ->> 'vid' or public.adivina_parecidas(e ->> 'tb', b ->> 'tb')) then
            continue;
        end if;
        elegidas := elegidas || jsonb_build_array(b);
        vistos := vistos || jsonb_build_array(jsonb_build_object('vid', b ->> 'vid', 'tb', b ->> 'tb'));
    end loop;
    if jsonb_array_length(elegidas) < p_total then return null; end if;

    -- quién escucha a quién (para «artistas que la gente escucha junto»): solo en normal y difícil
    if dif <> 'facil' then
        create temp table if not exists adivina_oyentes (user_id uuid, ab text) on commit drop;
        truncate pg_temp.adivina_oyentes;
        insert into pg_temp.adivina_oyentes (user_id, ab)
        select distinct e.user_id, k.artista_base
          from public.escuchas e
          join public.juegos_catalogo k on k.vid = substr(e.clave, 4)
         where e.clave = any (select 'yt:' || (x ->> 'vid') from jsonb_array_elements(banco) x)
           and e.fecha > now() - interval '30 days' and k.artista_base <> '';
    end if;

    for q in select value from jsonb_array_elements(elegidas) loop
        q_ab := coalesce(q ->> 'ab', '');
        q_g := q ->> 'g';
        q_rk := coalesce((q ->> 'rk')::int, 0);
        falsas := '[]'::jsonb;
        usados_ab := array[q_ab];
        if dif = 'facil' then
            for c in select x ->> 'vid' vid, x -> 'c' ->> 'titulo' titulo, x -> 'c' ->> 'artista' artista, x ->> 'tb' tb, x ->> 'ab' ab
                       from jsonb_array_elements(banco) x
                      where x ->> 'vid' <> q ->> 'vid'
                      order by random() loop
                exit when jsonb_array_length(falsas) >= 3;
                if c.ab = any (usados_ab) or public.adivina_parecidas(c.tb, q ->> 'tb')
                   or exists (select 1 from jsonb_array_elements(falsas) f where public.adivina_parecidas(f ->> 'tb', c.tb)) then
                    continue;
                end if;
                falsas := falsas || jsonb_build_array(jsonb_build_object('titulo', c.titulo, 'artista', c.artista, 'tb', c.tb));
                usados_ab := usados_ab || c.ab;
            end loop;
        else
            for c in
                with afin as (
                    select o2.ab, count(distinct o1.user_id) n
                      from pg_temp.adivina_oyentes o1 join pg_temp.adivina_oyentes o2 on o2.user_id = o1.user_id and o2.ab <> o1.ab
                     where o1.ab = q_ab and q_ab <> ''
                     group by o2.ab
                )
                select y.titulo, y.artista, y.tb, y.ab from (
                    -- del mismo artista: de todo lo que se escucha en Caudal
                    select k.cancion ->> 'titulo' titulo, k.cancion ->> 'artista' artista, k.titulo_base tb, k.artista_base ab,
                           1000 + random() * 100 s
                      from public.juegos_catalogo k
                     where q_ab <> '' and k.artista_base = q_ab and k.vid <> q ->> 'vid'
                    union all
                    -- parecidas: mismo género, la misma gente las escucha, popularidad cercana (y algo de azar)
                    select x -> 'c' ->> 'titulo', x -> 'c' ->> 'artista', x ->> 'tb', x ->> 'ab',
                           case when q_g is not null and x ->> 'g' = q_g then 120 else 0 end
                           + least(coalesce(a.n, 0), 10) * 12
                           + greatest(0, 40 - abs(coalesce((x ->> 'rk')::int, 0) - q_rk) / 5.0)
                           + random() * 40
                      from jsonb_array_elements(banco) x
                      left join afin a on a.ab = x ->> 'ab'
                     where x ->> 'ab' is distinct from q_ab
                ) y
                order by y.s desc
                limit 80
            loop
                exit when jsonb_array_length(falsas) >= 3;
                if public.adivina_parecidas(c.tb, q ->> 'tb')
                   or exists (select 1 from jsonb_array_elements(falsas) f where public.adivina_parecidas(f ->> 'tb', c.tb)) then
                    continue;
                end if;
                falsas := falsas || jsonb_build_array(jsonb_build_object('titulo', c.titulo, 'artista', c.artista, 'tb', c.tb));
            end loop;
            -- por si con todo eso no alcanza: cualquiera del banco que no se parezca
            if jsonb_array_length(falsas) < 3 then
                for c in select x -> 'c' ->> 'titulo' titulo, x -> 'c' ->> 'artista' artista, x ->> 'tb' tb
                           from jsonb_array_elements(banco) x where x ->> 'vid' <> q ->> 'vid' order by random() loop
                    exit when jsonb_array_length(falsas) >= 3;
                    if public.adivina_parecidas(c.tb, q ->> 'tb')
                       or exists (select 1 from jsonb_array_elements(falsas) f where public.adivina_parecidas(f ->> 'tb', c.tb)) then
                        continue;
                    end if;
                    falsas := falsas || jsonb_build_array(jsonb_build_object('titulo', c.titulo, 'artista', c.artista, 'tb', c.tb));
                end loop;
            end if;
        end if;
        if jsonb_array_length(falsas) < 3 then return null; end if;
        pos := floor(random() * 4)::int;
        opciones := '[]'::jsonb;
        for i in 0..3 loop
            if i = pos then
                opciones := opciones || jsonb_build_array(jsonb_build_object('titulo', q -> 'c' ->> 'titulo', 'artista', q -> 'c' ->> 'artista'));
            else
                opciones := opciones || jsonb_build_array((falsas -> (case when i < pos then i else i - 1 end)) - 'tb');
            end if;
        end loop;
        dur := coalesce((q -> 'c' ->> 'duracion')::int, 0);
        salida := salida || jsonb_build_array(jsonb_build_object(
            'cancion', q -> 'c',
            'inicio', public.adivina_inicio(dif, dur, random()),
            'fragmento_s', frag,
            'momento', case when dur < 60 then 'comienzo' when dif = 'facil' then 'estrofa'
                            when dif = 'dificil' then 'estribillo' else 'medio' end,
            'opciones', opciones, 'correcta', pos));
    end loop;
    return salida;
end $$;

-- ================================================================ 6. lo que llama la app
-- La pregunta que le toca a quien llama en el turno n (la cambiada, si se cambió).
create or replace function public.adivina_pregunta_de(a public.juegos_adivina, t public.juegos_adivina_turnos)
returns jsonb language sql stable as $$
    select coalesce(t.cambio, a.preguntas -> (t.n - 1));
$$;

-- La partida como la ve quien llama (como en juegos_musicales.sql, con la dificultad y las preguntas
-- cambiadas).
create or replace function public.adivina_json(p_partida bigint)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    a public.juegos_adivina;
    yo uuid := auth.uid();
    mio public.juegos_adivina_jugadores;
    total int;
    termine boolean;
begin
    select * into a from public.juegos_adivina where id = p_partida;
    if not found then return null; end if;
    if a.modo = 'duelo' and not a.resuelto then perform public.adivina_resolver_duelo(a.id);
        select * into a from public.juegos_adivina where id = p_partida;
    end if;
    total := jsonb_array_length(a.preguntas);
    select * into mio from public.juegos_adivina_jugadores where partida = a.id and user_id = yo;
    termine := mio.terminado is not null;
    return jsonb_build_object(
        'id', a.id, 'modo', a.modo, 'fuente', a.fuente, 'genero', a.genero,
        'genero_nombre', public.juego_genero_nombre(a.genero), 'total', total,
        'dificultad', a.dificultad, 'dificultad_nombre', public.adivina_dificultad_nombre(a.dificultad),
        'fragmento_s', public.adivina_fragmento_s(a.dificultad), 'factor', public.adivina_factor(a.dificultad),
        'creada', (extract(epoch from a.creada) * 1000)::bigint,
        'vence', (extract(epoch from a.vence) * 1000)::bigint,
        'ahora', (extract(epoch from clock_timestamp()) * 1000)::bigint,
        'abierta', now() < a.vence,
        'creador', public.adivina_persona(a, a.creador),
        'rival', case when a.rival is not null then public.adivina_persona(a, a.rival) end,
        'grupo', case when a.grupo is not null then
                     (select jsonb_build_object('id', g.id, 'nombre', g.nombre) from public.grupos g where g.id = a.grupo) end,
        'limite_ms', public.adivina_limite_ms(),
        'yo', case when mio.user_id is not null then jsonb_build_object(
                  'puntos', mio.puntos, 'aciertos', mio.aciertos, 'respondidas', mio.respondidas, 'ms_total', mio.ms_total,
                  'racha_max', mio.racha_max, 'terminado', termine, 'rechazado', mio.rechazado, 'cambios', mio.cambios) end,
        'respuestas', coalesce((select jsonb_agg(jsonb_build_object(
                    'n', t.n, 'elegida', t.elegida, 'correcta', t.correcta, 'ms', t.ms, 'puntos', t.puntos,
                    'cancion', public.adivina_pregunta_de(a, t) -> 'cancion',
                    'correcta_idx', (public.adivina_pregunta_de(a, t) ->> 'correcta')::int) order by t.n)
                  from public.juegos_adivina_turnos t
                 where t.partida = a.id and t.user_id = yo and t.respondida is not null), '[]'::jsonb),
        'jugadores', case when a.modo = 'solo' or (a.modo = 'duelo' and not termine and now() < a.vence) then '[]'::jsonb
                     else coalesce((select jsonb_agg(jsonb_build_object(
                              'persona', public.adivina_persona(a, j.user_id), 'puntos', j.puntos, 'aciertos', j.aciertos,
                              'respondidas', j.respondidas, 'ms_total', j.ms_total, 'terminado', j.terminado is not null,
                              'rechazado', j.rechazado, 'yo', j.user_id = yo)
                              order by j.puntos desc, j.aciertos desc, j.ms_total, j.unido)
                         from public.juegos_adivina_jugadores j
                        where j.partida = a.id and (j.user_id = yo or not public.hay_bloqueo(yo, j.user_id))), '[]'::jsonb) end,
        'resuelto', a.resuelto,
        'resultado', case when a.modo <> 'duelo' or not a.resuelto then null
                          when a.ganador is null then 'empate'
                          when a.ganador = yo then 'ganaste' else 'perdiste' end);
end $$;

-- Crear una partida (como antes) con su dificultad: facil | normal (la de siempre) | dificil.
drop function if exists public.adivina_crear(text, text, text, uuid, uuid);
create or replace function public.adivina_crear(p_modo text, p_fuente text default 'popular', p_genero text default null,
                                                p_rival uuid default null, p_grupo uuid default null,
                                                p_dificultad text default 'normal')
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    preguntas jsonb;
    nueva bigint;
    m text := coalesce(p_modo, 'solo');
    f text := coalesce(p_fuente, 'popular');
    g text := nullif(btrim(lower(coalesce(p_genero, ''))), '');
    dif text := public.adivina_dificultad_valida(p_dificultad);
begin
    if yo is null then raise exception 'Entra con tu cuenta para jugar.'; end if;
    if m not in ('solo', 'duelo', 'grupo') then raise exception 'Ese modo de juego no existe.'; end if;
    if f not in ('popular', 'amigos', 'genero') then raise exception 'Elige de dónde salen las canciones.'; end if;
    if dif is null then raise exception 'Elige una dificultad: fácil, normal o difícil.'; end if;
    if f = 'genero' and public.juego_genero_nombre(g) is null then raise exception 'Elige un género.'; end if;
    if f <> 'genero' then g := null; end if;
    perform pg_advisory_xact_lock(hashtext('adivina-crear'), hashtext(yo::text));
    if (select count(*) from public.juegos_adivina where creador = yo and creada > now() - interval '1 day') >= 40 then
        raise exception 'Ya jugaste muchas partidas hoy. Descansa el oído y vuelve mañana.';
    end if;
    if m = 'duelo' then
        if p_rival is null or p_rival = yo or not public.son_amigos(yo, p_rival) or public.bloqueo_entre(yo, p_rival) then
            raise exception 'Solo puedes retar a tus amigos.';
        end if;
        if (select count(*) from public.juegos_adivina
             where modo = 'duelo' and creador = yo and rival = p_rival and not resuelto and vence > now()) >= 3 then
            raise exception 'Ya tienes 3 duelos sin terminar con esa persona. Espera a que los juegue.';
        end if;
    end if;
    if m = 'grupo' then
        if p_grupo is null or not exists (select 1 from public.grupo_miembros where grupo = p_grupo and user_id = yo) then
            raise exception 'Solo puedes crear partidas en tus grupos.';
        end if;
        if exists (select 1 from public.grupos where id = p_grupo and cerrado) then
            raise exception 'Ese grupo está cerrado.';
        end if;
        if (select count(*) from public.juegos_adivina where grupo = p_grupo and creada > now() - interval '1 day') >= 5 then
            raise exception 'Este grupo ya tiene 5 partidas hoy. Jueguen esas primero.';
        end if;
    end if;
    preguntas := public.adivina_armar_dificultad(f, g, yo, 10, dif);
    if preguntas is null then
        raise exception '%', case f when 'amigos' then 'Tus amigos todavía no escuchan suficientes canciones. Prueba con «Lo más popular».'
                                    when 'genero' then 'Aún no hay suficientes canciones de ese género. Prueba con otro o con «Lo más popular».'
                                    else 'Aún no hay suficientes canciones en Caudal para una partida. Vuelve en un rato.' end;
    end if;
    insert into public.juegos_adivina (modo, creador, rival, grupo, fuente, genero, preguntas, vence, dificultad)
    values (m, yo, case when m = 'duelo' then p_rival end, case when m = 'grupo' then p_grupo end, f, g, preguntas,
            now() + case m when 'duelo' then interval '48 hours' when 'grupo' then interval '24 hours' else interval '2 hours' end,
            dif)
    returning id into nueva;
    insert into public.juegos_adivina_jugadores (partida, user_id) values (nueva, yo);
    return public.adivina_json(nueva);
end $$;

-- La siguiente pregunta (como antes), con lo que suena según la dificultad.
create or replace function public.adivina_pregunta(p_partida bigint)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    a public.juegos_adivina;
    yo uuid := auth.uid();
    j public.juegos_adivina_jugadores;
    t public.juegos_adivina_turnos;
    k int;
    total int;
    q jsonb;
begin
    if yo is null then raise exception 'Entra con tu cuenta para jugar.'; end if;
    select * into a from public.juegos_adivina where id = p_partida;
    if not found or not public.adivina_puede(a, yo) then raise exception 'Esa partida ya no está disponible.'; end if;
    perform pg_advisory_xact_lock(hashtext('adivina-turno'), hashtext(a.id::text || yo::text));
    total := jsonb_array_length(a.preguntas);
    select * into j from public.juegos_adivina_jugadores where partida = a.id and user_id = yo;
    if j.rechazado then raise exception 'Rechazaste este duelo.'; end if;
    if j.terminado is not null then
        return jsonb_build_object('fin', true, 'partida', public.adivina_json(a.id));
    end if;
    if now() >= a.vence then raise exception 'Esta partida ya terminó.'; end if;
    if j.user_id is null then
        insert into public.juegos_adivina_jugadores (partida, user_id) values (a.id, yo) on conflict do nothing;
        select * into j from public.juegos_adivina_jugadores where partida = a.id and user_id = yo;
    end if;
    perform public.adivina_vencer(a.id, yo);
    select count(*) + 1 into k from public.juegos_adivina_turnos
     where partida = a.id and user_id = yo and respondida is not null;
    if k > total then
        perform public.adivina_si_termina(a.id, yo);
        return jsonb_build_object('fin', true, 'partida', public.adivina_json(a.id));
    end if;
    insert into public.juegos_adivina_turnos (partida, user_id, n) values (a.id, yo, k) on conflict do nothing;
    select * into t from public.juegos_adivina_turnos tt where tt.partida = a.id and tt.user_id = yo and tt.n = k;
    q := public.adivina_pregunta_de(a, t);
    return jsonb_build_object('fin', false, 'n', k, 'total', total, 'pista', q -> 'cancion',
                              'inicio', coalesce((q ->> 'inicio')::int, 0),
                              'fragmento_s', coalesce((q ->> 'fragmento_s')::int, 5),
                              'momento', coalesce(q ->> 'momento', 'medio'),
                              'dificultad', a.dificultad,
                              'puede_cambiar', t.mostrada is null and j.cambios < 3,
                              'limite_ms', public.adivina_limite_ms());
end $$;

-- Las 4 opciones de la pregunta n (las de la pregunta cambiada, si se cambió).
create or replace function public.adivina_opciones(p_partida bigint, p_n int)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    a public.juegos_adivina;
    yo uuid := auth.uid();
    t public.juegos_adivina_turnos;
    desde timestamptz;
begin
    if yo is null then raise exception 'Entra con tu cuenta para jugar.'; end if;
    select * into a from public.juegos_adivina where id = p_partida;
    if not found or not public.adivina_puede(a, yo) then raise exception 'Esa partida ya no está disponible.'; end if;
    select * into t from public.juegos_adivina_turnos where partida = a.id and user_id = yo and n = p_n for update;
    if not found then raise exception 'Primero escucha el fragmento.'; end if;
    if t.respondida is not null then raise exception 'Esa pregunta ya está respondida.'; end if;
    if t.mostrada is null then
        update public.juegos_adivina_turnos set mostrada = clock_timestamp()
         where partida = t.partida and user_id = t.user_id and n = t.n returning * into t;
    end if;
    desde := least(t.mostrada, t.servida + interval '20 seconds');
    return jsonb_build_object('n', t.n, 'opciones', public.adivina_pregunta_de(a, t) -> 'opciones',
        'limite_ms', public.adivina_limite_ms(),
        'restante_ms', greatest(0, public.adivina_limite_ms() - (extract(epoch from clock_timestamp() - desde) * 1000)::int));
end $$;

-- Responder (como antes); los puntos se multiplican según la dificultad.
create or replace function public.adivina_responder(p_partida bigint, p_n int, p_opcion int)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    a public.juegos_adivina;
    yo uuid := auth.uid();
    t public.juegos_adivina_turnos;
    j public.juegos_adivina_jugadores;
    q jsonb;
    v_ms int;
    v_ok boolean;
    v_racha int;
    v_pts int := 0;
    total int;
begin
    if yo is null then raise exception 'Entra con tu cuenta para jugar.'; end if;
    select * into a from public.juegos_adivina where id = p_partida;
    if not found or not public.adivina_puede(a, yo) then raise exception 'Esa partida ya no está disponible.'; end if;
    perform pg_advisory_xact_lock(hashtext('adivina-turno'), hashtext(a.id::text || yo::text));
    select * into t from public.juegos_adivina_turnos where partida = a.id and user_id = yo and n = p_n for update;
    if not found then raise exception 'Primero escucha el fragmento.'; end if;
    if t.respondida is not null then raise exception 'Esa pregunta ya está respondida.'; end if;
    if t.mostrada is null then raise exception 'Primero mira las opciones.'; end if;
    if p_opcion is not null and (p_opcion < 0 or p_opcion > 3) then raise exception 'Esa opción no existe.'; end if;
    q := public.adivina_pregunta_de(a, t);
    total := jsonb_array_length(a.preguntas);
    v_ms := (extract(epoch from clock_timestamp() - least(t.mostrada, t.servida + interval '20 seconds')) * 1000)::int;
    select * into j from public.juegos_adivina_jugadores where partida = a.id and user_id = yo for update;
    v_ok := v_ms <= public.adivina_limite_ms() + 2000 and p_opcion is not null and p_opcion = (q ->> 'correcta')::int;
    v_ms := least(greatest(v_ms, 0), public.adivina_limite_ms());
    v_racha := case when v_ok then j.racha + 1 else 0 end;
    if v_ok then v_pts := round(public.adivina_puntos(v_ms, v_racha) * public.adivina_factor(a.dificultad))::int; end if;
    update public.juegos_adivina_turnos
       set respondida = clock_timestamp(), elegida = p_opcion, correcta = v_ok, ms = v_ms, puntos = v_pts
     where partida = t.partida and user_id = t.user_id and n = t.n;
    update public.juegos_adivina_jugadores
       set puntos = puntos + v_pts, aciertos = aciertos + case when v_ok then 1 else 0 end, respondidas = respondidas + 1,
           ms_total = ms_total + v_ms, racha = v_racha, racha_max = greatest(racha_max, v_racha)
     where partida = a.id and user_id = yo;
    if v_ok and v_ms < 2000 then
        perform public.juego_dar_insignia(yo, 'adivina_rayo', 'adivina', 'Rayo', 'Acertaste una canción en menos de 2 segundos');
    end if;
    perform public.adivina_si_termina(a.id, yo);
    return jsonb_build_object('n', t.n, 'correcta', v_ok, 'correcta_idx', (q ->> 'correcta')::int, 'elegida', p_opcion,
        'ms', v_ms, 'puntos', v_pts, 'racha', v_racha, 'cancion', q -> 'cancion', 'fin', t.n >= total,
        'total_puntos', j.puntos + v_pts, 'dificultad', a.dificultad);
end $$;

-- Esta canción no suena en mi teléfono: cámbiala por otra (solo para mí, antes de ver las opciones, como
-- mucho 3 veces por partida). Devuelve la pregunta nueva, como adivina_pregunta.
create or replace function public.adivina_cambiar(p_partida bigint, p_n int)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    a public.juegos_adivina;
    yo uuid := auth.uid();
    t public.juegos_adivina_turnos;
    j public.juegos_adivina_jugadores;
    ya jsonb;
    nueva jsonb;
    q jsonb;
begin
    if yo is null then raise exception 'Entra con tu cuenta para jugar.'; end if;
    select * into a from public.juegos_adivina where id = p_partida;
    if not found or not public.adivina_puede(a, yo) then raise exception 'Esa partida ya no está disponible.'; end if;
    if now() >= a.vence then raise exception 'Esta partida ya terminó.'; end if;
    perform pg_advisory_xact_lock(hashtext('adivina-turno'), hashtext(a.id::text || yo::text));
    select * into t from public.juegos_adivina_turnos where partida = a.id and user_id = yo and n = p_n for update;
    if not found then raise exception 'Primero escucha el fragmento.'; end if;
    if t.respondida is not null then raise exception 'Esa pregunta ya está respondida.'; end if;
    if t.mostrada is not null then raise exception 'Ya viste las opciones de esta canción: respóndela.'; end if;
    select * into j from public.juegos_adivina_jugadores where partida = a.id and user_id = yo for update;
    if j.cambios >= 3 then raise exception 'Ya cambiaste 3 canciones en esta partida. Responde esta igual.'; end if;
    -- lo que ya está en la partida (de todos) y lo que ya me cambiaron, para no repetir
    select coalesce(jsonb_agg(jsonb_build_object('vid', x ->> 'video_id', 'tb', public.adivina_titulo_base(x ->> 'titulo'))), '[]'::jsonb)
      into ya
      from (select p -> 'cancion' x from jsonb_array_elements(a.preguntas) p
            union all
            select tt.cambio -> 'cancion' from public.juegos_adivina_turnos tt
             where tt.partida = a.id and tt.user_id = yo and tt.cambio is not null) s;
    nueva := public.adivina_armar_dificultad(a.fuente, a.genero, a.creador, 1, a.dificultad, ya);
    if nueva is null and a.fuente <> 'popular' then
        nueva := public.adivina_armar_dificultad('popular', null, a.creador, 1, a.dificultad, ya);
    end if;
    if nueva is null then raise exception 'No hay otra canción a mano. Responde esta igual.'; end if;
    update public.juegos_adivina_turnos set cambio = nueva -> 0, servida = clock_timestamp()
     where partida = t.partida and user_id = t.user_id and n = t.n returning * into t;
    update public.juegos_adivina_jugadores set cambios = cambios + 1 where partida = a.id and user_id = yo;
    q := nueva -> 0;
    return jsonb_build_object('fin', false, 'n', t.n, 'total', jsonb_array_length(a.preguntas), 'pista', q -> 'cancion',
                              'inicio', coalesce((q ->> 'inicio')::int, 0),
                              'fragmento_s', coalesce((q ->> 'fragmento_s')::int, 5),
                              'momento', coalesce(q ->> 'momento', 'medio'),
                              'dificultad', a.dificultad,
                              'puede_cambiar', j.cambios + 1 < 3, 'cambiada', true,
                              'limite_ms', public.adivina_limite_ms());
end $$;

-- ================================================================ 7. permisos
do $$
declare f text;
begin
    foreach f in array array[
        'adivina_crear(text, text, text, uuid, uuid, text)', 'adivina_cambiar(bigint, int)',
        'adivina_pregunta(bigint)', 'adivina_opciones(bigint, int)', 'adivina_responder(bigint, int, int)']
    loop
        execute format('revoke all on function public.%s from public, anon', f);
        execute format('grant execute on function public.%s to authenticated', f);
    end loop;
    foreach f in array array[
        'adivina_titulo_base(text)', 'adivina_artista_base(text)', 'adivina_parecidas(text, text)',
        'adivina_datos_genero(jsonb)', 'adivina_dificultad_valida(text)', 'adivina_dificultad_nombre(text)',
        'adivina_factor(text)', 'adivina_fragmento_s(text)', 'adivina_inicio(text, int, double precision)',
        'adivina_catalogo_al_dia(int)', 'adivina_catalogo_completar(text[])', 'adivina_banco_rapido(text, text, uuid)',
        'adivina_armar_dificultad(text, text, uuid, int, text, jsonb)',
        'adivina_pregunta_de(public.juegos_adivina, public.juegos_adivina_turnos)', 'adivina_json(bigint)']
    loop
        execute format('revoke all on function public.%s from public, anon, authenticated', f);
    end loop;
end $$;

-- ================================================================ 8. el catálogo, lleno desde ya
-- (la primera vez lee las escuchas de los últimos 30 días; las siguientes, solo lo nuevo)
select public.adivina_catalogo_al_dia(200000);
