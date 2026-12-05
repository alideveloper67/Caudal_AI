-- ================================================================ Caudal: temporadas del perfil
-- Insignias y marcos de TEMPORADA (Navidad, Año Nuevo, verano, San Valentín, Fiestas Patrias,
-- Halloween y Día de la Canción Criolla) para que la gente vuelva cada fecha.
--
--   · Cada temporada tiene una insignia que se gana haciendo algo en esas fechas (escuchar canciones
--     navideñas, dedicar una canción en San Valentín...). Se guarda por año («Navidad 2026»): es un
--     recuerdo que se queda para siempre.
--   · Quien ganó la insignia puede ponerse el MARCO animado de esa temporada, pero SOLO mientras dura
--     (aquí se mira la fecha de Lima). Al terminar, el perfil vuelve solo al marco de donador o al Aro
--     Caudal; el marco queda en su colección y vuelve a poder usarse en la misma fecha del año siguiente.
--   · Prioridad: el marco de temporada solo sale si la persona lo ELIGE; mientras sale, va en lugar del
--     marco de donador y del Aro Caudal (que no se tocan y vuelven solos al acabar la temporada).
--
-- Lo que se valida aquí (fechas en hora de Lima, como cumpleanos.sql):
--   · que la temporada esté activa al reclamar la insignia (con 2 días de gracia por si el teléfono
--     estuvo sin internet al final), y que el marco solo se elija mientras dura;
--   · San Valentín: que de verdad haya una canción dedicada en el mural de un amigo en esas fechas;
--   · lo demás (canciones escuchadas) lo cuenta la app, igual que los logros (logros.sql).
--
--   temporada_reclamar(temporada, progreso)  gana la insignia de la temporada activa
--   temporada_mias()                         mis insignias de temporada, el marco elegido y lo activo
--   temporada_elegir_marco(marco)            pone (o quita, con null) el marco de temporada
--   temporada_de(usuario)                    marco puesto e insignias de otra persona (mismas reglas
--                                            que su vitrina de logros: amigos, o perfil público de
--                                            mayor de edad; nunca con bloqueo)
--
-- Se pega en el SQL Editor de Supabase DESPUÉS de esquema.sql, social.sql, logros.sql y
-- perfil_social.sql (usa el mural para San Valentín). Solo AÑADE: no cambia ninguna función que ya
-- exista. Se puede ejecutar de nuevo sin romper nada. Pruebas: supabase/pruebas/temporadas.prueba.mjs.

-- ---------------------------------------------------------------- 1. el calendario
-- El mismo calendario vive en la app (lib/nucleo/temporadas.dart) y en el escritorio
-- (descargador/temporadas.py); la prueba test_temporadas.py comprueba que sean iguales.
-- (clave, mes y día en que empieza, mes y día en que termina, meta de la insignia)
create or replace function public.temporadas_calendario()
returns table (clave text, desde_mes int, desde_dia int, hasta_mes int, hasta_dia int, meta int)
language sql immutable as $$
    values ('navidad', 12, 1, 12, 26, 10),
           ('anio_nuevo', 12, 27, 1, 2, 10),
           ('verano', 1, 3, 3, 20, 15),
           ('san_valentin', 2, 7, 2, 15, 1),
           ('fiestas_patrias', 7, 20, 7, 31, 10),
           ('halloween', 10, 24, 10, 31, 13),
           ('cancion_criolla', 10, 28, 11, 1, 5)
$$;

-- La edición (año en que empieza) de la temporada que incluye ese día, o null si ese día no es de
-- la temporada. Año Nuevo cruza el año: el 1 de enero de 2027 es de la edición 2026.
create or replace function public.temporada_edicion(p_clave text, p_dia date)
returns int language sql immutable as $$
    select case
        when c.desde_mes * 100 + c.desde_dia <= c.hasta_mes * 100 + c.hasta_dia then
            case when extract(month from p_dia)::int * 100 + extract(day from p_dia)::int
                      between c.desde_mes * 100 + c.desde_dia and c.hasta_mes * 100 + c.hasta_dia
                 then extract(year from p_dia)::int end
        else
            case when extract(month from p_dia)::int * 100 + extract(day from p_dia)::int >= c.desde_mes * 100 + c.desde_dia
                     then extract(year from p_dia)::int
                 when extract(month from p_dia)::int * 100 + extract(day from p_dia)::int <= c.hasta_mes * 100 + c.hasta_dia
                     then extract(year from p_dia)::int - 1 end
        end
      from public.temporadas_calendario() c
     where c.clave = p_clave
$$;

-- Primer y último día de una edición.
create or replace function public.temporada_desde(p_clave text, p_edicion int)
returns date language sql immutable as $$
    select make_date(p_edicion, c.desde_mes, c.desde_dia) from public.temporadas_calendario() c where c.clave = p_clave
$$;

create or replace function public.temporada_hasta(p_clave text, p_edicion int)
returns date language sql immutable as $$
    select make_date(p_edicion + case when c.desde_mes * 100 + c.desde_dia > c.hasta_mes * 100 + c.hasta_dia
                                      then 1 else 0 end, c.hasta_mes, c.hasta_dia)
      from public.temporadas_calendario() c where c.clave = p_clave
$$;

-- Las temporadas activas ese día (en el orden del calendario).
create or replace function public.temporadas_activas_el(p_dia date)
returns text[] language sql immutable as $$
    select coalesce(array_agg(c.clave), '{}') from public.temporadas_calendario() c
     where public.temporada_edicion(c.clave, p_dia) is not null
$$;

-- El día de hoy en Lima (Perú no cambia la hora en verano).
create or replace function public.temporada_hoy()
returns date language sql stable as $$
    select (now() at time zone 'America/Lima')::date
$$;

-- ---------------------------------------------------------------- 2. lo guardado
create table if not exists public.temporadas_premios (
    user_id    uuid not null references auth.users (id) on delete cascade,
    temporada  text not null check (temporada ~ '^[a-z_]{1,32}$'),
    edicion    int not null check (edicion between 2020 and 2200),
    ganada     timestamptz not null default now(),
    primary key (user_id, temporada, edicion)
);

create table if not exists public.temporadas_eleccion (
    user_id      uuid primary key references auth.users (id) on delete cascade,
    marco        text check (marco is null or marco ~ '^[a-z_]{1,32}$'),
    actualizado  timestamptz not null default now()
);

alter table public.temporadas_premios  enable row level security;
alter table public.temporadas_eleccion enable row level security;
-- nadie lee ni escribe directamente: todo pasa por las funciones de abajo
revoke all on public.temporadas_premios, public.temporadas_eleccion from anon, authenticated;

-- ---------------------------------------------------------------- 3. ayudas internas
-- Las insignias de una persona, de la más nueva a la más vieja.
create or replace function public.temporada_premios_de(p_id uuid)
returns jsonb language sql stable security definer set search_path = public as $$
    select coalesce(jsonb_agg(jsonb_build_object(
               'temporada', t.temporada, 'edicion', t.edicion,
               'ganada', floor(extract(epoch from t.ganada))::bigint)
             order by t.ganada desc, t.temporada), '[]'::jsonb)
      from (select * from public.temporadas_premios where user_id = p_id order by ganada desc limit 200) t
$$;

-- El marco que se ve HOY: el elegido, si su temporada está activa y la persona tiene la insignia.
create or replace function public.temporada_marco_visible(p_id uuid, p_hoy date)
returns text language sql stable security definer set search_path = public as $$
    select e.marco from public.temporadas_eleccion e
     where e.user_id = p_id and e.marco is not null
       and public.temporada_edicion(e.marco, p_hoy) is not null
       and exists (select 1 from public.temporadas_premios t where t.user_id = p_id and t.temporada = e.marco)
$$;

create or replace function public.temporada_mias_el(p_hoy date)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
begin
    if yo is null then return null; end if;
    return jsonb_build_object(
        'premios', public.temporada_premios_de(yo),
        'marco', public.temporada_marco_visible(yo, p_hoy),
        'elegido', (select marco from public.temporadas_eleccion where user_id = yo),
        'activas', to_jsonb(public.temporadas_activas_el(p_hoy)),
        'hoy', to_char(p_hoy, 'YYYY-MM-DD'));
end $$;

-- Ganar la insignia (con el día como parámetro para poder probarlo; la app llama a temporada_reclamar).
create or replace function public.temporada_reclamar_el(p_temporada text, p_progreso int, p_hoy date)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    cal record;
    ed int;
    k int;
    desde date;
    hasta date;
begin
    if yo is null then raise exception 'Inicia sesión para ganar insignias de temporada.'; end if;
    select * into cal from public.temporadas_calendario() c where c.clave = p_temporada;
    if cal.clave is null then raise exception 'Esa temporada no existe.'; end if;
    -- la temporada activa hoy, o la que terminó hace como mucho 2 días (por si no había internet)
    for k in 0..2 loop
        ed := public.temporada_edicion(p_temporada, p_hoy - k);
        exit when ed is not null;
    end loop;
    if ed is null then raise exception 'Esta temporada no está activa ahora.'; end if;
    desde := public.temporada_desde(p_temporada, ed);
    hasta := public.temporada_hasta(p_temporada, ed);
    if p_temporada = 'san_valentin' then
        -- se comprueba aquí: una canción dedicada en el mural de un amigo durante esas fechas
        if not exists (select 1 from public.mural_perfil m
                        where m.autor = yo
                          and (m.creado at time zone 'America/Lima')::date between desde and hasta) then
            raise exception 'Dedica una canción en el mural de un amigo para ganar esta insignia.';
        end if;
    elsif coalesce(p_progreso, 0) < cal.meta then
        raise exception 'Aún te falta un poco para esta insignia.';
    end if;
    insert into public.temporadas_premios (user_id, temporada, edicion) values (yo, p_temporada, ed)
        on conflict do nothing;
    return public.temporada_mias_el(p_hoy);
end $$;

create or replace function public.temporada_elegir_marco_el(p_marco text, p_hoy date)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    m text := nullif(btrim(coalesce(p_marco, '')), '');
begin
    if yo is null then raise exception 'Inicia sesión para ponerte un marco.'; end if;
    if m is not null then
        if not exists (select 1 from public.temporadas_calendario() c where c.clave = m) then
            raise exception 'Ese marco no existe.';
        end if;
        if public.temporada_edicion(m, p_hoy) is null then
            raise exception 'Este marco solo se puede poner durante su temporada.';
        end if;
        if not exists (select 1 from public.temporadas_premios where user_id = yo and temporada = m) then
            raise exception 'Primero gana la insignia de esta temporada.';
        end if;
    end if;
    insert into public.temporadas_eleccion (user_id, marco, actualizado) values (yo, m, now())
        on conflict (user_id) do update set marco = excluded.marco, actualizado = now();
    return public.temporada_mias_el(p_hoy);
end $$;

-- Lo de otra persona: con las mismas reglas que su vitrina de logros (logros_de).
create or replace function public.temporada_de_el(p_usuario text, p_hoy date)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    p public.perfiles;
    yo uuid := auth.uid();
begin
    select * into p from public.perfiles where usuario = lower(btrim(coalesce(p_usuario, '')));
    if p.id is null or yo is null then return null; end if;
    if public.hay_bloqueo(yo, p.id) then return null; end if;
    if not (p.id = yo or public.relacion_con(p.id) = 'amigo'
            or (p.perfil_publico and public.es_mayor(p.id))) then
        return null;
    end if;
    return jsonb_build_object(
        'marco', public.temporada_marco_visible(p.id, p_hoy),
        'premios', public.temporada_premios_de(p.id),
        'activas', to_jsonb(public.temporadas_activas_el(p_hoy)));
end $$;

-- ---------------------------------------------------------------- 4. lo que llama la app
create or replace function public.temporada_reclamar(p_temporada text, p_progreso int default 0)
returns jsonb language sql security definer set search_path = public as $$
    select public.temporada_reclamar_el(p_temporada, p_progreso, public.temporada_hoy())
$$;

create or replace function public.temporada_mias()
returns jsonb language sql stable security definer set search_path = public as $$
    select public.temporada_mias_el(public.temporada_hoy())
$$;

create or replace function public.temporada_elegir_marco(p_marco text default null)
returns jsonb language sql security definer set search_path = public as $$
    select public.temporada_elegir_marco_el(p_marco, public.temporada_hoy())
$$;

create or replace function public.temporada_de(p_usuario text)
returns jsonb language sql stable security definer set search_path = public as $$
    select public.temporada_de_el(p_usuario, public.temporada_hoy())
$$;

-- ---------------------------------------------------------------- 5. permisos
do $$
declare f text;
begin
    foreach f in array array[
        'temporada_reclamar(text, int)', 'temporada_mias()', 'temporada_elegir_marco(text)', 'temporada_de(text)']
    loop
        execute format('revoke execute on function public.%s from public, anon', f);
        execute format('grant execute on function public.%s to authenticated', f);
    end loop;
    -- ayudas internas: nadie las llama desde la app (las que llevan el día como parámetro, menos aún)
    foreach f in array array[
        'temporada_premios_de(uuid)', 'temporada_marco_visible(uuid, date)', 'temporada_mias_el(date)',
        'temporada_reclamar_el(text, int, date)', 'temporada_elegir_marco_el(text, date)',
        'temporada_de_el(text, date)']
    loop
        execute format('revoke execute on function public.%s from public, anon, authenticated', f);
    end loop;
end $$;
