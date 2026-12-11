-- ================================================================ Caudal: seguidores (sin ser amigos)
-- Seguir a alguien sin pedirle amistad, pensado para DJs y artistas. Seguir NO abre el chat: el chat
-- privado sigue siendo solo entre amigos (abrir_chat de social.sql no cambia).
--
-- Reglas:
--   · Se puede seguir a quien uno puede ver socialmente (perfil_social_visible) y además tiene el perfil
--     público y es mayor de edad, o es amigo. Nunca a uno mismo. Nunca con un bloqueo en cualquier
--     sentido. Como mucho 200 seguimientos nuevos por día (frena a los robots).
--   · Al bloquear se borran los seguimientos en los dos sentidos (disparador sobre bloqueos: la función
--     bloquear de social.sql no se toca).
--   · Al dejar de ser amigos se borra el seguimiento hacia quien NO tiene perfil público de mayor de
--     edad (un menor o un perfil privado solo se podían seguir por ser amigos).
--   · Las listas de seguidores y seguidos solo las ve quien puede ver el perfil, y nunca enseñan a un
--     menor ante quien no es su amigo (ni siquiera a la persona seguida), ni a nadie con bloqueo.
--     Los contadores son el total real (un número no descubre a nadie).
--   · Aviso «X empezó a seguirte»: queda en la tabla seguidores_avisos (ver más abajo) para que el
--     sistema de avisos lo envíe. No se anota si quien sigue es menor y no es amigo (no se le enseña a
--     un desconocido), ni se repite para la misma pareja en 7 días (seguir/dejar/seguir no hace spam).
--   · Ver historias y notas: no cambia nada. Un perfil público de mayor ya lo ve cualquiera con sesión.
--
-- RPC para la app y el escritorio (todas reciben el @usuario, sin @):
--   seguir(p_usuario)            → {estado: 'siguiendo' | 'no_disponible' | 'limite', seguidores}
--   dejar_de_seguir(p_usuario)   → {estado: 'no_sigues', seguidores}
--   seguidores_de(p_usuario, p_limite, p_desde, p_busqueda) → filas (id, usuario, nombre, foto_url,
--                                   desde, lo_sigo, me_sigue, es_yo); vacío si no se puede ver
--   seguidos_de(...)             → igual, con las personas que sigue
--   perfil_seguimiento(p_usuario) → {seguidores, seguidos, lo_sigo, me_sigue, puedo_seguir} o null
--                                   (no se cambia ver_perfil, que también redefine premium.sql)
--
-- Se pega entero en el SQL Editor de Supabase DESPUÉS de perfil_social.sql (y de todo lo que ese
-- archivo pide antes). Se puede ejecutar de nuevo sin romper nada. Solo AÑADE.
-- Las pruebas están en supabase/pruebas/seguidores.prueba.mjs.

-- ---------------------------------------------------------------- 1. tablas
create table if not exists public.seguidores (
    quien   uuid not null references auth.users (id) on delete cascade,   -- quien sigue
    a       uuid not null references auth.users (id) on delete cascade,   -- a quien sigue
    creado  timestamptz not null default now(),
    primary key (quien, a),
    check (quien <> a)
);
create index if not exists seguidores_a on public.seguidores (a, creado desc);
create index if not exists seguidores_quien on public.seguidores (quien, creado desc);

-- Avisos «X empezó a seguirte», listos para que el sistema de avisos los envíe y marque enviado = true.
create table if not exists public.seguidores_avisos (
    id       bigint generated always as identity primary key,
    para     uuid not null references auth.users (id) on delete cascade,  -- la persona seguida
    de       uuid not null references auth.users (id) on delete cascade,  -- quien empezó a seguir
    creado   timestamptz not null default now(),
    enviado  boolean not null default false
);
create index if not exists seguidores_avisos_pendientes on public.seguidores_avisos (enviado, creado) where not enviado;
create index if not exists seguidores_avisos_par on public.seguidores_avisos (para, de, creado desc);

alter table public.seguidores enable row level security;
alter table public.seguidores_avisos enable row level security;
revoke all on public.seguidores, public.seguidores_avisos from anon, authenticated;

-- ---------------------------------------------------------------- 2. ayudas internas
-- ¿Quien llama puede EMPEZAR a seguir a esta persona?
create or replace function public.puedo_seguir(p_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
    select auth.uid() is not null and p_id is not null and p_id <> auth.uid()
       and public.perfil_social_visible(p_id)
       and not public.bloqueo_entre(auth.uid(), p_id)
       and (public.son_amigos(auth.uid(), p_id)
            or exists (select 1 from public.perfiles where id = p_id and perfil_publico and public.es_mayor(id)));
$$;

-- ¿Puede quien llama ver a esta persona dentro de una lista de seguidores/seguidos?
-- Sí si es él mismo; si no, sin bloqueo y que sea su amigo o mayor de edad (un menor no sale ante
-- desconocidos).
create or replace function public.seguidor_visible(p_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
    select auth.uid() is not null and (
        p_id = auth.uid()
        or (not public.bloqueo_entre(auth.uid(), p_id)
            and (public.son_amigos(auth.uid(), p_id) or public.es_mayor(p_id))));
$$;

create or replace function public.contar_seguidores(p_id uuid)
returns int language sql stable security definer set search_path = public as $$
    select count(*)::int from public.seguidores where a = p_id;
$$;

-- ---------------------------------------------------------------- 3. disparadores
-- Bloquear borra los seguimientos en los dos sentidos.
create or replace function public.seguidores_tras_bloqueo()
returns trigger language plpgsql security definer set search_path = public as $$
begin
    delete from public.seguidores
     where (quien = new.quien and a = new.a) or (quien = new.a and a = new.quien);
    return null;
end $$;
drop trigger if exists seguidores_tras_bloqueo on public.bloqueos;
create trigger seguidores_tras_bloqueo after insert on public.bloqueos
    for each row execute function public.seguidores_tras_bloqueo();

-- Dejar de ser amigos: el seguimiento hacia un perfil que no es público de mayor se pierde.
create or replace function public.seguidores_tras_amistad()
returns trigger language plpgsql security definer set search_path = public as $$
begin
    if tg_op = 'UPDATE' and new.estado = 'aceptada' then return null; end if;
    if old.estado <> 'aceptada' then return null; end if;
    delete from public.seguidores s
     where ((s.quien = old.de and s.a = old.para) or (s.quien = old.para and s.a = old.de))
       and not exists (select 1 from public.perfiles p
                        where p.id = s.a and p.perfil_publico and public.es_mayor(p.id));
    return null;
end $$;
drop trigger if exists seguidores_tras_amistad on public.amistades;
create trigger seguidores_tras_amistad after delete or update of estado on public.amistades
    for each row execute function public.seguidores_tras_amistad();

-- ---------------------------------------------------------------- 4. seguir y dejar de seguir
create or replace function public.seguir(p_usuario text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    otro uuid;
    nuevo boolean;
begin
    if yo is null then raise exception 'sin sesion'; end if;
    select id into otro from public.perfiles where usuario = lower(btrim(replace(coalesce(p_usuario, ''), '@', '')));
    if otro is null or not public.puedo_seguir(otro) then
        -- ya lo sigue (p. ej. desde que eran amigos): se respeta
        if otro is not null and exists (select 1 from public.seguidores where quien = yo and a = otro)
           and not public.bloqueo_entre(yo, otro) then
            return jsonb_build_object('estado', 'siguiendo', 'seguidores', public.contar_seguidores(otro));
        end if;
        return jsonb_build_object('estado', 'no_disponible', 'seguidores', 0);
    end if;
    if exists (select 1 from public.seguidores where quien = yo and a = otro) then
        return jsonb_build_object('estado', 'siguiendo', 'seguidores', public.contar_seguidores(otro));
    end if;
    if (select count(*) from public.seguidores where quien = yo and creado > now() - interval '1 day') >= 200 then
        return jsonb_build_object('estado', 'limite', 'seguidores', public.contar_seguidores(otro));
    end if;
    insert into public.seguidores (quien, a) values (yo, otro) on conflict do nothing;
    nuevo := found;
    -- el aviso: nunca descubre a un menor ante un desconocido, y no se repite en 7 días
    if nuevo and (public.es_mayor(yo) or public.son_amigos(yo, otro))
       and not exists (select 1 from public.seguidores_avisos
                        where para = otro and de = yo and creado > now() - interval '7 days') then
        insert into public.seguidores_avisos (para, de) values (otro, yo);
    end if;
    return jsonb_build_object('estado', 'siguiendo', 'seguidores', public.contar_seguidores(otro));
end $$;

create or replace function public.dejar_de_seguir(p_usuario text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    otro uuid;
begin
    if yo is null then raise exception 'sin sesion'; end if;
    select id into otro from public.perfiles where usuario = lower(btrim(replace(coalesce(p_usuario, ''), '@', '')));
    if otro is null then return jsonb_build_object('estado', 'no_sigues', 'seguidores', 0); end if;
    delete from public.seguidores where quien = yo and a = otro;
    return jsonb_build_object('estado', 'no_sigues',
        'seguidores', case when public.perfil_social_visible(otro) then public.contar_seguidores(otro) else 0 end);
end $$;

-- ---------------------------------------------------------------- 5. listas
drop function if exists public.seguidores_de(text, int, int, text);
create function public.seguidores_de(p_usuario text, p_limite int default 30, p_desde int default 0,
                                     p_busqueda text default '')
returns table (id uuid, usuario text, nombre text, foto_url text, desde timestamptz,
               lo_sigo boolean, me_sigue boolean, es_yo boolean)
language sql stable security definer set search_path = public as $$
    with dueno as (
        select p.id from public.perfiles p
         where p.usuario = lower(btrim(replace(coalesce(p_usuario, ''), '@', '')))
           and public.perfil_social_visible(p.id)
    ), b as (select replace(replace(btrim(coalesce(p_busqueda, '')), '%', ''), '_', '') as t)
    select x.id, x.usuario, x.nombre, x.foto_url, s.creado,
           exists (select 1 from public.seguidores m where m.quien = auth.uid() and m.a = x.id),
           exists (select 1 from public.seguidores m where m.quien = x.id and m.a = auth.uid()),
           x.id = auth.uid()
    from dueno d
    join public.seguidores s on s.a = d.id
    join public.perfiles x on x.id = s.quien
    cross join b
    where public.seguidor_visible(x.id)
      and (b.t = '' or x.usuario ilike '%' || b.t || '%' or x.nombre ilike '%' || b.t || '%')
    order by s.creado desc, x.usuario
    limit least(greatest(coalesce(p_limite, 30), 1), 60) offset greatest(coalesce(p_desde, 0), 0);
$$;

drop function if exists public.seguidos_de(text, int, int, text);
create function public.seguidos_de(p_usuario text, p_limite int default 30, p_desde int default 0,
                                   p_busqueda text default '')
returns table (id uuid, usuario text, nombre text, foto_url text, desde timestamptz,
               lo_sigo boolean, me_sigue boolean, es_yo boolean)
language sql stable security definer set search_path = public as $$
    with dueno as (
        select p.id from public.perfiles p
         where p.usuario = lower(btrim(replace(coalesce(p_usuario, ''), '@', '')))
           and public.perfil_social_visible(p.id)
    ), b as (select replace(replace(btrim(coalesce(p_busqueda, '')), '%', ''), '_', '') as t)
    select x.id, x.usuario, x.nombre, x.foto_url, s.creado,
           exists (select 1 from public.seguidores m where m.quien = auth.uid() and m.a = x.id),
           exists (select 1 from public.seguidores m where m.quien = x.id and m.a = auth.uid()),
           x.id = auth.uid()
    from dueno d
    join public.seguidores s on s.quien = d.id
    join public.perfiles x on x.id = s.a
    cross join b
    where public.seguidor_visible(x.id)
      and (b.t = '' or x.usuario ilike '%' || b.t || '%' or x.nombre ilike '%' || b.t || '%')
    order by s.creado desc, x.usuario
    limit least(greatest(coalesce(p_limite, 30), 1), 60) offset greatest(coalesce(p_desde, 0), 0);
$$;

-- ---------------------------------------------------------------- 6. contadores del perfil
create or replace function public.perfil_seguimiento(p_usuario text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    otro uuid;
begin
    if yo is null then return null; end if;
    select id into otro from public.perfiles where usuario = lower(btrim(replace(coalesce(p_usuario, ''), '@', '')));
    if otro is null or not public.perfil_social_visible(otro) then return null; end if;
    return jsonb_build_object(
        'seguidores', public.contar_seguidores(otro),
        'seguidos', (select count(*)::int from public.seguidores where quien = otro),
        'lo_sigo', exists (select 1 from public.seguidores where quien = yo and a = otro),
        'me_sigue', otro <> yo and exists (select 1 from public.seguidores where quien = otro and a = yo),
        'puedo_seguir', public.puedo_seguir(otro));
end $$;

-- ---------------------------------------------------------------- 7. permisos
do $$
declare f text;
begin
    foreach f in array array[
        'seguir(text)', 'dejar_de_seguir(text)', 'seguidores_de(text, int, int, text)',
        'seguidos_de(text, int, int, text)', 'perfil_seguimiento(text)']
    loop
        execute format('revoke execute on function public.%s from public, anon', f);
        execute format('grant execute on function public.%s to authenticated', f);
    end loop;
    -- ayudas internas y disparadores: nadie los llama desde la app
    foreach f in array array[
        'puedo_seguir(uuid)', 'seguidor_visible(uuid)', 'contar_seguidores(uuid)',
        'seguidores_tras_bloqueo()', 'seguidores_tras_amistad()']
    loop
        execute format('revoke execute on function public.%s from public, anon, authenticated', f);
    end loop;
end $$;
