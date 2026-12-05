-- ================================================================ Caudal: chat musical
-- Tres cosas para el chat y el perfil:
--
--   1. «Escuchando ahora»: qué suena cada persona, para que lo vean SOLO sus amigos (si lo permite:
--      «Mostrar lo que escucho», activado por defecto). La app lo sube al cambiar de canción (y un
--      repaso cada pocos minutos con la misma), no cada segundo. Si se deja de actualizar, caduca solo
--      a los 10 minutos: nadie aparece «escuchando» con la app cerrada.
--   2. «Lo que los dos aman»: hasta 5 canciones que les gustan a los dos. Devuelve SOLO las
--      coincidencias, nunca la lista del otro.
--   3. «Escuchar nuestra mezcla»: lo común primero y luego lo de cada uno. De la otra persona solo sale
--      lo que ya se podía ver: sus 25 más escuchadas si son amigos (como la «Mezcla» del chat) o su
--      top del mes (5) si su perfil es público.
--
-- Privacidad (como social.sql): nada con bloqueos; un perfil privado solo lo ven sus amigos; un menor
-- nunca es público; con las estadísticas ocultas («mostrar_top» apagado) no hay coincidencias ni mezcla.
--
-- Se pega en el SQL Editor de Supabase DESPUÉS de esquema.sql, social.sql, premium.sql y
-- perfil_social.sql. Es aditivo (no cambia nada de lo de antes) y se puede repetir sin romper nada.

-- ---------------------------------------------------------------- ajuste de privacidad
alter table public.perfiles add column if not exists mostrar_escuchando boolean not null default true;

-- ---------------------------------------------------------------- qué suena ahora
create table if not exists public.escuchando_ahora (
    user_id     uuid primary key references auth.users (id) on delete cascade,
    pista       jsonb not null check (jsonb_typeof(pista) = 'object' and pg_column_size(pista) < 2000),
    sala        text check (sala is null or sala ~ '^[A-Z0-9]{6}$'),   -- su sala de «Escuchar juntos»
    actualizado timestamptz not null default now()
);
create index if not exists escuchando_ahora_actualizado on public.escuchando_ahora (actualizado);

-- sin políticas: nadie la lee ni la escribe directo, solo con las funciones de abajo
alter table public.escuchando_ahora enable row level security;
revoke all on table public.escuchando_ahora from anon, authenticated;

-- Una canción contada para otros: solo lo sencillo (nunca rutas de archivos ni datos de más).
create or replace function public.pista_para_otros(p_clave text, p_datos jsonb)
returns jsonb language sql immutable set search_path = public as $$
    select case when vid ~ '^[A-Za-z0-9_-]{11}$' then jsonb_build_object(
        'clave', 'yt:' || vid,
        'video_id', vid,
        'titulo', left(coalesce(p_datos ->> 'titulo', ''), 150),
        'artista', left(coalesce(p_datos -> 'artistas' -> 0 ->> 'nombre', p_datos ->> 'artista', ''), 150),
        'miniatura', case when coalesce(p_datos ->> 'miniatura', p_datos ->> 'portada', '') ~ '^https://'
                          then left(coalesce(p_datos ->> 'miniatura', p_datos ->> 'portada'), 400)
                          else 'https://i.ytimg.com/vi/' || vid || '/hqdefault.jpg' end,
        'duracion', left(coalesce(p_datos ->> 'duracion', ''), 12))
    end
    from (select coalesce(nullif(p_datos ->> 'video_id', ''),
                          case when p_clave like 'yt:%' then substr(p_clave, 4) else '' end) as vid) x;
$$;

-- Lo que suena ahora (o null para decir «ya no suena nada»). Devuelve si se está mostrando: con el
-- ajuste apagado no se guarda nada (y lo que hubiera se borra).
drop function if exists public.poner_escuchando(jsonb, text);
create function public.poner_escuchando(p_pista jsonb, p_sala text default null)
returns boolean language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    limpia jsonb;
    s text := upper(trim(coalesce(p_sala, '')));
begin
    if yo is null then raise exception 'inicia sesion'; end if;
    if not coalesce((select mostrar_escuchando from public.perfiles where id = yo), false) then
        delete from public.escuchando_ahora where user_id = yo;
        return false;
    end if;
    if p_pista is not null and jsonb_typeof(p_pista) = 'object' then
        limpia := public.pista_para_otros(coalesce(p_pista ->> 'clave', ''), p_pista);
    end if;
    -- un archivo del teléfono no le sirve a nadie más: es como no sonar nada
    if limpia is null then
        delete from public.escuchando_ahora where user_id = yo;
        return true;
    end if;
    insert into public.escuchando_ahora (user_id, pista, sala, actualizado)
    values (yo, limpia, case when s ~ '^[A-Z0-9]{6}$' then s end, now())
    on conflict (user_id) do update
        set pista = excluded.pista, sala = excluded.sala, actualizado = excluded.actualizado;
    -- lo que caducó hace mucho se borra de paso (es una tabla pequeña: una fila por persona)
    delete from public.escuchando_ahora where actualizado < now() - interval '1 day';
    return true;
end $$;

drop function if exists public.quitar_escuchando();
create function public.quitar_escuchando()
returns void language sql volatile security definer set search_path = public as $$
    delete from public.escuchando_ahora where user_id = auth.uid();
$$;

-- Qué suenan mis amigos ahora: solo amigos, sin bloqueos, con el ajuste encendido y de los
-- últimos 10 minutos.
drop function if exists public.escuchando_amigos();
create function public.escuchando_amigos()
returns table (id uuid, usuario text, nombre text, pista jsonb, sala text, actualizado timestamptz)
language sql stable security definer set search_path = public as $$
    select p.id, p.usuario, p.nombre, e.pista, e.sala, e.actualizado
    from public.escuchando_ahora e
    join public.perfiles p on p.id = e.user_id
    where auth.uid() is not null
      and e.user_id <> auth.uid()
      and e.actualizado > now() - interval '10 minutes'
      and p.mostrar_escuchando
      and exists (select 1 from public.amistades a
                   where a.estado = 'aceptada'
                     and ((a.de = auth.uid() and a.para = e.user_id) or (a.para = auth.uid() and a.de = e.user_id)))
      and not public.hay_bloqueo(auth.uid(), e.user_id)
    order by e.actualizado desc;
$$;

-- El ajuste «Mostrar lo que escucho» (leer y cambiar). Al apagarlo se borra lo que hubiera.
drop function if exists public.mi_ajuste_escuchando();
create function public.mi_ajuste_escuchando()
returns boolean language sql stable security definer set search_path = public as $$
    select coalesce((select mostrar_escuchando from public.perfiles where id = auth.uid()), true);
$$;

drop function if exists public.ajustar_escuchando(boolean);
create function public.ajustar_escuchando(p_mostrar boolean)
returns boolean language plpgsql volatile security definer set search_path = public as $$
declare yo uuid := auth.uid();
begin
    if yo is null then raise exception 'inicia sesion'; end if;
    update public.perfiles set mostrar_escuchando = coalesce(p_mostrar, true) where id = yo;
    if not coalesce(p_mostrar, true) then
        delete from public.escuchando_ahora where user_id = yo;
    end if;
    return coalesce(p_mostrar, true);
end $$;

-- ---------------------------------------------------------------- gustos en común
-- ¿Se pueden cruzar mis gustos con los de esa persona? null si sí; si no, el motivo:
--   no_disponible (no existe o hay un bloqueo) · privado (perfil privado y no son amigos)
--   · ocultas (escondió sus estadísticas)
create or replace function public.motivo_sin_comun(p_otro uuid)
returns text language plpgsql stable security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    o public.perfiles;
begin
    if yo is null then raise exception 'inicia sesion'; end if;
    if p_otro is null or p_otro = yo then return 'no_disponible'; end if;
    select * into o from public.perfiles where id = p_otro;
    if o.id is null or public.hay_bloqueo(yo, p_otro) then return 'no_disponible'; end if;
    if not (public.son_amigos(yo, p_otro) or (o.perfil_publico and public.es_mayor(o.id))) then
        return 'privado';
    end if;
    if not o.mostrar_top then return 'ocultas'; end if;
    return null;
end $$;

-- Cuánto quiere cada uno cada canción: escuchas de 120 días + sus me gusta (valen 3).
create or replace function public.aprecio_canciones(p_x uuid, p_y uuid)
returns table (user_id uuid, clave text, datos jsonb, n double precision)
language sql stable security definer set search_path = public as $$
    with puntos as (
        select e.user_id, e.clave, max(e.datos::text)::jsonb as datos, count(*)::float as n
        from public.escuchas e
        where e.user_id in (p_x, p_y) and e.fecha > now() - interval '120 days' and e.clave like 'yt:%'
        group by e.user_id, e.clave
        union all
        select g.user_id, g.clave, g.datos, 3.0 from public.me_gusta g
        where g.user_id in (p_x, p_y) and g.clave like 'yt:%'
    )
    select p.user_id, p.clave, max(p.datos::text)::jsonb, sum(p.n) from puntos p group by p.user_id, p.clave;
$$;
-- solo la usan las funciones de aquí (con sus comprobaciones), nunca la app directo
revoke execute on function public.aprecio_canciones(uuid, uuid) from public, anon, authenticated;

-- «Lo que los dos aman»: hasta 5 canciones que los dos quieren (un me gusta o 2 escuchas cada uno).
-- {permitido, motivo, canciones: [{clave, video_id, titulo, artista, miniatura, duracion}]}
drop function if exists public.lo_que_los_dos_aman(uuid, int);
create function public.lo_que_los_dos_aman(p_otro uuid, p_limite int default 5)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    motivo text := public.motivo_sin_comun(p_otro);
    r jsonb;
begin
    if motivo is not null then
        return jsonb_build_object('permitido', false, 'motivo', motivo, 'canciones', '[]'::jsonb);
    end if;
    select coalesce(jsonb_agg(public.pista_para_otros(q.clave, q.datos) order by q.orden), '[]'::jsonb) into r
    from (select x.clave, x.datos, row_number() over (order by least(x.n, y.n) desc, x.n + y.n desc, x.clave) as orden
            from public.aprecio_canciones(yo, p_otro) x
            join public.aprecio_canciones(yo, p_otro) y on y.clave = x.clave
           where x.user_id = yo and y.user_id = p_otro and x.n >= 2 and y.n >= 2
           order by orden
           limit least(greatest(coalesce(p_limite, 5), 1), 5)) q
    where public.pista_para_otros(q.clave, q.datos) is not null;
    return jsonb_build_object('permitido', true, 'motivo', null, 'canciones', r);
end $$;

-- «Escuchar nuestra mezcla»: {permitido, motivo, afinidad, comunes (hasta 15), mias (25),
-- suyas (25 si son amigos; 5 de su top del mes si no), artistas_comunes (5)}.
drop function if exists public.mezcla_con(uuid);
create function public.mezcla_con(p_otro uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    motivo text := public.motivo_sin_comun(p_otro);
    amigos boolean;
    r jsonb;
begin
    if motivo is not null then
        return jsonb_build_object('permitido', false, 'motivo', motivo, 'comunes', '[]'::jsonb,
                                  'mias', '[]'::jsonb, 'suyas', '[]'::jsonb, 'artistas_comunes', '[]'::jsonb);
    end if;
    amigos := public.son_amigos(yo, p_otro);
    with a as (
        select x.user_id, x.clave, x.datos, x.n, public.pista_para_otros(x.clave, x.datos) as pista
        from public.aprecio_canciones(yo, p_otro) x
    ), comunes as (
        select x.pista, x.n + y.n as n, x.clave from a x join a y on y.clave = x.clave
        where x.user_id = yo and y.user_id = p_otro and x.pista is not null
        order by x.n + y.n desc, x.clave limit 15
    ), mias as (
        select x.pista, x.n, x.clave from a x
        where x.user_id = yo and x.pista is not null
          and not exists (select 1 from a b where b.user_id = p_otro and b.clave = x.clave)
        order by x.n desc, x.clave limit 25
    ), suyas_amigo as (
        select x.pista, x.n, x.clave from a x
        where amigos and x.user_id = p_otro and x.pista is not null
          and not exists (select 1 from a b where b.user_id = yo and b.clave = x.clave)
        order by x.n desc, x.clave limit 25
    ), suyas_publico as (
        -- de alguien que no es amigo, solo su top del mes (lo mismo que ya enseña su perfil público)
        select public.pista_para_otros(e.clave, max(e.datos::text)::jsonb) as pista, count(*)::float as n, e.clave
        from public.escuchas e
        where not amigos and e.user_id = p_otro and e.fecha > now() - interval '30 days' and e.clave like 'yt:%'
          and not exists (select 1 from a b where b.user_id = yo and b.clave = e.clave)
        group by e.clave order by count(*) desc, e.clave limit 5
    ), suyas as (
        select * from suyas_amigo union all select * from suyas_publico where pista is not null
    ), artistas as (
        select lower(coalesce(datos -> 'artistas' -> 0 ->> 'nombre', datos ->> 'artista', '')) as artista,
               user_id, sum(n) as n
        from a group by 1, 2
    ), artistas_comunes as (
        select initcap(x.artista) as nombre from artistas x join artistas y on y.artista = x.artista
        where x.user_id = yo and y.user_id = p_otro and x.artista <> ''
        order by least(x.n, y.n) desc, x.artista limit 5
    )
    select jsonb_build_object(
        'permitido', true, 'motivo', null,
        'afinidad', public.afinidad_entre(yo, p_otro),
        'comunes', coalesce((select jsonb_agg(pista order by n desc, clave) from comunes), '[]'::jsonb),
        'mias', coalesce((select jsonb_agg(pista order by n desc, clave) from mias), '[]'::jsonb),
        'suyas', coalesce((select jsonb_agg(pista order by n desc, clave) from suyas), '[]'::jsonb),
        'artistas_comunes', coalesce((select jsonb_agg(nombre) from artistas_comunes), '[]'::jsonb)) into r;
    return r;
end $$;

-- ---------------------------------------------------------------- permisos
revoke execute on function public.poner_escuchando(jsonb, text), public.quitar_escuchando(),
    public.escuchando_amigos(), public.mi_ajuste_escuchando(), public.ajustar_escuchando(boolean),
    public.motivo_sin_comun(uuid), public.lo_que_los_dos_aman(uuid, int), public.mezcla_con(uuid)
    from public, anon;
grant execute on function public.poner_escuchando(jsonb, text), public.quitar_escuchando(),
    public.escuchando_amigos(), public.mi_ajuste_escuchando(), public.ajustar_escuchando(boolean),
    public.motivo_sin_comun(uuid), public.lo_que_los_dos_aman(uuid, int), public.mezcla_con(uuid)
    to authenticated;
grant execute on function public.pista_para_otros(text, jsonb) to authenticated;
