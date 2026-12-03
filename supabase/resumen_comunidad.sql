-- ---------------------------------------------------------------- «El año de Caudal» (resumen de la comunidad)
-- Lo que más sonó entre todos y «estás en el top X % de quienes escuchan a Y».
-- Cada app calcula su año con las escuchas del equipo y, SOLO si la persona acepta, manda aquí un
-- resumen anónimo: sus minutos del año, sus 50 artistas con minutos y sus 25 canciones con escuchas.
-- Nadie puede leer la tabla: solo las funciones de abajo, que devuelven cifras juntadas.
--
--   resumen_comunidad_minimo()                 cuántas personas hacen falta para mostrar algo (20)
--   resumen_comunidad_aportar(anio, minutos, artistas, canciones)
--                                              guarda (reemplaza) mi resumen del año; valida, recorta y
--                                              como mucho una vez cada 10 minutos
--   resumen_comunidad_top(anio)                lo más escuchado entre todos (solo artistas y canciones
--                                              que escucharon al menos 20 personas)
--   resumen_comunidad_mis_puestos(anio)        mis «top X %» (hasta 3), solo con artistas de 20+ oyentes
--   resumen_comunidad_percentil(anio, artista) mi «top X %» con un artista (o null)
--   resumen_comunidad_borrar(anio)             borra lo que mandé (un año, o todo si es null)
--
-- Privacidad: nunca se devuelve un id, un nombre de usuario ni una cifra de una sola persona; un artista o
-- una canción solo aparece (y solo hay percentil) si lo escucharon al menos 20 personas; el «top X %» se
-- da en escalones (1, 2, 5, 10, 20, 25, 50) y por encima del 50 % no se dice nada. Las canciones de
-- archivos propios («local:…») no se aceptan: su clave puede llevar rutas de la computadora.
--
-- Solo necesita auth.users (Supabase). Se puede ejecutar de nuevo sin romper nada.

create table if not exists public.resumen_comunidad (
    user_id     uuid not null references auth.users (id) on delete cascade,
    anio        smallint not null,
    minutos     int not null default 0,
    -- [{"k": "bad bunny", "nombre": "Bad Bunny", "minutos": 820}, ...]
    artistas    jsonb not null default '[]'::jsonb,
    -- [{"k": "yt:abc123", "titulo": "...", "artista": "...", "escuchas": 41}, ...]
    canciones   jsonb not null default '[]'::jsonb,
    actualizado timestamptz not null default now(),
    primary key (user_id, anio)
);

create index if not exists resumen_comunidad_anio on public.resumen_comunidad (anio);

-- sin políticas: nadie lee ni escribe la tabla directamente (solo las funciones de abajo)
alter table public.resumen_comunidad enable row level security;
revoke all on public.resumen_comunidad from anon, authenticated;

create or replace function public.resumen_comunidad_minimo()
returns int language sql immutable as $$
    select 20
$$;

-- la clave de un artista: sin espacios de más y en minúsculas («  Bad   Bunny » = «bad bunny»)
create or replace function public.resumen_comunidad_clave(p_nombre text)
returns text language sql immutable as $$
    select lower(trim(regexp_replace(coalesce(p_nombre, ''), '\s+', ' ', 'g')))
$$;

-- el escalón del «top X %» (null si pasa del 50 %)
create or replace function public.resumen_comunidad_escalon(p_pct numeric)
returns int language sql immutable as $$
    select min(x) from unnest(array[1, 2, 5, 10, 20, 25, 50]) x where x >= p_pct
$$;

create or replace function public.resumen_comunidad_aportar(p_anio int, p_minutos int,
                                                            p_artistas jsonb, p_canciones jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    hoy int := extract(year from now())::int;
    mins int;
    ultima timestamptz;
    arts jsonb;
    cans jsonb;
begin
    if yo is null then
        raise exception 'Inicia sesión para sumar tu año.';
    end if;
    if p_anio is null or p_anio not in (hoy, hoy - 1) then
        raise exception 'Año no válido.';
    end if;
    p_artistas := coalesce(p_artistas, '[]'::jsonb);
    p_canciones := coalesce(p_canciones, '[]'::jsonb);
    if jsonb_typeof(p_artistas) <> 'array' or jsonb_typeof(p_canciones) <> 'array' then
        raise exception 'Datos no válidos.';
    end if;
    if jsonb_array_length(p_artistas) > 50 or jsonb_array_length(p_canciones) > 25
       or length(p_artistas::text) > 12000 or length(p_canciones::text) > 16000 then
        raise exception 'Datos demasiado grandes.';
    end if;

    -- como mucho una vez cada 10 minutos (por año): si no, no se toca nada
    select actualizado into ultima from public.resumen_comunidad where user_id = yo and anio = p_anio;
    if ultima is not null and ultima > now() - interval '10 minutes' then
        return jsonb_build_object('ok', true, 'limitado', true);
    end if;

    mins := least(greatest(coalesce(p_minutos, 0), 0), 527040);    -- un año entero, como mucho

    -- artistas: los que no cumplen se saltan; el mismo artista escrito de dos formas se junta
    select coalesce(jsonb_agg(jsonb_build_object('k', k, 'nombre', nombre, 'minutos', minutos)
                              order by minutos desc, k), '[]'::jsonb)
      into arts
      from (select distinct on (k) k, nombre, minutos
              from (select public.resumen_comunidad_clave(e ->> 'nombre') k,
                           trim(regexp_replace(e ->> 'nombre', '\s+', ' ', 'g')) nombre,
                           least(floor(case when jsonb_typeof(e -> 'minutos') = 'number'
                                            then (e ->> 'minutos')::numeric end), mins)::int minutos
                      from jsonb_array_elements(p_artistas) e
                     where jsonb_typeof(e) = 'object'
                       and jsonb_typeof(e -> 'nombre') = 'string'
                       and jsonb_typeof(e -> 'minutos') = 'number') x
             where char_length(nombre) between 1 and 120 and minutos >= 1
             order by k, minutos desc, nombre) y;

    -- canciones: solo claves de catálogo (nunca «local:…», que puede llevar rutas)
    select coalesce(jsonb_agg(jsonb_build_object('k', k, 'titulo', titulo, 'artista', artista,
                                                 'escuchas', escuchas) order by escuchas desc, k), '[]'::jsonb)
      into cans
      from (select distinct on (k) k, titulo, artista, escuchas
              from (select e ->> 'clave' k,
                           trim(e ->> 'titulo') titulo,
                           trim(case when jsonb_typeof(e -> 'artista') = 'string' then e ->> 'artista' else '' end) artista,
                           least(floor(case when jsonb_typeof(e -> 'escuchas') = 'number'
                                            then (e ->> 'escuchas')::numeric end), 100000)::int escuchas
                      from jsonb_array_elements(p_canciones) e
                     where jsonb_typeof(e) = 'object'
                       and jsonb_typeof(e -> 'clave') = 'string'
                       and jsonb_typeof(e -> 'titulo') = 'string'
                       and jsonb_typeof(e -> 'escuchas') = 'number') x
             where k ~ '^(yt|sc|ytm|dz|sp|subida|[a-z]{2,10}):[A-Za-z0-9_.\-]{2,100}$'
               and k !~ '^local'
               and char_length(titulo) between 1 and 200
               and char_length(artista) <= 200
               and escuchas >= 1
             order by k, escuchas desc, titulo) y;

    insert into public.resumen_comunidad as r (user_id, anio, minutos, artistas, canciones, actualizado)
    values (yo, p_anio, mins, arts, cans, now())
    on conflict (user_id, anio) do update
       set minutos = excluded.minutos, artistas = excluded.artistas, canciones = excluded.canciones,
           actualizado = now();

    return jsonb_build_object('ok', true, 'limitado', false,
                              'artistas', jsonb_array_length(arts), 'canciones', jsonb_array_length(cans));
end $$;

create or replace function public.resumen_comunidad_top(p_anio int)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    minimo int := public.resumen_comunidad_minimo();
    total int;
    arts jsonb;
    cans jsonb;
begin
    if auth.uid() is null then
        raise exception 'Inicia sesión para ver el año de Caudal.';
    end if;
    select count(*) into total from public.resumen_comunidad where anio = p_anio;
    if total < minimo then
        return jsonb_build_object('anio', p_anio, 'suficiente', false, 'oyentes', null,
                                  'artistas', '[]'::jsonb, 'canciones', '[]'::jsonb);
    end if;

    select coalesce(jsonb_agg(jsonb_build_object('nombre', nombre, 'oyentes', oyentes, 'minutos', minutos)
                              order by oyentes desc, minutos desc, nombre), '[]'::jsonb)
      into arts
      from (select a ->> 'k' k,
                   mode() within group (order by a ->> 'nombre') nombre,
                   count(distinct r.user_id) oyentes,
                   sum((a ->> 'minutos')::bigint) minutos
              from public.resumen_comunidad r, jsonb_array_elements(r.artistas) a
             where r.anio = p_anio
             group by a ->> 'k'
            having count(distinct r.user_id) >= minimo
             order by oyentes desc, minutos desc, nombre
             limit 10) q;

    select coalesce(jsonb_agg(jsonb_build_object('titulo', titulo, 'artista', artista, 'oyentes', oyentes,
                                                 'escuchas', escuchas)
                              order by oyentes desc, escuchas desc, titulo), '[]'::jsonb)
      into cans
      from (select c ->> 'k' k,
                   mode() within group (order by c ->> 'titulo') titulo,
                   mode() within group (order by c ->> 'artista') artista,
                   count(distinct r.user_id) oyentes,
                   sum((c ->> 'escuchas')::bigint) escuchas
              from public.resumen_comunidad r, jsonb_array_elements(r.canciones) c
             where r.anio = p_anio
             group by c ->> 'k'
            having count(distinct r.user_id) >= minimo
             order by oyentes desc, escuchas desc, titulo
             limit 10) q;

    return jsonb_build_object('anio', p_anio, 'suficiente', true, 'oyentes', total,
                              'artistas', arts, 'canciones', cans);
end $$;

-- mis puestos: por cada artista mío con 20+ oyentes, mi lugar entre ellos en escalones de «top X %»
create or replace function public.resumen_comunidad_mis_puestos(p_anio int)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    minimo int := public.resumen_comunidad_minimo();
    salida jsonb;
begin
    if yo is null then
        raise exception 'Inicia sesión para ver el año de Caudal.';
    end if;
    with mios as (
        select a ->> 'k' k, (a ->> 'minutos')::bigint m
          from public.resumen_comunidad r, jsonb_array_elements(r.artistas) a
         where r.user_id = yo and r.anio = p_anio),
    todos as (
        select a ->> 'k' k, a ->> 'nombre' nombre, (a ->> 'minutos')::bigint m
          from public.resumen_comunidad r, jsonb_array_elements(r.artistas) a
         where r.anio = p_anio and (a ->> 'k') in (select k from mios)),
    ag as (
        select t.k, mode() within group (order by t.nombre) nombre, count(*) oyentes,
               count(*) filter (where t.m > mios.m) mayores
          from todos t join mios on mios.k = t.k
         group by t.k, mios.m
        having count(*) >= minimo),
    puestos as (
        select nombre, oyentes, public.resumen_comunidad_escalon(ceil(100.0 * (1 + mayores) / oyentes)) top
          from ag)
    select coalesce(jsonb_agg(jsonb_build_object('artista', nombre, 'oyentes', oyentes, 'top', top)
                              order by top, oyentes desc, nombre), '[]'::jsonb)
      into salida
      from (select * from puestos where top is not null order by top, oyentes desc, nombre limit 3) q;
    return salida;
end $$;

create or replace function public.resumen_comunidad_percentil(p_anio int, p_artista text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    minimo int := public.resumen_comunidad_minimo();
    clave text := public.resumen_comunidad_clave(p_artista);
    mio bigint;
    n bigint;
    mayores bigint;
    nombre text;
    top int;
begin
    if yo is null then
        raise exception 'Inicia sesión para ver el año de Caudal.';
    end if;
    select (a ->> 'minutos')::bigint into mio
      from public.resumen_comunidad r, jsonb_array_elements(r.artistas) a
     where r.user_id = yo and r.anio = p_anio and a ->> 'k' = clave;
    if mio is null then
        return null;
    end if;
    select count(*), count(*) filter (where (a ->> 'minutos')::bigint > mio),
           mode() within group (order by a ->> 'nombre')
      into n, mayores, nombre
      from public.resumen_comunidad r, jsonb_array_elements(r.artistas) a
     where r.anio = p_anio and a ->> 'k' = clave;
    if n < minimo then
        return null;
    end if;
    top := public.resumen_comunidad_escalon(ceil(100.0 * (1 + mayores) / n));
    if top is null then
        return null;
    end if;
    return jsonb_build_object('artista', nombre, 'oyentes', n, 'top', top);
end $$;

create or replace function public.resumen_comunidad_borrar(p_anio int default null)
returns boolean language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
begin
    if yo is null then
        raise exception 'Inicia sesión para borrar tu aporte.';
    end if;
    delete from public.resumen_comunidad where user_id = yo and (p_anio is null or anio = p_anio);
    return true;
end $$;

revoke execute on function public.resumen_comunidad_minimo() from public, anon;
revoke execute on function public.resumen_comunidad_clave(text) from public, anon;
revoke execute on function public.resumen_comunidad_escalon(numeric) from public, anon;
revoke execute on function public.resumen_comunidad_aportar(int, int, jsonb, jsonb) from public, anon;
revoke execute on function public.resumen_comunidad_top(int) from public, anon;
revoke execute on function public.resumen_comunidad_mis_puestos(int) from public, anon;
revoke execute on function public.resumen_comunidad_percentil(int, text) from public, anon;
revoke execute on function public.resumen_comunidad_borrar(int) from public, anon;
grant execute on function public.resumen_comunidad_minimo() to authenticated;
grant execute on function public.resumen_comunidad_clave(text) to authenticated;
grant execute on function public.resumen_comunidad_escalon(numeric) to authenticated;
grant execute on function public.resumen_comunidad_aportar(int, int, jsonb, jsonb) to authenticated;
grant execute on function public.resumen_comunidad_top(int) to authenticated;
grant execute on function public.resumen_comunidad_mis_puestos(int) to authenticated;
grant execute on function public.resumen_comunidad_percentil(int, text) to authenticated;
grant execute on function public.resumen_comunidad_borrar(int) to authenticated;
