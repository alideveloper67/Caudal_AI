-- ---------------------------------------------------------------- Logros de Caudal
-- Insignias por rachas de escucha, horas, canciones descubiertas, listas, escuchar con amigos...
-- Cada app las calcula y las guarda en el equipo; aquí se guarda una copia para que sean las mismas
-- en el teléfono y en la computadora, y la «vitrina» (hasta 3 logros que se lucen en el perfil).
--
--   logros_guardar(...)  junta lo del equipo con lo de la nube (nunca baja nada) y devuelve el total
--   logros_mios()        lo guardado de la cuenta
--   logros_de(usuario)   la vitrina de otra persona, con las mismas reglas que su perfil
--                        (amigos, o perfil público de mayor de edad; nunca con bloqueo)
--
-- Necesita esquema.sql y social.sql (perfiles, relacion_con, hay_bloqueo, es_mayor).
-- Se puede ejecutar de nuevo sin romper nada.

create table if not exists public.logros (
    user_id       uuid primary key references auth.users (id) on delete cascade,
    -- contadores: {"segundos": 7200, "canciones": 120, ...}; solo números enteros >= 0
    contadores    jsonb not null default '{}'::jsonb,
    -- días con música (aaaa-mm-dd), para las rachas; se guardan los 400 más recientes
    dias          text[] not null default '{}',
    -- dónde se usó Caudal: windows, android, ios, web
    plataformas   text[] not null default '{}',
    -- {"racha_7": 1731000000, ...}: cuándo se consiguió cada uno (segundos desde 1970)
    desbloqueados jsonb not null default '{}'::jsonb,
    vitrina       text[] not null default '{}' check (cardinality(vitrina) <= 3),
    actualizado   timestamptz not null default now()
);

-- Lo que aporta cada equipo (desde la versión con «equipos»): {"<equipo>": {"c": {"segundos": 900, ...},
-- "d": {"2026-12-01": 1800, ...}, "t": 1764600000}}. Los contadores que se SUMAN entre equipos (horas,
-- canciones de noche, salas...) salen de aquí: antes la nube se quedaba con el mayor de los equipos y lo
-- escuchado en el otro se perdía. «base» es lo que ya había al estrenar los aportes (se suma una vez).
alter table public.logros add column if not exists equipos jsonb not null default '{}'::jsonb;
alter table public.logros add column if not exists base jsonb;
update public.logros set base = coalesce(contadores, '{}'::jsonb) where base is null;
alter table public.logros alter column base set default '{}'::jsonb;

alter table public.logros enable row level security;

-- cada quien lee lo suyo; se escribe solo con logros_guardar (que valida y junta)
drop policy if exists "logros: leer lo mio" on public.logros;
create policy "logros: leer lo mio" on public.logros for select to authenticated
    using (user_id = auth.uid());

revoke all on public.logros from anon, authenticated;
grant select on public.logros to authenticated;

-- Los contadores que se suman entre equipos (lo demás se comparte y vale el mayor: la colección es la misma).
create or replace function public.logros_aditivos()
returns text[] language sql immutable as $$
    select array['segundos', 'noche', 'manana', 'juntos', 'anfitrion']
$$;

-- Los totales de la cuenta: cada contador sumable = base + lo de todos los equipos (nunca menos que lo
-- que ya decía la nube); «dia_max» = el día con más música sumando los equipos; «dias» = los días con
-- al menos un minuto entre todos (un día con 30 s en la PC y 40 s en el teléfono también cuenta).
create or replace function public.logros_totales(l public.logros)
returns jsonb language plpgsql immutable as $$
declare
    tot jsonb := '{}'::jsonb;
    k text;
    n bigint;
    dmax bigint;
    dias_sum text[];
begin
    foreach k in array public.logros_aditivos() loop
        select coalesce(sum((e.value -> 'c' ->> k)::bigint), 0) into n
          from jsonb_each(coalesce(l.equipos, '{}'::jsonb)) e
         where jsonb_typeof(e.value -> 'c' -> k) = 'number';
        n := greatest(coalesce((l.contadores ->> k)::bigint, 0), coalesce((l.base ->> k)::bigint, 0) + n);
        tot := tot || jsonb_build_object(k, n);
    end loop;
    with por_dia as (
        select d.key dia, sum((d.value #>> '{}')::bigint) seg
          from jsonb_each(coalesce(l.equipos, '{}'::jsonb)) e,
               jsonb_each(coalesce(e.value -> 'd', '{}'::jsonb)) d
         where jsonb_typeof(d.value) = 'number'
         group by d.key)
    select coalesce(max(seg), 0), coalesce(array_agg(dia) filter (where seg >= 60), '{}')
      into dmax, dias_sum from por_dia;
    tot := tot || jsonb_build_object('dia_max', greatest(coalesce((l.contadores ->> 'dia_max')::bigint, 0), dmax));
    select coalesce(array_agg(d order by d desc), '{}') into dias_sum from (
        select distinct d from unnest(coalesce(l.dias, '{}') || dias_sum) d
         where d ~ '^\d{4}-\d{2}-\d{2}$' order by d desc limit 400) q;
    return jsonb_build_object('contadores', tot, 'dias', to_jsonb(dias_sum));
end $$;

create or replace function public.logros_json(l public.logros)
returns jsonb language plpgsql immutable as $$
declare
    t jsonb := public.logros_totales(l);
begin
    return jsonb_build_object('contadores', coalesce(l.contadores, '{}'::jsonb) || (t -> 'contadores'),
                              'dias', t -> 'dias',
                              'plataformas', to_jsonb(coalesce(l.plataformas, '{}'::text[])),
                              'desbloqueados', coalesce(l.desbloqueados, '{}'::jsonb),
                              'vitrina', to_jsonb(coalesce(l.vitrina, '{}'::text[])),
                              'aportes', true,
                              'actualizado', l.actualizado);
end $$;

-- la versión anterior (sin equipo ni aporte): se cambia por la de abajo, que la acepta igual
drop function if exists public.logros_guardar(jsonb, text[], text[], jsonb, text[]);

create or replace function public.logros_guardar(p_contadores jsonb default '{}'::jsonb,
                                                 p_dias text[] default '{}',
                                                 p_plataformas text[] default '{}',
                                                 p_desbloqueados jsonb default '{}'::jsonb,
                                                 p_vitrina text[] default null,
                                                 p_equipo text default null,
                                                 p_aporte jsonb default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    actual public.logros;
    cont jsonb;
    desb jsonb;
    k text;
    v jsonb;
    n bigint;
    dias_n text[];
    plat_n text[];
    vit text[];
    eq jsonb;
    prev jsonb;
    nc jsonb;
    nd jsonb;
begin
    if yo is null then
        raise exception 'Inicia sesión para guardar tus logros.';
    end if;
    p_contadores := coalesce(p_contadores, '{}'::jsonb);
    p_desbloqueados := coalesce(p_desbloqueados, '{}'::jsonb);
    if jsonb_typeof(p_contadores) <> 'object' or jsonb_typeof(p_desbloqueados) <> 'object' then
        raise exception 'Datos de logros no válidos.';
    end if;
    if length(p_contadores::text) > 4000 or length(p_desbloqueados::text) > 8000
       or cardinality(coalesce(p_dias, '{}')) > 1000 then
        raise exception 'Datos de logros demasiado grandes.';
    end if;

    insert into public.logros (user_id) values (yo) on conflict (user_id) do nothing;
    select * into actual from public.logros where user_id = yo for update;

    -- contadores: gana el mayor (nunca se pierde lo conseguido en otro equipo)
    cont := coalesce(actual.contadores, '{}'::jsonb);
    for k, v in select * from jsonb_each(p_contadores) loop
        continue when k !~ '^[a-z0-9_]{1,32}$' or jsonb_typeof(v) <> 'number';
        n := least(greatest(floor((v #>> '{}')::numeric), 0), 1000000000)::bigint;
        if n > coalesce((cont ->> k)::bigint, 0) then
            cont := cont || jsonb_build_object(k, n);
        end if;
    end loop;

    -- desbloqueados: se juntan; si los dos lo tienen, vale la fecha más antigua
    desb := coalesce(actual.desbloqueados, '{}'::jsonb);
    for k, v in select * from jsonb_each(p_desbloqueados) loop
        continue when k !~ '^[a-z0-9_]{1,40}$' or jsonb_typeof(v) <> 'number';
        n := least(greatest(floor((v #>> '{}')::numeric), 0), 4102444800)::bigint;
        if not desb ? k or n < (desb ->> k)::bigint then
            desb := desb || jsonb_build_object(k, n);
        end if;
    end loop;
    if (select count(*) from jsonb_object_keys(desb)) > 200 then
        raise exception 'Demasiados logros.';
    end if;

    -- días: unión de fechas válidas, las 400 más recientes
    select coalesce(array_agg(d order by d desc), '{}') into dias_n from (
        select distinct d from unnest(coalesce(actual.dias, '{}') || coalesce(p_dias, '{}')) d
         where d ~ '^\d{4}-\d{2}-\d{2}$'
         order by d desc limit 400) q;

    select coalesce(array_agg(distinct p order by p), '{}') into plat_n
      from unnest(coalesce(actual.plataformas, '{}') || coalesce(p_plataformas, '{}')) p
     where p in ('windows', 'android', 'ios', 'web', 'web_movil', 'web_pc', 'macos', 'linux');

    -- lo de este equipo: cada número solo sube (un equipo nunca le quita a la cuenta)
    eq := coalesce(actual.equipos, '{}'::jsonb);
    if p_equipo is not null then
        if p_equipo !~ '^[A-Za-z0-9_-]{8,64}$' then
            raise exception 'Datos de logros no válidos.';
        end if;
        p_aporte := coalesce(p_aporte, '{}'::jsonb);
        if jsonb_typeof(p_aporte) <> 'object' or length(p_aporte::text) > 24000 then
            raise exception 'Datos de logros demasiado grandes.';
        end if;
        prev := coalesce(eq -> p_equipo, '{}'::jsonb);
        nc := coalesce(prev -> 'c', '{}'::jsonb);
        if jsonb_typeof(p_aporte -> 'c') = 'object' then
            for k, v in select * from jsonb_each(p_aporte -> 'c') loop
                continue when not (k = any(public.logros_aditivos())) or jsonb_typeof(v) <> 'number';
                n := least(greatest(floor((v #>> '{}')::numeric), 0), 1000000000)::bigint;
                if n > coalesce((nc ->> k)::bigint, 0) then
                    nc := nc || jsonb_build_object(k, n);
                end if;
            end loop;
        end if;
        nd := coalesce(prev -> 'd', '{}'::jsonb);
        if jsonb_typeof(p_aporte -> 'd') = 'object' then
            for k, v in select * from jsonb_each(p_aporte -> 'd') loop
                continue when k !~ '^\d{4}-\d{2}-\d{2}$' or jsonb_typeof(v) <> 'number';
                n := least(greatest(floor((v #>> '{}')::numeric), 0), 86400)::bigint;
                if n > coalesce((nd ->> k)::bigint, 0) then
                    nd := nd || jsonb_build_object(k, n);
                end if;
            end loop;
        end if;
        select coalesce(jsonb_object_agg(key, value), '{}'::jsonb) into nd
          from (select key, value from jsonb_each(nd) order by key desc limit 400) q;
        eq := eq || jsonb_build_object(p_equipo, jsonb_build_object(
            'c', nc, 'd', nd, 't', floor(extract(epoch from now()))::bigint));
        -- como mucho 12 equipos: si hay más, se olvida el que hace más que no aparece
        while (select count(*) from jsonb_object_keys(eq)) > 12 loop
            eq := eq - (select e.key from jsonb_each(eq) e where e.key <> p_equipo
                         order by coalesce((e.value ->> 't')::bigint, 0) limit 1);
        end loop;
    end if;

    -- vitrina: solo logros conseguidos, sin repetir, como mucho 3 (null = no se toca)
    if p_vitrina is null then
        vit := coalesce(actual.vitrina, '{}');
    else
        select coalesce(array_agg(x order by o), '{}') into vit from (
            select x, min(o) o from unnest(p_vitrina) with ordinality as t(x, o)
             where desb ? x group by x order by min(o) limit 3) q;
    end if;

    update public.logros
       set contadores = cont, desbloqueados = desb, dias = dias_n, plataformas = plat_n,
           vitrina = vit, equipos = eq, actualizado = now()
     where user_id = yo
    returning * into actual;
    return public.logros_json(actual);
end $$;

create or replace function public.logros_mios()
returns jsonb language sql stable security definer set search_path = public as $$
    select public.logros_json(l) from public.logros l where l.user_id = auth.uid()
$$;

-- la vitrina de otra persona: con las mismas reglas que ver_perfil
create or replace function public.logros_de(p_usuario text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    p public.perfiles;
    yo uuid := auth.uid();
    l public.logros;
begin
    select * into p from public.perfiles where usuario = lower(trim(p_usuario));
    if p.id is null or yo is null then return null; end if;
    if public.hay_bloqueo(yo, p.id) then return null; end if;
    if not (p.id = yo or public.relacion_con(p.id) = 'amigo'
            or (p.perfil_publico and public.es_mayor(p.id))) then
        return null;
    end if;
    select * into l from public.logros where user_id = p.id;
    if l.user_id is null then
        return jsonb_build_object('vitrina', '[]'::jsonb, 'total', 0, 'fechas', '{}'::jsonb);
    end if;
    return jsonb_build_object(
        'vitrina', to_jsonb(l.vitrina),
        'total', (select count(*) from jsonb_object_keys(l.desbloqueados)),
        'fechas', coalesce((select jsonb_object_agg(x, l.desbloqueados -> x) from unnest(l.vitrina) x), '{}'::jsonb));
end $$;

revoke execute on function public.logros_guardar(jsonb, text[], text[], jsonb, text[], text, jsonb) from public, anon;
revoke execute on function public.logros_mios() from public, anon;
revoke execute on function public.logros_de(text) from public, anon;
grant execute on function public.logros_guardar(jsonb, text[], text[], jsonb, text[], text, jsonb) to authenticated;
grant execute on function public.logros_mios() to authenticated;
grant execute on function public.logros_de(text) to authenticated;
