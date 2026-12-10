-- Mascotitas propias: las cuentas del equipo de Caudal (las que revisan la música, tabla
-- `moderadores`) pueden convertir sus imágenes en mascotitas del reproductor y del fondo.
--
--   · La app recorta la imagen, le quita el fondo y arma la hoja de animación (4 cuadros) en el
--     teléfono; aquí solo se guarda la ficha. Las imágenes van al almacén `avatares`, en la carpeta
--     de quien la crea: `<su id>/mascotas/<id>.png` (la hoja) y `<id>_grande.png` (el personaje
--     del fondo). Las reglas del almacén ya obligan a que cada uno escriba solo en su carpeta.
--   · Por defecto la mascota es SOLO de quien la crea. Con `para_todos` la ven todas las cuentas,
--     y la pueden elegir los donadores y fundadores (igual que las del catálogo).
--
-- Se ejecuta después de social.sql (usa `moderadores` y `soy_moderador`). Se puede repetir.

create table if not exists public.mascotas_propias (
    id          uuid primary key default gen_random_uuid(),
    user_id     uuid not null references auth.users (id) on delete cascade,
    nombre      text not null check (char_length(nombre) between 1 and 40),
    hoja        text not null,
    grande      text not null,
    ancho       int  not null check (ancho between 8 and 200),
    alto        int  not null check (alto between 8 and 200),
    cuadros     int  not null default 4 check (cuadros between 2 and 8),
    densidad    int  not null default 4 check (densidad between 1 and 4),
    para_todos  boolean not null default false,
    creado      timestamptz not null default now()
);
create index if not exists mascotas_propias_usuario on public.mascotas_propias (user_id, creado desc);

alter table public.mascotas_propias enable row level security;
-- nadie escribe la tabla a mano: todo pasa por las funciones de abajo
revoke all on public.mascotas_propias from anon, authenticated;

-- Las que ve esta cuenta: las suyas y las compartidas con todos (las más nuevas primero).
create or replace function public.mascotas_propias_ver()
returns table (id uuid, user_id uuid, nombre text, hoja text, grande text, ancho int, alto int,
               cuadros int, densidad int, para_todos boolean, mia boolean)
language sql stable security definer set search_path = public as $$
    select m.id, m.user_id, m.nombre, m.hoja, m.grande, m.ancho, m.alto, m.cuadros, m.densidad,
           m.para_todos, m.user_id = auth.uid()
      from public.mascotas_propias m
     where auth.uid() is not null and (m.user_id = auth.uid() or m.para_todos)
     order by (m.user_id = auth.uid()) desc, m.creado desc
     limit 200;
$$;

-- Crear una (solo el equipo de Caudal). Las rutas tienen que estar en SU carpeta.
create or replace function public.mascota_propia_crear(p_nombre text, p_hoja text, p_grande text,
                                                       p_ancho int, p_alto int, p_cuadros int,
                                                       p_densidad int, p_para_todos boolean default false)
returns uuid language plpgsql security definer set search_path = public as $$
declare
    carpeta text := auth.uid()::text || '/mascotas/';
    nuevo uuid;
begin
    if auth.uid() is null or not public.soy_moderador() then
        raise exception 'Solo el equipo de Caudal puede crear mascotitas.';
    end if;
    if left(coalesce(p_hoja, ''), length(carpeta)) <> carpeta
       or left(coalesce(p_grande, ''), length(carpeta)) <> carpeta then
        raise exception 'La imagen de la mascotita no está en tu carpeta.';
    end if;
    if (select count(*) from public.mascotas_propias where user_id = auth.uid()) >= 60 then
        raise exception 'Ya tienes 60 mascotitas: borra alguna para crear otra.';
    end if;
    insert into public.mascotas_propias (user_id, nombre, hoja, grande, ancho, alto, cuadros, densidad, para_todos)
    values (auth.uid(), btrim(p_nombre), p_hoja, p_grande, p_ancho, p_alto, p_cuadros, p_densidad,
            coalesce(p_para_todos, false))
    returning id into nuevo;
    return nuevo;
end;
$$;

-- Compartirla con todos o dejarla solo para mí.
create or replace function public.mascota_propia_compartir(p_id uuid, p_para_todos boolean)
returns void language sql security definer set search_path = public as $$
    update public.mascotas_propias set para_todos = coalesce(p_para_todos, false)
     where id = p_id and user_id = auth.uid();
$$;

-- Borrar una mía (las imágenes del almacén las borra la app).
create or replace function public.mascota_propia_borrar(p_id uuid)
returns void language sql security definer set search_path = public as $$
    delete from public.mascotas_propias where id = p_id and user_id = auth.uid();
$$;

revoke execute on function public.mascotas_propias_ver() from public, anon;
revoke execute on function public.mascota_propia_crear(text, text, text, int, int, int, int, boolean) from public, anon;
revoke execute on function public.mascota_propia_compartir(uuid, boolean) from public, anon;
revoke execute on function public.mascota_propia_borrar(uuid) from public, anon;
grant execute on function public.mascotas_propias_ver() to authenticated;
grant execute on function public.mascota_propia_crear(text, text, text, int, int, int, int, boolean) to authenticated;
grant execute on function public.mascota_propia_compartir(uuid, boolean) to authenticated;
grant execute on function public.mascota_propia_borrar(uuid) to authenticated;

-- (borrar las imágenes del almacén ya lo permite la regla «avatar: borrar el mio» de social.sql)
