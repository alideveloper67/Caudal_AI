-- ================================================================ Caudal: mapa musical
-- «Mapa musical»: lo más escuchado en tu ciudad y en tu país durante los últimos 7 días.
--
-- Qué se guarda (solo si la persona lo activa con «Sumar mis escuchas al mapa de mi ciudad», que viene
-- apagado):
--   · mapa_ciudades: la CIUDAD (nombre, país y las coordenadas de la ciudad redondeadas a 0,1°, unos
--     11 km). Nunca el GPS ni coordenadas de la persona: la app manda la ciudad que la persona escribió
--     (la misma de «Tu día», geocodificada con Open-Meteo) y aquí se vuelve a redondear por si acaso.
--     Dos personas de la misma ciudad comparten la fila (mismo país y nombre a menos de 0,5°).
--   · mapa_miembros: qué cuenta suma en qué ciudad y desde cuándo. Quitarla borra la fila (y la ciudad
--     si se queda sin nadie) y vacía lo calculado de esa ciudad y de su país al momento.
--
-- De dónde salen los rankings: de public.escuchas (las «escuchas sincronizadas» que ya usan los retos y
-- Adivina la canción de juegos_musicales.sql), solo canciones de YouTube (clave yt:<11>; nunca archivos
-- propios, cuyo nombre podría decir algo privado), de los últimos 7 días y SOLO desde que la persona
-- activó el mapa (lo de antes no cuenta: el sí no es retroactivo).
--
-- Anonimato:
--   · k-anonimato: una ciudad (o un país) solo se enseña si hay al menos 5 personas distintas que
--     escucharon algo en esos 7 días. Con menos, no existe para nadie (ni su nombre).
--   · Una canción o un artista solo entra al top si lo escucharon al menos 3 personas distintas de ese
--     lugar: así nadie puede descubrir lo que escuchó una sola persona, ni llenando una ciudad pequeña
--     de cuentas falsas (tendrían que escuchar ellas mismas lo que quieren descubrir).
--   · Cada persona cuenta una vez por canción (más un peso por repeticiones con tope de 5), así que nadie
--     arrastra el ranking escuchando en bucle.
--   · El número de oyentes sale redondeado hacia abajo (de 5 en 5; de 10 en 10 desde 100).
--   · Nunca se devuelve quién escuchó qué: ni ids, ni nombres, ni cifras por canción.
--
-- Menores: pueden activarlo y suman igual que todos, pero en un lugar con menos de 10 oyentes solo
--   cuentan los mayores de edad (y hacen falta 5 mayores para enseñarlo). Así, en una ciudad chica donde
--   unos pocos se conocen, lo que escucha un menor nunca se mezcla en un grupo pequeño; en grupos de 10 o
--   más se pierde entre los demás como cualquiera. Nunca se ve quién es menor.
--
-- Bloqueos: el resultado es EL MISMO para todos los que lo miran (no se calcula «para» nadie). Quitar de
--   la cuenta a quien te bloqueó parecería respetarlo, pero lo delataría: si tu mapa de Lima saliera
--   distinto que el de los demás, sabrías que quien te bloqueó vive en Lima. Como nunca sale nadie con
--   nombre, el bloqueo queda protegido justamente por no tratar a nadie distinto.
--
-- Tope de cambios de ciudad: 3 en 24 horas y uno cada 10 minutos (volver a sumarse tras quitarla cuenta
--   como cambio). Así nadie se «muda» de ciudad en ciudad para sondear lugares pequeños. Quitar la ciudad
--   se permite siempre.
--
-- Quien vive en una ciudad con menos de 5 personas solo ve el nombre de su ciudad y que aún no se enseña:
--   nunca su top ni cuántos oyentes tiene.
--
-- Lo calculado se guarda 10 minutos (mapa_cache, igual para todos) para no recalcular en cada visita.
--
-- RPC para la app (con sesión):
--   mapa_mi_ciudad(p_ciudad jsonb default null, p_quitar boolean default false) → mi estado
--       p_ciudad = {nombre, pais (código de 2 letras), pais_nombre, lat, lon}: guardar o cambiar ciudad
--       p_quitar = true: dejar de sumar (borra mi ciudad del servidor)
--       sin nada: solo leer → {activo, ciudad: {id, nombre, pais, pais_nombre, lat, lon} | null, desde}
--   mapa_ciudades(p_pais text default null) → {pais, pais_nombre, oyentes, canciones, artistas,
--       ciudades: [{id, nombre, lat, lon, oyentes, cancion, artista, mia}], paises: [{pais, nombre,
--       oyentes}], mi_ciudad: {id, nombre, pais, visible} | null}
--   mapa_ciudad(p_ciudad_id bigint) → {id, nombre, pais, pais_nombre, lat, lon, mia, visible, oyentes,
--       canciones (20), artistas (20)}; una ciudad que no se puede enseñar → {id, visible: false} (con
--       su nombre solo si es la mía)
--
-- Se pega en el SQL Editor de Supabase DESPUÉS de esquema.sql, social.sql y juegos_musicales.sql
-- (usa juego_cancion y juego_plano). Solo AÑADE y se puede repetir sin romper nada.
-- Pruebas: supabase/pruebas/mapa_musical.prueba.mjs.

-- ================================================================ 1. tablas
create table if not exists public.mapa_ciudades (
    id          bigint generated always as identity primary key,
    pais        text not null check (pais ~ '^[A-Z]{2}$'),
    pais_nombre text not null default '' check (length(pais_nombre) <= 60),
    nombre      text not null check (length(nombre) between 1 and 80),
    plano       text not null,
    lat         numeric(4, 1) not null check (lat between -90 and 90),
    lon         numeric(4, 1) not null check (lon between -180 and 180),
    creada      timestamptz not null default now()
);
create index if not exists mapa_ciudades_pais on public.mapa_ciudades (pais, plano);

create table if not exists public.mapa_miembros (
    user_id   uuid primary key references auth.users (id) on delete cascade,
    ciudad_id bigint not null references public.mapa_ciudades (id) on delete cascade,
    desde     timestamptz not null default now()
);
create index if not exists mapa_miembros_ciudad on public.mapa_miembros (ciudad_id);

-- Cuándo se puso o cambió la ciudad (para el tope: 3 cambios en 24 h y uno cada 10 minutos). Sobrevive a
-- quitar la ciudad a propósito: si no, quitar y volver a sumarse esquivaría el tope. Solo guarda la hora
-- (nunca qué ciudad), y lo de hace más de 2 días se borra en el siguiente cambio.
create table if not exists public.mapa_cambios (
    id      bigint generated always as identity primary key,
    user_id uuid not null references auth.users (id) on delete cascade,
    fecha   timestamptz not null default now()
);
create index if not exists mapa_cambios_usuario on public.mapa_cambios (user_id, fecha desc);

create table if not exists public.mapa_cache (
    clave     text primary key,
    datos     jsonb not null,
    calculado timestamptz not null default now()
);

-- nadie las toca directamente: solo las funciones de abajo
alter table public.mapa_ciudades enable row level security;
alter table public.mapa_miembros enable row level security;
alter table public.mapa_cache    enable row level security;
alter table public.mapa_cambios  enable row level security;
revoke all on public.mapa_ciudades, public.mapa_miembros, public.mapa_cache, public.mapa_cambios from anon, authenticated;

-- ================================================================ 2. reglas
-- Personas distintas que hacen falta para enseñar un lugar.
create or replace function public.mapa_k()
returns int language sql immutable as $$ select 5 $$;

-- Personas distintas que hacen falta para que una canción o un artista entre al top.
create or replace function public.mapa_k_cancion()
returns int language sql immutable as $$ select 3 $$;

-- Oyentes redondeados hacia abajo (0 = no se enseña).
create or replace function public.mapa_redondear(p_n int)
returns int language sql immutable as $$
    select case when coalesce(p_n, 0) < public.mapa_k() then 0
                when p_n < 100 then (p_n / 5) * 5
                else (p_n / 10) * 10 end;
$$;

-- ================================================================ 3. el cálculo
-- Top de canciones y artistas de una ciudad (p_ciudad) o de un país (p_pais, si p_ciudad es null).
-- Devuelve {oyentes (real, solo para uso interno), canciones, artistas}; con menos de k personas,
-- {oyentes: 0, canciones: [], artistas: []}.
create or replace function public.mapa_calcular(p_ciudad bigint, p_pais text, p_limite int default 20)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    k  constant int := public.mapa_k();
    kc constant int := public.mapa_k_cancion();
    r  jsonb;
begin
    with miembros as (
        select m.user_id, m.desde
          from public.mapa_miembros m
          join public.mapa_ciudades c on c.id = m.ciudad_id
         where (p_ciudad is not null and m.ciudad_id = p_ciudad)
            or (p_ciudad is null and c.pais = p_pais)
    ), esc as (
        select e.user_id, substr(e.clave, 4) v, e.datos
          from public.escuchas e
          join miembros m on m.user_id = e.user_id
         where e.clave ~ '^yt:[A-Za-z0-9_-]{11}$'
           and e.fecha > now() - interval '7 days'
           and e.fecha >= m.desde
           and e.fecha <= now() + interval '5 minutes'
    ), activos as (
        select a.user_id, public.es_mayor(a.user_id) mayor
          from (select distinct user_id from esc) a
    ), cuenta as (
        select count(*)::int n, (count(*) filter (where mayor))::int nm from activos
    ), usar as (
        -- con 10 o más, todos; si no, solo los mayores (y solo si son al menos k)
        select a.user_id from activos a, cuenta c
         where c.n >= 2 * k or (c.nm >= k and a.mayor)
    ), por_persona as (
        select e.user_id, e.v, count(*)::int veces,
               (array_agg(e.datos order by e.datos ? 'titulo' desc))[1] d
          from esc e join usar u on u.user_id = e.user_id
         group by e.user_id, e.v
    ), canciones as (
        select p.v, count(*)::int gente, sum(least(p.veces, 5))::int peso,
               public.juego_cancion(p.v, (array_agg(p.d order by p.d ? 'titulo' desc))[1]) cancion
          from por_persona p
         group by p.v
        having count(*) >= kc
    ), canciones_ok as (
        select * from canciones c where nullif(btrim(c.cancion ->> 'titulo'), '') is not null
                                    and c.cancion ->> 'titulo' <> 'Sin título'
    ), por_artista as (
        select public.juego_plano(btrim(public.juego_cancion(p.v, p.d) ->> 'artista')) clave,
               btrim(public.juego_cancion(p.v, p.d) ->> 'artista') nombre, p.user_id, p.v, p.veces, p.d
          from por_persona p
    ), artistas as (
        select a.clave, (array_agg(a.nombre order by a.nombre))[1] nombre,
               count(distinct a.user_id)::int gente, sum(least(a.veces, 5))::int peso
          from por_artista a
         where a.clave <> ''
         group by a.clave
        having count(distinct a.user_id) >= kc
    )
    select jsonb_build_object(
        'oyentes', case when (select count(*) from usar) >= k then (select count(*) from usar) else 0 end,
        'canciones', coalesce((select jsonb_agg(x.cancion order by x.gente desc, x.peso desc, x.v)
                                 from (select * from canciones_ok order by gente desc, peso desc, v limit p_limite) x), '[]'::jsonb),
        'artistas', coalesce((select jsonb_agg(jsonb_build_object(
                                        'nombre', x.nombre,
                                        -- su canción más escuchada AQUÍ (entre las que ya pasaron el umbral)
                                        'cancion', (select c.cancion from canciones_ok c
                                                     where public.juego_plano(btrim(c.cancion ->> 'artista')) = x.clave
                                                     order by c.gente desc, c.peso desc, c.v limit 1))
                                      order by x.gente desc, x.peso desc, x.clave)
                                from (select * from artistas order by gente desc, peso desc, clave limit p_limite) x), '[]'::jsonb))
      into r;
    if (r ->> 'oyentes')::int < k then
        return jsonb_build_object('oyentes', 0, 'canciones', '[]'::jsonb, 'artistas', '[]'::jsonb);
    end if;
    return r;
end $$;

-- Lo calculado de un lugar, guardado 10 minutos. p_clave = 'c:<id>' o 'p:<país>'.
create or replace function public.mapa_cache_de(p_ciudad bigint, p_pais text)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    v_clave text := case when p_ciudad is not null then 'c:' || p_ciudad else 'p:' || p_pais end;
    g public.mapa_cache;
    d jsonb;
begin
    select * into g from public.mapa_cache where mapa_cache.clave = v_clave;
    if found and g.calculado > now() - interval '10 minutes' then return g.datos; end if;
    d := public.mapa_calcular(p_ciudad, p_pais, 20);
    insert into public.mapa_cache (clave, datos, calculado) values (v_clave, d, now())
        on conflict on constraint mapa_cache_pkey do update set datos = excluded.datos, calculado = excluded.calculado;
    return d;
end $$;

-- Vacía lo calculado de una ciudad y de su país (al entrar o salir alguien).
create or replace function public.mapa_olvidar(p_ciudad bigint)
returns void language sql volatile security definer set search_path = public as $$
    delete from public.mapa_cache
     where clave = 'c:' || p_ciudad
        or clave = 'p:' || coalesce((select pais from public.mapa_ciudades where id = p_ciudad), '');
$$;

-- Borra una ciudad que se quedó sin nadie.
create or replace function public.mapa_limpiar(p_ciudad bigint)
returns void language sql volatile security definer set search_path = public as $$
    delete from public.mapa_ciudades c
     where c.id = p_ciudad and not exists (select 1 from public.mapa_miembros m where m.ciudad_id = c.id);
$$;

-- Mi estado (lo que ve la app en Ajustes del mapa).
create or replace function public.mapa_estado(p_yo uuid)
returns jsonb language sql stable security definer set search_path = public as $$
    select coalesce(
        (select jsonb_build_object(
                    'activo', true,
                    'desde', m.desde,
                    'ciudad', jsonb_build_object('id', c.id, 'nombre', c.nombre, 'pais', c.pais,
                                                 'pais_nombre', c.pais_nombre, 'lat', c.lat, 'lon', c.lon))
           from public.mapa_miembros m join public.mapa_ciudades c on c.id = m.ciudad_id
          where m.user_id = p_yo),
        jsonb_build_object('activo', false, 'ciudad', null, 'desde', null));
$$;

-- ================================================================ 4. lo que llama la app
create or replace function public.mapa_mi_ciudad(p_ciudad jsonb default null, p_quitar boolean default false)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    antes bigint;
    nueva bigint;
    v_nombre text;
    v_pais text;
    v_pais_nombre text;
    v_lat numeric;
    v_lon numeric;
    v_plano text;
begin
    if yo is null then raise exception 'Inicia sesión para usar el mapa musical.'; end if;
    select ciudad_id into antes from public.mapa_miembros where user_id = yo;

    if coalesce(p_quitar, false) then
        if antes is not null then
            perform public.mapa_olvidar(antes);
            delete from public.mapa_miembros where user_id = yo;
            perform public.mapa_limpiar(antes);
        end if;
        return public.mapa_estado(yo);
    end if;

    if p_ciudad is null or jsonb_typeof(p_ciudad) <> 'object' then return public.mapa_estado(yo); end if;

    v_nombre := regexp_replace(btrim(coalesce(p_ciudad ->> 'nombre', '')), '[[:space:]]+', ' ', 'g');
    v_pais := upper(btrim(coalesce(p_ciudad ->> 'pais', '')));
    v_pais_nombre := left(regexp_replace(btrim(coalesce(p_ciudad ->> 'pais_nombre', '')), '[[:space:]]+', ' ', 'g'), 60);
    if v_nombre !~ '^[[:alpha:]][[:alpha:][:space:].''’()-]{0,79}$' then
        raise exception 'Ese nombre de ciudad no es válido.';
    end if;
    if v_pais !~ '^[A-Z]{2}$' then raise exception 'Falta el país de tu ciudad.'; end if;
    if v_pais_nombre <> '' and v_pais_nombre !~ '^[[:alpha:]][[:alpha:][:space:].''’()-]*$' then v_pais_nombre := ''; end if;
    if coalesce(p_ciudad ->> 'lat', '') !~ '^-?[0-9]{1,3}(\.[0-9]+)?$'
       or coalesce(p_ciudad ->> 'lon', '') !~ '^-?[0-9]{1,3}(\.[0-9]+)?$' then
        raise exception 'Faltan las coordenadas de tu ciudad.';
    end if;
    -- las de la CIUDAD, redondeadas a 0,1° (unos 11 km)
    v_lat := round((p_ciudad ->> 'lat')::numeric, 1);
    v_lon := round((p_ciudad ->> 'lon')::numeric, 1);
    if v_lat not between -90 and 90 or v_lon not between -180 and 180 then
        raise exception 'Faltan las coordenadas de tu ciudad.';
    end if;
    v_plano := public.juego_plano(v_nombre);

    -- la misma ciudad si ya existe (mismo país y nombre, a menos de medio grado); la más cercana
    select c.id into nueva from public.mapa_ciudades c
     where c.pais = v_pais and c.plano = v_plano and abs(c.lat - v_lat) <= 0.5 and abs(c.lon - v_lon) <= 0.5
     order by abs(c.lat - v_lat) + abs(c.lon - v_lon), c.id limit 1;
    -- volver a guardar la misma ciudad no es un cambio
    if nueva is not null and antes = nueva then return public.mapa_estado(yo); end if;

    -- tope de cambios (también cuenta volver a sumarse después de quitarla: así no se esquiva)
    if exists (select 1 from public.mapa_cambios where user_id = yo and fecha > now() - interval '10 minutes') then
        raise exception 'Acabas de cambiar tu ciudad. Espera unos minutos para cambiarla otra vez.';
    end if;
    if (select count(*) from public.mapa_cambios where user_id = yo and fecha > now() - interval '24 hours') >= 3 then
        raise exception 'Ya cambiaste tu ciudad varias veces hoy. Prueba mañana.';
    end if;
    delete from public.mapa_cambios where user_id = yo and fecha < now() - interval '2 days';
    insert into public.mapa_cambios (user_id) values (yo);

    if nueva is null then
        insert into public.mapa_ciudades (pais, pais_nombre, nombre, plano, lat, lon)
        values (v_pais, v_pais_nombre, v_nombre, v_plano, v_lat, v_lon) returning id into nueva;
    end if;

    if antes is distinct from nueva then
        if antes is not null then perform public.mapa_olvidar(antes); end if;
        insert into public.mapa_miembros (user_id, ciudad_id, desde) values (yo, nueva, now())
            on conflict (user_id) do update set ciudad_id = excluded.ciudad_id, desde = excluded.desde;
        perform public.mapa_olvidar(nueva);
        if antes is not null then perform public.mapa_limpiar(antes); end if;
    end if;
    return public.mapa_estado(yo);
end $$;

create or replace function public.mapa_ciudades(p_pais text default null)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    mia public.mapa_ciudades;
    v_pais text;
    v_pais_nombre text;
    total jsonb;
    lista jsonb := '[]'::jsonb;
    paises jsonb := '[]'::jsonb;
    c record;
    d jsonb;
    p record;
begin
    if yo is null then raise exception 'Inicia sesión para usar el mapa musical.'; end if;
    select c2.* into mia from public.mapa_miembros m join public.mapa_ciudades c2 on c2.id = m.ciudad_id where m.user_id = yo;
    v_pais := coalesce(nullif(upper(btrim(coalesce(p_pais, ''))), ''), mia.pais);

    -- los países que se pueden enseñar (con k oyentes o más)
    for p in select x.pais, (array_agg(x.pais_nombre order by x.pais_nombre desc))[1] nombre
               from public.mapa_ciudades x group by x.pais loop
        d := public.mapa_cache_de(null, p.pais);
        if (d ->> 'oyentes')::int >= public.mapa_k() then
            paises := paises || jsonb_build_object('pais', p.pais, 'nombre', coalesce(nullif(p.nombre, ''), p.pais),
                                                   'oyentes', public.mapa_redondear((d ->> 'oyentes')::int));
        end if;
    end loop;
    select coalesce(jsonb_agg(e order by (e ->> 'oyentes')::int desc, e ->> 'nombre'), '[]'::jsonb) into paises
      from jsonb_array_elements(paises) e;

    if v_pais is null or v_pais !~ '^[A-Z]{2}$' then
        return jsonb_build_object('pais', null, 'pais_nombre', '', 'oyentes', 0, 'canciones', '[]'::jsonb,
                                  'artistas', '[]'::jsonb, 'ciudades', '[]'::jsonb, 'paises', paises, 'mi_ciudad', null);
    end if;

    select (array_agg(x.pais_nombre order by x.pais_nombre desc))[1] into v_pais_nombre
      from public.mapa_ciudades x where x.pais = v_pais;
    total := public.mapa_cache_de(null, v_pais);

    for c in select * from public.mapa_ciudades x where x.pais = v_pais order by x.id loop
        d := public.mapa_cache_de(c.id, null);
        if (d ->> 'oyentes')::int >= public.mapa_k() then
            lista := lista || jsonb_build_object(
                'id', c.id, 'nombre', c.nombre, 'lat', c.lat, 'lon', c.lon,
                'oyentes', public.mapa_redondear((d ->> 'oyentes')::int),
                'cancion', d -> 'canciones' -> 0, 'artista', d -> 'artistas' -> 0,
                'mia', coalesce(c.id = mia.id, false));
        end if;
    end loop;
    select coalesce(jsonb_agg(e order by (e ->> 'oyentes')::int desc, e ->> 'nombre'), '[]'::jsonb) into lista
      from (select e from jsonb_array_elements(lista) e order by (e ->> 'oyentes')::int desc, e ->> 'nombre' limit 300) s(e);

    return jsonb_build_object(
        'pais', v_pais,
        'pais_nombre', coalesce(nullif(v_pais_nombre, ''), v_pais),
        'oyentes', public.mapa_redondear((total ->> 'oyentes')::int),
        'canciones', total -> 'canciones',
        'artistas', total -> 'artistas',
        'ciudades', lista,
        'paises', paises,
        'mi_ciudad', case when mia.id is null then null else jsonb_build_object(
            'id', mia.id, 'nombre', mia.nombre, 'pais', mia.pais,
            'visible', (public.mapa_cache_de(mia.id, null) ->> 'oyentes')::int >= public.mapa_k()) end);
end $$;

create or replace function public.mapa_ciudad(p_ciudad_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    c public.mapa_ciudades;
    es_mia boolean;
    d jsonb;
begin
    if yo is null then raise exception 'Inicia sesión para usar el mapa musical.'; end if;
    select * into c from public.mapa_ciudades where id = p_ciudad_id;
    if not found then return jsonb_build_object('id', p_ciudad_id, 'visible', false); end if;
    es_mia := exists (select 1 from public.mapa_miembros where user_id = yo and ciudad_id = c.id);
    d := public.mapa_cache_de(c.id, null);
    if (d ->> 'oyentes')::int < public.mapa_k() then
        -- no se enseña: ni siquiera su nombre (salvo a quien vive allí)
        return case when es_mia then jsonb_build_object('id', c.id, 'visible', false, 'mia', true, 'nombre', c.nombre,
                                                        'pais', c.pais, 'pais_nombre', c.pais_nombre)
                    else jsonb_build_object('id', c.id, 'visible', false) end;
    end if;
    return jsonb_build_object(
        'id', c.id, 'nombre', c.nombre, 'pais', c.pais, 'pais_nombre', c.pais_nombre, 'lat', c.lat, 'lon', c.lon,
        'mia', es_mia, 'visible', true,
        'oyentes', public.mapa_redondear((d ->> 'oyentes')::int),
        'canciones', d -> 'canciones', 'artistas', d -> 'artistas');
end $$;

-- ================================================================ 5. permisos
do $$
declare f text;
begin
    foreach f in array array['mapa_mi_ciudad(jsonb, boolean)', 'mapa_ciudades(text)', 'mapa_ciudad(bigint)'] loop
        execute format('revoke all on function public.%s from public, anon', f);
        execute format('grant execute on function public.%s to authenticated', f);
    end loop;
    foreach f in array array['mapa_k()', 'mapa_k_cancion()', 'mapa_redondear(int)', 'mapa_calcular(bigint, text, int)',
                             'mapa_cache_de(bigint, text)', 'mapa_olvidar(bigint)', 'mapa_limpiar(bigint)',
                             'mapa_estado(uuid)'] loop
        execute format('revoke all on function public.%s from public, anon, authenticated', f);
    end loop;
end $$;
