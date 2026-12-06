-- ================================================================ Caudal: compatibilidad musical
-- «¿Cuánto se parecen nuestros gustos?» entre dos AMIGOS: un porcentaje con su explicación.
--
--   · Artistas: los que escuchan los dos (120 días), con afinidad_entre de social.sql.
--   · Canciones: las que quieren los dos (escuchas de 120 días y me gusta), como «Lo que los dos aman».
--   · Géneros: los de su perfil y los que más escucha cada uno (su «huella musical»).
--   · Energía: lo movida que es su música, medida en su propio equipo con el análisis del DJ.
-- Cada parte solo cuenta si hay datos de los dos; el porcentaje es la media ponderada de las que hay
-- (artistas 35 %, canciones 35 %, géneros 20 %, energía 10 %).
--
-- La «lista mezclada de los dos» es la de siempre: mezcla_con (chat_musical.sql).
--
-- Privacidad (como chat_musical.sql y social.sql):
--   · Solo entre AMIGOS y nunca con un bloqueo de por medio.
--   · Si la otra persona ocultó sus estadísticas («mostrar_top» apagado), no hay compatibilidad.
--   · La huella musical (energía y géneros que más escucha) nadie la lee directo: solo sale aquí,
--     convertida en lo que tienen EN COMÚN (nunca la lista del otro).
--
-- Se pega en el SQL Editor de Supabase DESPUÉS de chat_musical.sql (y de lo que ese archivo pide).
-- Se puede repetir sin romper nada. Solo AÑADE: no cambia ninguna función ni tabla que ya exista.
-- Las pruebas están en supabase/pruebas/compatibilidad.prueba.mjs.

-- ---------------------------------------------------------------- huella musical
create table if not exists public.huella_musical (
    user_id      uuid primary key references auth.users (id) on delete cascade,
    energia      smallint check (energia is null or energia between 0 and 100),
    generos      text[] not null default '{}' check (cardinality(generos) <= 5),
    actualizado  timestamptz not null default now()
);
alter table public.huella_musical enable row level security;
revoke all on public.huella_musical from anon, authenticated;

-- Un género escrito de cualquier forma («Reguetón», «Hip hop», «hiphop», «Electrónica») a su clave
-- (las mismas de lib/nucleo/generos.dart y generos.py). Null si no se reconoce.
create or replace function public.genero_clave(p text)
returns text language sql immutable as $$
    select case
        when x in ('regueton', 'reggaeton', 'urbano', 'perreo', 'dembow', 'latino') then 'urbano'
        when x in ('hiphop', 'rap', 'trap', 'drill') then 'hiphop'
        when x in ('rock', 'metal', 'punk', 'grunge', 'alternativo', 'indierock') then 'rock'
        when x in ('pop', 'indie', 'indiepop', 'popenespanol') then 'pop'
        when x in ('balada', 'baladas', 'bolero', 'boleros', 'romantica') then 'balada'
        when x in ('electronica', 'electronic', 'edm', 'house', 'techno', 'trance', 'dance') then 'electronica'
        when x in ('clasica', 'jazz', 'lofi', 'instrumental', 'clasicayjazz') then 'clasica'
        when x in ('kpop', 'jpop', 'anime') then 'kpop'
        when x in ('regional', 'regionalmexicano', 'corridos', 'banda', 'ranchera', 'mariachi') then 'regional'
        when x in ('folclore', 'folklore', 'huayno', 'andina', 'criolla') then 'folclore'
        when x in ('cumbia', 'salsa', 'bachata', 'merengue', 'vallenato') then x
        else null end
    from (select regexp_replace(lower(translate(coalesce(p, ''), 'ÁÉÍÓÚÜÑáéíóúüñ', 'AEIOUUNaeiouun')), '[^a-z]', '', 'g') as x) q;
$$;

-- Cómo se le dice a un género en pantalla.
create or replace function public.genero_nombre(p_clave text)
returns text language sql immutable as $$
    select case p_clave
        when 'urbano' then 'Urbano' when 'hiphop' then 'Hip hop' when 'rock' then 'Rock' when 'pop' then 'Pop'
        when 'balada' then 'Baladas' when 'electronica' then 'Electrónica' when 'clasica' then 'Clásica y jazz'
        when 'kpop' then 'K-pop' when 'regional' then 'Regional mexicano' when 'folclore' then 'Folclore'
        when 'cumbia' then 'Cumbia' when 'salsa' then 'Salsa' when 'bachata' then 'Bachata'
        when 'merengue' then 'Merengue' when 'vallenato' then 'Vallenato'
        else initcap(coalesce(p_clave, '')) end;
$$;

-- Guarda mi huella (la calcula cada app con lo que tiene en el equipo). Devuelve true si se guardó.
-- energía: 0..100 o null (sin canciones analizadas); géneros: como mucho 5, de los conocidos.
create or replace function public.poner_huella_musical(p_energia int default null, p_generos text[] default '{}')
returns boolean language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    g text[];
begin
    if yo is null then raise exception 'Inicia sesión para guardar tus gustos.'; end if;
    if cardinality(coalesce(p_generos, '{}')) > 20 then raise exception 'Demasiados géneros.'; end if;
    select coalesce(array_agg(k order by o), '{}') into g from (
        select k, min(o) as o from (
            select public.genero_clave(x) as k, o from unnest(coalesce(p_generos, '{}')) with ordinality as t(x, o)) a
         where k is not null group by k order by min(o) limit 5) b;
    insert into public.huella_musical (user_id, energia, generos, actualizado)
    values (yo, case when p_energia between 0 and 100 then p_energia end, g, now())
    on conflict (user_id) do update
        set energia = excluded.energia, generos = excluded.generos, actualizado = now();
    return true;
end $$;

-- Los géneros de alguien: los de su perfil y los de su huella (claves, sin repetir).
create or replace function public.generos_de(p_id uuid)
returns text[] language sql stable security definer set search_path = public as $$
    select coalesce(array_agg(distinct k), '{}') from (
        select public.genero_clave(x) as k from public.perfiles p, unnest(p.generos) x where p.id = p_id
        union all
        select x from public.huella_musical h, unnest(h.generos) x where h.user_id = p_id) q
     where k is not null;
$$;

-- ---------------------------------------------------------------- compatibilidad
-- {permitido, motivo, porcentaje (0..100 o null si aún no hay datos), nivel, partes: [{clave, valor}],
--  artistas_comunes (5), generos_comunes, canciones_comunes (cuántas), canciones (hasta 5, como «Lo que
--  los dos aman»), energia: {mia, suya} o null}
-- motivo: no_disponible (no existe, consigo mismo o hay un bloqueo) · solo_amigos · ocultas
create or replace function public.compatibilidad_con(p_otro uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    o public.perfiles;
    motivo text;
    n_yo double precision; n_otro double precision;
    v_art int; v_can int; v_gen int; v_ene int;
    c_comun double precision; s_yo double precision; s_otro double precision; n_comunes int;
    g_yo text[]; g_otro text[]; g_comun text[];
    e_yo int; e_otro int;
    partes jsonb := '[]'::jsonb;
    suma double precision := 0; pesos double precision := 0;
    pct int;
    arts jsonb;
    canciones jsonb;
begin
    if yo is null then raise exception 'inicia sesion'; end if;
    select * into o from public.perfiles where id = p_otro;
    if p_otro is null or p_otro = yo or o.id is null or public.hay_bloqueo(yo, p_otro) then
        motivo := 'no_disponible';
    elsif not public.son_amigos(yo, p_otro) then
        motivo := 'solo_amigos';
    elsif not o.mostrar_top then
        motivo := 'ocultas';
    end if;
    if motivo is not null then
        return jsonb_build_object('permitido', false, 'motivo', motivo, 'porcentaje', null, 'partes', '[]'::jsonb,
                                  'artistas_comunes', '[]'::jsonb, 'generos_comunes', '[]'::jsonb,
                                  'canciones_comunes', 0, 'canciones', '[]'::jsonb, 'energia', null);
    end if;

    -- artistas: solo si los dos escucharon algo en 120 días
    select count(*) filter (where user_id = yo), count(*) filter (where user_id = p_otro) into n_yo, n_otro
      from public.escuchas where user_id in (yo, p_otro) and fecha > now() - interval '120 days';
    if n_yo > 0 and n_otro > 0 then
        v_art := public.afinidad_entre(yo, p_otro);
        partes := partes || jsonb_build_array(jsonb_build_object('clave', 'artistas', 'valor', v_art));
        suma := suma + 0.35 * v_art; pesos := pesos + 0.35;
    end if;

    -- canciones: cuánto se solapa lo que quieren (escuchas + me gusta), sobre lo del que menos tiene
    select coalesce(sum(least(x.n, y.n)), 0), count(*) into c_comun, n_comunes
      from public.aprecio_canciones(yo, p_otro) x
      join public.aprecio_canciones(yo, p_otro) y on y.clave = x.clave
     where x.user_id = yo and y.user_id = p_otro;
    select coalesce(sum(n) filter (where user_id = yo), 0), coalesce(sum(n) filter (where user_id = p_otro), 0)
      into s_yo, s_otro from public.aprecio_canciones(yo, p_otro);
    if s_yo > 0 and s_otro > 0 then
        v_can := round(least(1.0, c_comun / least(s_yo, s_otro) * 2.0) * 100)::int;
        partes := partes || jsonb_build_array(jsonb_build_object('clave', 'canciones', 'valor', v_can));
        suma := suma + 0.35 * v_can; pesos := pesos + 0.35;
    end if;

    -- géneros: los que comparten sobre los del que tiene menos
    g_yo := public.generos_de(yo);
    g_otro := public.generos_de(p_otro);
    select coalesce(array_agg(x order by x), '{}') into g_comun from unnest(g_yo) x where x = any(g_otro);
    if cardinality(g_yo) > 0 and cardinality(g_otro) > 0 then
        v_gen := round(100.0 * cardinality(g_comun) / least(cardinality(g_yo), cardinality(g_otro)))::int;
        partes := partes || jsonb_build_array(jsonb_build_object('clave', 'generos', 'valor', v_gen));
        suma := suma + 0.20 * v_gen; pesos := pesos + 0.20;
    end if;

    -- energía: lo parecida que es (100 = igual de movida)
    select energia into e_yo from public.huella_musical where user_id = yo;
    select energia into e_otro from public.huella_musical where user_id = p_otro;
    if e_yo is not null and e_otro is not null then
        v_ene := greatest(0, 100 - 2 * abs(e_yo - e_otro));
        partes := partes || jsonb_build_array(jsonb_build_object('clave', 'energia', 'valor', v_ene));
        suma := suma + 0.10 * v_ene; pesos := pesos + 0.10;
    end if;

    pct := case when pesos > 0 then least(100, greatest(0, round(suma / pesos)))::int end;

    -- artistas en común (los que más escuchan los dos)
    with puntos as (
        select user_id, lower(coalesce(datos -> 'artistas' -> 0 ->> 'nombre', datos ->> 'artista', '')) as artista,
               count(*)::float as n
          from public.escuchas
         where user_id in (yo, p_otro) and fecha > now() - interval '120 days'
         group by 1, 2)
    select coalesce(jsonb_agg(initcap(artista) order by m desc, artista), '[]'::jsonb) into arts from (
        select x.artista, least(x.n, y.n) as m from puntos x join puntos y on y.artista = x.artista
         where x.user_id = yo and y.user_id = p_otro and x.artista <> ''
         order by least(x.n, y.n) desc, x.artista limit 5) q;

    canciones := coalesce(public.lo_que_los_dos_aman(p_otro, 5) -> 'canciones', '[]'::jsonb);

    return jsonb_build_object(
        'permitido', true, 'motivo', null,
        'porcentaje', pct,
        'nivel', case when pct is null then null when pct >= 80 then 'almas' when pct >= 60 then 'muy'
                      when pct >= 40 then 'bien' when pct >= 20 then 'distintos' else 'opuestos' end,
        'partes', partes,
        'artistas_comunes', arts,
        'generos_comunes', coalesce((select jsonb_agg(public.genero_nombre(x) order by x) from unnest(g_comun) x), '[]'::jsonb),
        'canciones_comunes', n_comunes,
        'canciones', canciones,
        'energia', case when e_yo is not null and e_otro is not null
                        then jsonb_build_object('mia', e_yo, 'suya', e_otro) end);
end $$;

-- ---------------------------------------------------------------- permisos
revoke execute on function public.generos_de(uuid) from public, anon, authenticated;
revoke execute on function public.poner_huella_musical(int, text[]), public.compatibilidad_con(uuid) from public, anon;
grant execute on function public.poner_huella_musical(int, text[]), public.compatibilidad_con(uuid) to authenticated;
