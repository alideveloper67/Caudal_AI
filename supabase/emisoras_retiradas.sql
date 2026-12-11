-- «En vivo» retirado (11/12): el dueño quitó la emisora en vivo de Caudal.
-- Las tablas y lo ya guardado se quedan (por si vuelve); aquí solo se apaga lo que se ve:
--   · nadie puede empezar una emisora nueva (ni desde la 3.1.0 ya instalada: se le explica);
--   · la lista «En vivo» sale vacía y ya no llegan avisos «X está en vivo».
-- Misma firma que en emisoras.sql, así que los permisos se conservan. Para volver atrás: pegar de nuevo emisoras.sql.

create or replace function public.emisora_iniciar(p_titulo text, p_alcance text default 'amigos')
returns jsonb language plpgsql security definer set search_path = public as $$
begin
    raise exception 'Las emisoras en vivo ya no están disponibles en Caudal.';
end $$;

create or replace function public.emisoras_en_vivo(p_limite integer default 30)
returns table (id uuid, titulo text, alcance text, usuario text, nombre text, foto_url text, pista jsonb,
               oyentes integer, empezo timestamptz, cercana boolean, es_mia boolean)
language sql stable security definer set search_path = public as $$
    select null::uuid, null::text, null::text, null::text, null::text, null::text, null::jsonb,
           null::integer, null::timestamptz, null::boolean, null::boolean
    where false;
$$;

create or replace function public.emisoras_avisos_para(p_user uuid)
returns table (usuario text, nombre text, foto_url text, emisora_id uuid, titulo text, empezo timestamptz)
language sql stable security definer set search_path = public as $$
    select null::text, null::text, null::text, null::uuid, null::text, null::timestamptz where false;
$$;

-- las que quedaran en el aire, se cierran
update public.emisoras set termino = now(), motivo_fin = 'locutor' where termino is null;
