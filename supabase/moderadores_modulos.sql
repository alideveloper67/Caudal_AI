-- ================================================================ Caudal: moderadores por módulos
-- Antes, moderar era «todo o nada» (la tabla moderadores). Ahora cada moderador tiene MÓDULOS:
--
--   revision   Revisión de música: aprobar o rechazar lo que la gente sube (y sus subidas salen directo).
--   grupos     Moderar cualquier grupo: ocultar mensajes, cerrar grupos, cerrar encuestas.
--   mascotas   Crear mascotitas propias para toda la comunidad.
--   retos      Ocultar sets de los retos DJ.
--
-- Los DUEÑOS de Caudal (título especial fundador_caudal: @aliceo y @aliceoapp) tienen siempre todos los
-- módulos y además el panel «Moderadores»: nombrar moderador a cualquier cuenta, elegir sus módulos y
-- quitárselos. Solo un dueño puede tocar a los moderadores.
--
-- Los moderadores que ya existían conservan TODOS los módulos. Se pega entero en el SQL Editor DESPUÉS de
-- social.sql, grupos.sql, mascotas_propias.sql y retos_dj.sql. Se puede ejecutar de nuevo sin romper nada.
-- Pruebas: supabase/pruebas/moderadores_modulos.prueba.mjs.

-- ---------------------------------------------------------------- 1. módulos
create or replace function public.moderacion_modulos()
returns text[] language sql immutable as $$
    select array['revision', 'grupos', 'mascotas', 'retos']
$$;

alter table public.moderadores add column if not exists modulos text[] not null default array['revision', 'grupos', 'mascotas', 'retos'];
alter table public.moderadores add column if not exists puesto_por uuid references auth.users (id) on delete set null;
alter table public.moderadores drop constraint if exists moderadores_modulos_validos;
alter table public.moderadores add constraint moderadores_modulos_validos
    check (modulos <@ array['revision', 'grupos', 'mascotas', 'retos']);

-- ¿Quien llama es dueño de Caudal?
create or replace function public.es_dueno_caudal()
returns boolean language sql stable security definer set search_path = public as $$
    select auth.uid() is not null
       and exists (select 1 from public.titulos_especiales where user_id = auth.uid() and titulo = 'fundador_caudal');
$$;

-- ¿Quien llama puede usar este módulo? (los dueños, todos)
create or replace function public.moderador_tiene(p_modulo text)
returns boolean language sql stable security definer set search_path = public as $$
    select auth.uid() is not null and (
        public.es_dueno_caudal()
        or exists (select 1 from public.moderadores where user_id = auth.uid() and p_modulo = any(modulos)));
$$;

-- ---------------------------------------------------------------- 2. lo de siempre, ahora por módulo
-- soy_moderador: tiene al menos un módulo (o es dueño). La app lo usa para enseñar el menú.
create or replace function public.soy_moderador()
returns boolean language sql stable security definer set search_path = public as $$
    select auth.uid() is not null and (
        public.es_dueno_caudal()
        or exists (select 1 from public.moderadores where user_id = auth.uid() and cardinality(modulos) > 0));
$$;

create or replace function public.grupo_moderador_caudal()
returns boolean language sql stable security definer set search_path = public as $$
    select public.moderador_tiene('grupos');
$$;

-- publica sin revisión: quien revisa música y los dueños
create or replace function public.puede_publicar(p_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
    select exists (select 1 from public.moderadores where user_id = p_id and 'revision' = any(modulos))
        or exists (select 1 from public.titulos_especiales where user_id = p_id and titulo = 'fundador_caudal');
$$;

-- Lo que puedo moderar yo: {dueno, modulos}.
create or replace function public.mi_moderacion()
returns jsonb language sql stable security definer set search_path = public as $$
    select jsonb_build_object(
        'dueno', public.es_dueno_caudal(),
        'modulos', to_jsonb(case when public.es_dueno_caudal() then public.moderacion_modulos()
                                 else coalesce((select modulos from public.moderadores where user_id = auth.uid()),
                                               array[]::text[]) end));
$$;

-- ---------------------------------------------------------------- 3. panel «Moderadores» (solo dueños)
create or replace function public.moderadores_lista()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
    if not public.es_dueno_caudal() then raise exception 'Solo los dueños de Caudal ven a los moderadores.'; end if;
    return coalesce((
        select jsonb_agg(jsonb_build_object(
                   'usuario', p.usuario, 'nombre', coalesce(nullif(p.nombre, ''), p.usuario),
                   'foto_url', coalesce(p.foto_url, ''), 'modulos', to_jsonb(m.modulos), 'creado', m.creado,
                   'dueno', exists (select 1 from public.titulos_especiales t
                                     where t.user_id = m.user_id and t.titulo = 'fundador_caudal'))
                   order by m.creado)
          from public.moderadores m join public.perfiles p on p.id = m.user_id), '[]'::jsonb);
end $$;

-- Nombra moderador a @usuario con esos módulos (o le cambia los módulos). Sin módulos = deja de serlo.
create or replace function public.moderador_poner(p_usuario text, p_modulos text[])
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    u uuid;
    mods text[];
begin
    if not public.es_dueno_caudal() then raise exception 'Solo los dueños de Caudal pueden nombrar moderadores.'; end if;
    select id into u from public.perfiles where lower(usuario) = lower(btrim(ltrim(coalesce(p_usuario, ''), '@')));
    if u is null then raise exception 'No existe la cuenta @%.', btrim(ltrim(coalesce(p_usuario, ''), '@')); end if;
    select coalesce(array_agg(distinct x order by x), array[]::text[]) into mods
      from unnest(coalesce(p_modulos, array[]::text[])) x where x = any(public.moderacion_modulos());
    if cardinality(mods) = 0 then
        delete from public.moderadores where user_id = u;
    else
        insert into public.moderadores (user_id, modulos, puesto_por) values (u, mods, auth.uid())
        on conflict (user_id) do update set modulos = excluded.modulos, puesto_por = excluded.puesto_por;
    end if;
    return public.moderadores_lista();
end $$;

create or replace function public.moderador_quitar(p_usuario text)
returns jsonb language sql volatile security definer set search_path = public as $$
    select public.moderador_poner(p_usuario, array[]::text[]);
$$;

-- ---------------------------------------------------------------- 4. funciones que revisan un módulo
CREATE OR REPLACE FUNCTION public.revision_pendientes(p_limite integer DEFAULT 60)
 RETURNS TABLE(id uuid, user_id uuid, usuario text, nombre text, titulo text, artista text, album text, duracion integer, ruta text, portada text, tamano bigint, estado text, reportes integer, motivos jsonb, creado timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    select s.id, s.user_id, p.usuario, p.nombre, s.titulo, s.artista, s.album, s.duracion, s.ruta,
           s.portada, s.tamano, s.estado,
           (select count(*)::int from public.reportes_subidas r where r.cancion = s.id),
           coalesce((select jsonb_agg(r.motivo) from public.reportes_subidas r
                      where r.cancion = s.id and r.motivo <> ''), '[]'::jsonb),
           s.creado
    from public.canciones_subidas s join public.perfiles p on p.id = s.user_id
    where public.moderador_tiene('revision') and s.estado in ('pendiente', 'revision')
    order by s.creado
    limit least(greatest(p_limite, 1), 200);
$function$;

CREATE OR REPLACE FUNCTION public.revision_contar()
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    select case when public.moderador_tiene('revision')
                then (select count(*)::int from public.canciones_subidas where estado in ('pendiente', 'revision'))
                else 0 end;
$function$;

CREATE OR REPLACE FUNCTION public.revision_resolver(p_id uuid, p_aprobar boolean, p_nota text DEFAULT ''::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
    if not public.moderador_tiene('revision') then raise exception 'no tienes permiso para revisar'; end if;
    update public.canciones_subidas
       set estado = case when p_aprobar then 'publicada' else 'retirada' end,
           nota = case when p_aprobar then '' else left(coalesce(trim(p_nota), ''), 300) end
     where id = p_id and estado in ('pendiente', 'revision');
    if not found then raise exception 'esa cancion ya no esta pendiente'; end if;
    if p_aprobar then delete from public.reportes_subidas where cancion = p_id; end if;
end $function$;

CREATE OR REPLACE FUNCTION public.mascota_propia_crear(p_nombre text, p_hoja text, p_grande text, p_ancho integer, p_alto integer, p_cuadros integer, p_densidad integer, p_para_todos boolean DEFAULT false)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    carpeta text := auth.uid()::text || '/mascotas/';
    nuevo uuid;
begin
    if auth.uid() is null or not public.moderador_tiene('mascotas') then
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
$function$;

CREATE OR REPLACE FUNCTION public.reto_dj_ocultar(p_set bigint, p_oculto boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    s public.retos_dj_sets;
begin
    if auth.uid() is null or not public.moderador_tiene('retos') then
        raise exception 'Solo el equipo de moderación puede hacer eso.';
    end if;
    update public.retos_dj_sets set oculto = coalesce(p_oculto, true) where id = p_set returning * into s;
    if not found then raise exception 'Ese set ya no está en el reto.'; end if;
    return public.reto_dj_json(s.semana);
end $function$;

-- ---------------------------------------------------------------- 5. permisos
revoke execute on function public.es_dueno_caudal() from public, anon;
grant execute on function public.es_dueno_caudal() to authenticated;
revoke execute on function public.moderador_tiene(text) from public, anon;
grant execute on function public.moderador_tiene(text) to authenticated;
revoke execute on function public.mi_moderacion() from public, anon;
grant execute on function public.mi_moderacion() to authenticated;
revoke execute on function public.moderadores_lista() from public, anon;
grant execute on function public.moderadores_lista() to authenticated;
revoke execute on function public.moderador_poner(text, text[]) from public, anon;
grant execute on function public.moderador_poner(text, text[]) to authenticated;
revoke execute on function public.moderador_quitar(text) from public, anon;
grant execute on function public.moderador_quitar(text) to authenticated;
grant execute on function public.moderacion_modulos() to authenticated;
