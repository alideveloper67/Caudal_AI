-- ================================================================ Caudal: estadísticas en vivo del perfil
-- «Su música esta semana»: lo que alguien está escuchando estos días, contado en frases para sus amigos
-- («Ana lleva 3 días escuchando a Bad Bunny»), y la fila «Tus amigos esta semana» de Comunidad.
--
-- Qué se calcula (de public.escuchas, las escuchas que la app ya sincroniza):
--   · artista y canción de la semana (los 7 días que terminan hoy, día de Lima)
--   · «lleva N días seguidos escuchando a X»: la racha más larga por artista que sigue viva (termina hoy
--     o ayer)
--   · minutos de esta semana frente a los de la semana anterior, y los minutos de cada uno de los 7 días
--   · la hora del día favorita (de los últimos 14 días)
--   · los géneros que más suenan esta semana (con las mismas reglas de juego_genero_de)
--   · la racha de días seguidos con música
--   · «sonando ahora» (escuchando_ahora de chat_musical.sql), solo para sus amigos y si lo permite
--
-- Solo cuentan canciones de YouTube (clave yt:<11>) y de la Comunidad que sigan publicadas
-- (clave sub:<uuid>). NUNCA archivos propios: su nombre podría decir algo privado (como mapa_musical.sql).
-- (Hoy la app y el escritorio solo suben a public.escuchas las de YouTube; las de la Comunidad ya se
-- aceptan aquí, con los datos publicados, para cuando también se sincronicen.)
-- Los minutos son aproximados: cada escucha vale lo que dura la canción, pero nunca más que el tiempo
-- hasta la siguiente escucha (si se saltó, cuenta poco) ni más de 15 minutos.
--
-- Privacidad: el ajuste «Mostrar mis estadísticas de la semana» (perfiles.ver_estadisticas):
--   nadie · amigos (por defecto) · seguidores (amigos y seguidores) · todos
--   · El dueño siempre ve las suyas.
--   · Además hace falta poder ver su perfil (perfil_social_visible): nunca con un bloqueo en cualquier
--     sentido, y un perfil privado solo lo ven sus amigos aunque elija «Todos».
--   · Un menor de edad nunca se enseña a quien no es su amigo, elija lo que elija.
--   · «Sonando ahora» además sigue la regla de chat_musical.sql: solo amigos y con «Mostrar lo que
--     escucho» encendido.
--   · Si no se puede ver, la respuesta es la misma que si la persona no existiera (null): no se delata
--     qué eligió.
--
-- Lo calculado de cada persona se guarda 5 minutos (estadisticas_cache, igual para quien lo mire: la
-- privacidad se revisa ANTES de leerlo), como mapa_cache.
--
-- RPC para la app y el escritorio (con sesión):
--   perfil_estadisticas(p_usuario text) → jsonb o null (ver «formato» al final del archivo)
--   estadisticas_amigos(p_limite int default 5) → [{usuario, nombre, foto_url, tipo, artista, dias,
--       cancion, minutos}] frases destacadas de mis amigos esta semana
--   mi_ajuste_estadisticas() → {nivel, menor}
--   ajustar_estadisticas(p_nivel text) → {nivel, menor}
--
-- Se pega en el SQL Editor de Supabase DESPUÉS de esquema.sql, social.sql, perfil_social.sql,
-- seguidores.sql, juegos_musicales.sql y chat_musical.sql. Solo AÑADE (una columna, una tabla y
-- funciones nuevas; no cambia ninguna que ya exista) y se puede repetir sin romper nada.
-- Pruebas: supabase/pruebas/estadisticas_perfil.prueba.mjs.

-- ================================================================ 1. ajuste y caché
alter table public.perfiles add column if not exists ver_estadisticas text not null default 'amigos';
alter table public.perfiles drop constraint if exists perfiles_ver_estadisticas_check;
alter table public.perfiles add constraint perfiles_ver_estadisticas_check
    check (ver_estadisticas in ('nadie', 'amigos', 'seguidores', 'todos'));

create table if not exists public.estadisticas_cache (
    user_id   uuid primary key references auth.users (id) on delete cascade,
    datos     jsonb not null,
    calculado timestamptz not null default now()
);
create index if not exists estadisticas_cache_calculado on public.estadisticas_cache (calculado);

-- nadie la toca directamente: solo las funciones de abajo
alter table public.estadisticas_cache enable row level security;
revoke all on public.estadisticas_cache from anon, authenticated;

-- ================================================================ 2. ayudas
-- Segundos de una canción: número de segundos o «m:ss» / «h:mm:ss». 0 si no se sabe.
create or replace function public.estadisticas_segundos(p text)
returns int language sql immutable as $$
    select case
        when coalesce(p, '') ~ '^[0-9]{1,5}(\.[0-9]+)?$' then least(86400, p::numeric)::int
        when coalesce(p, '') ~ '^[0-9]{1,3}:[0-5][0-9]$'
            then split_part(p, ':', 1)::int * 60 + split_part(p, ':', 2)::int
        when coalesce(p, '') ~ '^[0-9]{1,2}:[0-5][0-9]:[0-5][0-9]$'
            then split_part(p, ':', 1)::int * 3600 + split_part(p, ':', 2)::int * 60 + split_part(p, ':', 3)::int
        else 0 end;
$$;

-- Una canción contada para otros, o null si no cuenta (archivos propios, subidas retiradas, claves raras).
-- YouTube: juego_cancion (sin rutas ni datos de más). Comunidad: lo publicado en canciones_subidas
-- (nunca lo que la app mandó), con la ruta del audio y la carátula para poder reproducirla.
create or replace function public.estadisticas_cancion(p_clave text, d jsonb)
returns jsonb language sql stable security definer set search_path = public as $$
    select case
        when p_clave ~ '^yt:[A-Za-z0-9_-]{11}$' then
            public.juego_cancion(substr(p_clave, 4), coalesce(d, '{}'::jsonb))
              || jsonb_build_object('clave', p_clave,
                                    'duracion', public.estadisticas_segundos(coalesce(d, '{}'::jsonb) ->> 'duracion'))
        when p_clave ~ '^sub:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
            (select jsonb_build_object(
                        'clave', p_clave, 'video_id', '', 'subida_id', s.id,
                        'titulo', left(btrim(s.titulo), 200),
                        'artista', left(coalesce(nullif(btrim(s.artista), ''), '@' || p.usuario), 200),
                        'album', s.album, 'duracion', s.duracion, 'ruta', s.ruta, 'portada', s.portada,
                        'usuario', p.usuario)
               from public.canciones_subidas s join public.perfiles p on p.id = s.user_id
              where s.id = substr(p_clave, 5)::uuid and s.estado = 'publicada')
    end;
$$;

-- Días seguidos (del arreglo) que terminan hoy o ayer. 0 si la racha ya se cortó.
create or replace function public.estadisticas_racha(p_dias date[], p_hoy date)
returns int language plpgsql immutable as $$
declare
    d date;
    n int := 0;
begin
    if p_hoy = any(coalesce(p_dias, '{}')) then d := p_hoy;
    elsif (p_hoy - 1) = any(coalesce(p_dias, '{}')) then d := p_hoy - 1;
    else return 0;
    end if;
    while d = any(p_dias) and n < 400 loop
        n := n + 1;
        d := d - 1;
    end loop;
    return n;
end $$;

-- ¿Quien llama puede ver las estadísticas de esta persona? (ver «Privacidad» arriba)
create or replace function public.estadisticas_visible(p_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
    select auth.uid() is not null and p_id is not null and (
        p_id = auth.uid()
        or coalesce((
            select public.perfil_social_visible(p.id)
               and not public.bloqueo_entre(auth.uid(), p.id)
               and case
                     when public.son_amigos(auth.uid(), p.id) then p.ver_estadisticas <> 'nadie'
                     -- a un desconocido: nunca un menor
                     when not public.es_mayor(p.id) then false
                     when p.ver_estadisticas = 'todos' then true
                     when p.ver_estadisticas = 'seguidores' then
                          exists (select 1 from public.seguidores s where s.quien = auth.uid() and s.a = p.id)
                     else false
                   end
              from public.perfiles p where p.id = p_id), false));
$$;

-- ================================================================ 3. el cálculo
create or replace function public.estadisticas_calcular(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    hoy constant date := (now() at time zone 'America/Lima')::date;
    r jsonb;
begin
    with base as (
        select e.id, e.clave, e.datos, e.fecha,
               lead(e.fecha) over (order by e.fecha, e.id) siguiente
          from public.escuchas e
         where e.user_id = p_id
           and e.fecha > now() - interval '60 days'
           and e.fecha <= now() + interval '5 minutes'
           and (e.clave ~ '^yt:[A-Za-z0-9_-]{11}$' or e.clave like 'sub:%')
    ), conocidas as (
        -- cada canción se arma una sola vez (con los datos más completos que haya)
        select b.clave, public.estadisticas_cancion(b.clave, (array_agg(b.datos order by b.datos ? 'titulo' desc, b.fecha desc))[1]) cancion
          from base b group by b.clave
    ), esc as (
        select b.clave, c.cancion,
               (b.fecha at time zone 'America/Lima')::date dia,
               extract(hour from (b.fecha at time zone 'America/Lima'))::int hora,
               btrim(c.cancion ->> 'artista') artista,
               public.juego_plano(btrim(c.cancion ->> 'artista')) artista_clave,
               greatest(0, least(coalesce(nullif((c.cancion ->> 'duracion')::int, 0), 180),
                                 coalesce(extract(epoch from (b.siguiente - b.fecha))::int, 86400),
                                 900)) seg
          from base b join conocidas c on c.clave = b.clave
         where c.cancion is not null
    ), semana as (
        select * from esc where dia > hoy - 7
    ), por_cancion as (
        select s.clave, count(*)::int veces, sum(s.seg)::int seg, min(s.cancion::text)::jsonb cancion
          from semana s group by s.clave
    ), por_artista as (
        select s.artista_clave, min(s.artista) nombre, count(*)::int veces, sum(s.seg)::int seg
          from semana s where s.artista_clave <> '' group by s.artista_clave
    ), art_dias as (
        select e.artista_clave, array_agg(distinct e.dia) dias, min(e.artista) nombre
          from esc e where e.artista_clave <> '' and e.dia >= hoy - 1 - 60
         group by e.artista_clave
    ), rachas as (
        select a.artista_clave, a.nombre, public.estadisticas_racha(a.dias, hoy) dias
          from art_dias a
    ), generos as (
        select g.genero, sum(p.veces)::int veces
          from por_cancion p
          cross join lateral (select public.juego_genero_de(p.cancion) genero) g
         where g.genero is not null
         group by g.genero
    )
    select jsonb_build_object(
        'semana', jsonb_build_object(
            'minutos', coalesce((select sum(seg) from semana), 0) / 60,
            'minutos_anterior', coalesce((select sum(seg) from esc where dia > hoy - 14 and dia <= hoy - 7), 0) / 60,
            'escuchas', (select count(*) from semana),
            'canciones', (select count(*) from por_cancion),
            'artistas', (select count(*) from por_artista),
            'dias', (select jsonb_agg(jsonb_build_object('dia', g.d, 'minutos', coalesce(
                                         (select sum(s.seg) from semana s where s.dia = g.d), 0) / 60) order by g.d)
                       from generate_series(hoy - 6, hoy, interval '1 day') g0(t)
                       cross join lateral (select g0.t::date d) g)),
        'artista', (select jsonb_build_object(
                        'nombre', a.nombre, 'veces', a.veces, 'minutos', a.seg / 60,
                        'cancion', (select p.cancion from por_cancion p
                                     where public.juego_plano(btrim(p.cancion ->> 'artista')) = a.artista_clave
                                     order by p.veces desc, p.seg desc, p.clave limit 1))
                      from por_artista a order by a.veces desc, a.seg desc, a.artista_clave limit 1),
        'cancion', (select p.cancion || jsonb_build_object('veces', p.veces)
                      from por_cancion p order by p.veces desc, p.seg desc, p.clave limit 1),
        'racha_artista', (select jsonb_build_object(
                              'nombre', r.nombre, 'dias', r.dias,
                              'cancion', (select x.cancion from esc x where x.artista_clave = r.artista_clave
                                           order by x.dia desc, x.seg desc limit 1))
                            from rachas r
                            left join por_artista a on a.artista_clave = r.artista_clave
                           where r.dias >= 2
                           order by r.dias desc, coalesce(a.veces, 0) desc, r.artista_clave limit 1),
        'racha_dias', public.estadisticas_racha((select array_agg(distinct dia) from esc), hoy),
        'hora', (select jsonb_build_object('hora', h.hora, 'veces', h.n)
                   from (select hora, count(*)::int n from esc where dia > hoy - 14 group by hora) h
                  where h.n >= 3
                  order by h.n desc, h.hora limit 1),
        'generos', coalesce((select jsonb_agg(jsonb_build_object(
                                     'genero', x.genero, 'nombre', public.juego_genero_nombre(x.genero), 'veces', x.veces)
                                   order by x.veces desc, x.genero)
                               from (select * from generos order by veces desc, genero limit 3) x), '[]'::jsonb),
        'calculado', now())
      into r;
    return r;
end $$;

-- Lo calculado de una persona, guardado 5 minutos. Solo lo llaman funciones que ya revisaron el permiso.
create or replace function public.estadisticas_de(p_id uuid)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    g public.estadisticas_cache;
    d jsonb;
begin
    select * into g from public.estadisticas_cache where user_id = p_id;
    if found and g.calculado > now() - interval '5 minutes' then return g.datos; end if;
    d := public.estadisticas_calcular(p_id);
    insert into public.estadisticas_cache (user_id, datos, calculado) values (p_id, d, now())
        on conflict (user_id) do update set datos = excluded.datos, calculado = excluded.calculado;
    -- lo viejo de otros se borra de paso (pocas filas: una por persona)
    delete from public.estadisticas_cache where calculado < now() - interval '1 day';
    return d;
end $$;

-- ================================================================ 4. lo que llama la app
create or replace function public.perfil_estadisticas(p_usuario text)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    p public.perfiles;
    propio boolean;
    sonando jsonb := null;
    res jsonb;
begin
    if yo is null then return null; end if;
    select * into p from public.perfiles
     where usuario = lower(btrim(replace(coalesce(p_usuario, ''), '@', '')));
    if p.id is null or not public.estadisticas_visible(p.id) then return null; end if;
    propio := p.id = yo;

    -- «sonando ahora»: como escuchando_amigos (solo amigos, con el ajuste encendido, de 10 minutos)
    if propio or public.son_amigos(yo, p.id) then
        select e.pista into sonando
          from public.escuchando_ahora e
         where e.user_id = p.id and e.actualizado > now() - interval '10 minutes'
           and coalesce(p.mostrar_escuchando, true);
    end if;

    res := public.estadisticas_de(p.id) || jsonb_build_object('es_mio', propio, 'sonando', sonando);
    if propio then
        res := res || jsonb_build_object('nivel', p.ver_estadisticas, 'menor', not public.es_mayor(p.id));
    end if;
    return res;
end $$;

-- Frases destacadas de mis amigos esta semana (los que se dejan ver y escucharon algo en 7 días).
create or replace function public.estadisticas_amigos(p_limite int default 5)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    res jsonb;
begin
    if yo is null then return '[]'::jsonb; end if;
    with amigos as (
        select case when a.de = yo then a.para else a.de end id
          from public.amistades a
         where a.estado = 'aceptada' and (a.de = yo or a.para = yo)
    ), activos as (
        select p.id, p.usuario, p.nombre, p.foto_url, u.ultima
          from amigos x
          join public.perfiles p on p.id = x.id
          cross join lateral (select max(e.fecha) ultima from public.escuchas e
                               where e.user_id = p.id and e.fecha > now() - interval '7 days'
                                 and (e.clave ~ '^yt:[A-Za-z0-9_-]{11}$' or e.clave like 'sub:%')) u
         where u.ultima is not null and p.ver_estadisticas <> 'nadie'
           and public.estadisticas_visible(p.id)
         order by u.ultima desc
         limit 15
    ), con_datos as (
        select a.*, public.estadisticas_de(a.id) d from activos a
    ), frases as (
        select c.usuario, c.nombre, c.foto_url, c.ultima,
               case when (c.d -> 'racha_artista' ->> 'dias')::int >= 2 then 'racha'
                    when c.d -> 'artista' is not null and c.d -> 'artista' <> 'null'::jsonb then 'artista'
                    when c.d -> 'cancion' is not null and c.d -> 'cancion' <> 'null'::jsonb then 'cancion'
               end tipo, c.d
          from con_datos c
    )
    select coalesce(jsonb_agg(x.fila order by x.puntos desc, x.ultima desc), '[]'::jsonb) into res
      from (select f.ultima,
                   coalesce((f.d -> 'racha_artista' ->> 'dias')::int, 0) * 30
                     + coalesce((f.d -> 'semana' ->> 'minutos')::int, 0) / 10 puntos,
                   jsonb_build_object(
                       'usuario', f.usuario, 'nombre', f.nombre, 'foto_url', f.foto_url, 'tipo', f.tipo,
                       'artista', case f.tipo when 'racha' then f.d -> 'racha_artista' ->> 'nombre'
                                              else f.d -> 'artista' ->> 'nombre' end,
                       'dias', case when f.tipo = 'racha' then (f.d -> 'racha_artista' ->> 'dias')::int end,
                       'cancion', case f.tipo when 'racha' then f.d -> 'racha_artista' -> 'cancion'
                                              when 'artista' then f.d -> 'artista' -> 'cancion'
                                              else f.d -> 'cancion' end,
                       'minutos', coalesce((f.d -> 'semana' ->> 'minutos')::int, 0)) fila
              from frases f where f.tipo is not null
             order by 2 desc, f.ultima desc
             limit least(greatest(coalesce(p_limite, 5), 1), 10)) x;
    return res;
end $$;

create or replace function public.mi_ajuste_estadisticas()
returns jsonb language sql stable security definer set search_path = public as $$
    select case when auth.uid() is null then null else
        jsonb_build_object('nivel', coalesce((select ver_estadisticas from public.perfiles where id = auth.uid()), 'amigos'),
                           'menor', not public.es_mayor(auth.uid())) end;
$$;

create or replace function public.ajustar_estadisticas(p_nivel text)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    n text := lower(btrim(coalesce(p_nivel, '')));
begin
    if yo is null then raise exception 'inicia sesion'; end if;
    if n not in ('nadie', 'amigos', 'seguidores', 'todos') then raise exception 'opcion no valida'; end if;
    update public.perfiles set ver_estadisticas = n where id = yo;
    return public.mi_ajuste_estadisticas();
end $$;

-- ================================================================ 5. permisos
do $$
declare f text;
begin
    foreach f in array array[
        'perfil_estadisticas(text)', 'estadisticas_amigos(int)', 'mi_ajuste_estadisticas()',
        'ajustar_estadisticas(text)']
    loop
        execute format('revoke execute on function public.%s from public, anon', f);
        execute format('grant execute on function public.%s to authenticated', f);
    end loop;
    -- ayudas internas: nadie las llama desde la app
    foreach f in array array[
        'estadisticas_segundos(text)', 'estadisticas_cancion(text, jsonb)', 'estadisticas_racha(date[], date)',
        'estadisticas_visible(uuid)', 'estadisticas_calcular(uuid)', 'estadisticas_de(uuid)']
    loop
        execute format('revoke execute on function public.%s from public, anon, authenticated', f);
    end loop;
end $$;

-- ================================================================ formato de perfil_estadisticas
-- {
--   es_mio, sonando: {clave, video_id, titulo, artista, miniatura, duracion} | null,
--   semana: {minutos, minutos_anterior, escuchas, canciones, artistas, dias: [{dia, minutos}] (7, del más viejo a hoy)},
--   artista: {nombre, veces, minutos, cancion} | null,
--   cancion: {clave, video_id, titulo, artista, miniatura, duracion, veces (+ subida_id, ruta, portada, usuario
--             si es de la Comunidad)} | null,
--   racha_artista: {nombre, dias (≥ 2), cancion} | null,
--   racha_dias, hora: {hora (0-23, Lima), veces} | null, generos: [{genero, nombre, veces}] (hasta 3),
--   calculado,
--   nivel y menor (solo en el propio)
-- }
