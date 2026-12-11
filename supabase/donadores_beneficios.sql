-- ================================================================ Beneficios de donador: número, fondo animado y fuentes
-- Tres cosas nuevas para quien apoya a Caudal:
--   · número de donador: cada donador recibe un número fijo por orden de llegada («Donador #12»). Lo asigna
--     el servidor al darle el título donador_caudal (y, al aplicar este archivo, a los que ya lo tenían, por
--     la fecha de su título). Los fundadores (título fundador_caudal) no llevan número: su insignia dice
--     «Fundador». El número NO se reutiliza nunca (secuencia) y NO cambia: si alguien deja de ser donador
--     CONSERVA su número reservado; mientras no tenga beneficios vigentes la insignia no se ve y vuelve
--     igual (el mismo número) si vuelve a donar. Si la cuenta se borra, su número queda vacante para siempre;
--   · fondo animado del perfil: uno de los fondos hechos por la app (lista cerrada) o un GIF/WebP propio en
--     avatares/<id>/fondo_animado.gif|webp. Lo ve quien puede ver el perfil (no con bloqueo). El GIF propio se
--     puede reportar: con 3 reportes de personas distintas se oculta hasta que un dueño de Caudal lo revise;
--   · fuente del nombre y de las notas musicales: tipografía de una lista cerrada.
--
-- El servidor manda: sin beneficios vigentes (es_premium) nada de esto se escribe (lo guardado se conserva
-- y vuelve al volver a donar), y lo que no está en las listas se descarta. Fondo y fuente valen también con
-- el pase de prueba (como el marco y el efecto); el número es solo para donadores y fundadores de verdad.
--
-- Se pega entero en el SQL Editor de Supabase DESPUÉS de esquema.sql, social.sql y premium.sql (usa
-- es_premium, tipo_premium, puede_tener_fondo, es_mayor, relacion_con y hay_bloqueo). Se puede ejecutar de
-- nuevo sin romper nada. Pruebas: supabase/pruebas/donadores_beneficios.prueba.mjs.

-- ---------------------------------------------------------------- 1. número de donador
create sequence if not exists public.numeros_donador_seq;

create table if not exists public.numeros_donador (
    user_id  uuid primary key references auth.users (id) on delete cascade,
    numero   integer not null unique check (numero > 0),
    asignado timestamptz not null default now()
);
alter table public.numeros_donador enable row level security;
revoke all on public.numeros_donador from anon, authenticated;
revoke all on sequence public.numeros_donador_seq from public, anon, authenticated;

-- Da su número a [p_id] si aún no tiene (y devuelve el que tenga). Con candado para que dos títulos que
-- llegan a la vez no se pisen; la secuencia hace que un número nunca se repita, aunque se borre una cuenta.
create or replace function public.asignar_numero_donador(p_id uuid)
returns integer language plpgsql security definer set search_path = public as $$
declare
    n integer;
begin
    if p_id is null then return null; end if;
    select numero into n from public.numeros_donador where user_id = p_id;
    if n is not null then return n; end if;
    perform pg_advisory_xact_lock(hashtext('caudal_numeros_donador'));
    select numero into n from public.numeros_donador where user_id = p_id;
    if n is not null then return n; end if;
    insert into public.numeros_donador (user_id, numero)
    values (p_id, nextval('public.numeros_donador_seq'))
    returning numero into n;
    return n;
end $$;

-- Al dar el título donador_caudal (aunque sea con fecha de fin) llega el número.
create or replace function public.titulo_numero_donador()
returns trigger language plpgsql security definer set search_path = public as $$
begin
    if new.titulo = 'donador_caudal' then
        perform public.asignar_numero_donador(new.user_id);
    end if;
    return new;
end $$;
drop trigger if exists titulo_numero_donador on public.titulos_especiales;
create trigger titulo_numero_donador after insert or update of titulo on public.titulos_especiales
    for each row execute function public.titulo_numero_donador();

-- Los donadores que ya existían, por la fecha de su título (y el usuario para desempatar). Solo reparte
-- a quien no tiene número: volver a ejecutar el archivo no cambia ninguno.
do $$
declare
    r record;
    mayor integer;
begin
    select max(numero) into mayor from public.numeros_donador;
    if mayor is not null and mayor >= (select last_value from public.numeros_donador_seq) then
        perform setval('public.numeros_donador_seq', mayor, true);
    end if;
    for r in
        select te.user_id
          from public.titulos_especiales te
         where te.titulo = 'donador_caudal'
           and not exists (select 1 from public.numeros_donador n where n.user_id = te.user_id)
         order by te.creado, te.user_id
    loop
        perform public.asignar_numero_donador(r.user_id);
    end loop;
end $$;

-- La insignia que se ve de alguien: ('fundador', null), ('donador', 12) o null si no tiene beneficios de
-- donador vigentes (la prueba no cuenta).
create or replace function public.insignia_donador_de(p_id uuid)
returns jsonb language sql stable security definer set search_path = public as $$
    select case public.tipo_premium(p_id)
        when 'fundador' then jsonb_build_object('tipo', 'fundador', 'numero', null)
        when 'donador' then jsonb_build_object('tipo', 'donador',
                               'numero', (select numero from public.numeros_donador where user_id = p_id))
        else null end;
$$;

-- ---------------------------------------------------------------- 2. columnas del perfil
alter table public.perfiles add column if not exists fondo_animado text not null default 'ninguno';
alter table public.perfiles add column if not exists fondo_animado_url text;          -- <id>/fondo_animado.gif
alter table public.perfiles add column if not exists fondo_animado_cambio timestamptz; -- cuándo se subió (caché)
alter table public.perfiles add column if not exists fuente_perfil text not null default 'predeterminada';

-- las listas cerradas (las mismas claves que app/lib/nucleo/beneficios_donador.dart)
create or replace function public.fondos_animados_validos()
returns text[] language sql immutable as $$
    select array['ninguno', 'aurora', 'particulas', 'ondas', 'estrellas', 'notas', 'prisma', 'propio']
$$;
create or replace function public.fuentes_perfil_validas()
returns text[] language sql immutable as $$
    select array['predeterminada', 'pacifico', 'lobster', 'vibes', 'kaushan', 'courgette', 'abril', 'serif',
                 'righteous', 'audiowide', 'monoton', 'shrikhand', 'pixel']
$$;

alter table public.perfiles drop constraint if exists perfil_beneficios_forma;
alter table public.perfiles add constraint perfil_beneficios_forma check (
    fondo_animado = any (public.fondos_animados_validos())
    and fuente_perfil = any (public.fuentes_perfil_validas())
    and (fondo_animado_url is null
         or fondo_animado_url in (id::text || '/fondo_animado.gif', id::text || '/fondo_animado.webp'))
);

-- ---------------------------------------------------------------- 3. el servidor manda
-- Lo desconocido se descarta (sin romper el guardado del resto del perfil): en una fila existente se
-- conserva lo de antes, en una nueva queda lo normal. Sin premium vigente nada de esto se escribe.
-- «propio» sin archivo vuelve a «ninguno». Cada vez que la app manda fondo_animado_cambio (al subir un
-- archivo nuevo), la hora la pone el servidor.
create or replace function public.perfil_beneficios_validar()
returns trigger language plpgsql security definer set search_path = public as $$
declare
    nuevo boolean := tg_op = 'INSERT';
begin
    new.fondo_animado := lower(btrim(coalesce(new.fondo_animado, 'ninguno')));
    if not (new.fondo_animado = any (public.fondos_animados_validos())) then
        new.fondo_animado := case when nuevo then 'ninguno' else old.fondo_animado end;
    end if;
    new.fuente_perfil := lower(btrim(coalesce(new.fuente_perfil, 'predeterminada')));
    if not (new.fuente_perfil = any (public.fuentes_perfil_validas())) then
        new.fuente_perfil := case when nuevo then 'predeterminada' else old.fuente_perfil end;
    end if;
    new.fondo_animado_url := nullif(btrim(coalesce(new.fondo_animado_url, '')), '');
    if new.fondo_animado_url is not null
       and new.fondo_animado_url not in (new.id::text || '/fondo_animado.gif', new.id::text || '/fondo_animado.webp') then
        new.fondo_animado_url := case when nuevo then null else old.fondo_animado_url end;
    end if;

    -- la revisión de un dueño de Caudal (rechazar un fondo) pasa aunque la persona ya no tenga beneficios
    if not public.es_premium(new.id)
       and not (coalesce(current_setting('caudal.revision_fondo', true), '') = 'si' and public.fondo_soy_dueno()) then
        if nuevo then
            new.fondo_animado := 'ninguno';
            new.fondo_animado_url := null;
            new.fondo_animado_cambio := null;
            new.fuente_perfil := 'predeterminada';
        else
            new.fondo_animado := old.fondo_animado;
            new.fondo_animado_url := old.fondo_animado_url;
            new.fondo_animado_cambio := old.fondo_animado_cambio;
            new.fuente_perfil := old.fuente_perfil;
        end if;
        return new;
    end if;

    if new.fondo_animado = 'propio' and new.fondo_animado_url is null then
        new.fondo_animado := 'ninguno';
    end if;
    if nuevo then
        if new.fondo_animado_cambio is not null then new.fondo_animado_cambio := now(); end if;
    elsif new.fondo_animado_cambio is distinct from old.fondo_animado_cambio then
        new.fondo_animado_cambio := now();
    end if;
    return new;
end $$;
drop trigger if exists perfil_beneficios_validar on public.perfiles;
create trigger perfil_beneficios_validar before insert or update on public.perfiles
    for each row execute function public.perfil_beneficios_validar();

-- El almacén: solo quien tiene beneficios sube «fondo_animado.*» a su carpeta. Es una política
-- RESTRICTIVA: se suma a las de siempre del cubo avatares (carpeta propia, 5 MB, imágenes y GIF) sin
-- reescribirlas.
drop policy if exists "fondo animado: solo donadores (subir)" on storage.objects;
create policy "fondo animado: solo donadores (subir)" on storage.objects as restrictive for insert to authenticated
    with check (bucket_id <> 'avatares' or name not like '%/fondo\_animado.%'
                or public.puede_tener_fondo(auth.uid()));
drop policy if exists "fondo animado: solo donadores (cambiar)" on storage.objects;
create policy "fondo animado: solo donadores (cambiar)" on storage.objects as restrictive for update to authenticated
    with check (bucket_id <> 'avatares' or name not like '%/fondo\_animado.%'
                or public.puede_tener_fondo(auth.uid()));

-- ---------------------------------------------------------------- 4. reportes del fondo propio
create table if not exists public.fondo_reportes (
    dueno  uuid not null references auth.users (id) on delete cascade,
    quien  uuid not null references auth.users (id) on delete cascade,
    motivo text not null default '' check (char_length(motivo) <= 200),
    creado timestamptz not null default now(),
    primary key (dueno, quien)
);
create table if not exists public.fondo_aprobado (
    dueno  uuid primary key references auth.users (id) on delete cascade,
    cambio timestamptz                 -- el archivo que se revisó y quedó bien
);
alter table public.fondo_reportes enable row level security;
alter table public.fondo_aprobado enable row level security;
revoke all on public.fondo_reportes, public.fondo_aprobado from anon, authenticated;

-- ¿Está oculto el fondo propio de [p_id]? (3 reportes de personas distintas)
create or replace function public.fondo_propio_oculto(p_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
    select (select count(*) from public.fondo_reportes where dueno = p_id) >= 3;
$$;

-- ¿Quien llama es dueño de Caudal? (igual que es_dueno_caudal de moderadores_modulos.sql, sin depender de él)
create or replace function public.fondo_soy_dueno()
returns boolean language sql stable security definer set search_path = public as $$
    select auth.uid() is not null
       and exists (select 1 from public.titulos_especiales where user_id = auth.uid() and titulo = 'fundador_caudal');
$$;

-- ¿Puede quien llama ver el perfil de [p_id]? (la misma regla que ver_perfil: yo, amigos o público y mayor)
create or replace function public.fondo_puedo_ver(p_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
    select auth.uid() is not null and (
        p_id = auth.uid()
        or (not coalesce(public.hay_bloqueo(auth.uid(), p_id), false)
            and (public.relacion_con(p_id) = 'amigo'
                 or (exists (select 1 from public.perfiles p where p.id = p_id and p.perfil_publico)
                     and public.es_mayor(p_id)))));
$$;

create or replace function public.reportar_fondo_perfil(p_usuario text, p_motivo text default '')
returns text language plpgsql security definer set search_path = public as $$
declare
    p public.perfiles;
    yo uuid := auth.uid();
begin
    if yo is null then raise exception 'Inicia sesión para reportar.'; end if;
    select * into p from public.perfiles where usuario = lower(btrim(coalesce(p_usuario, '')));
    if p.id is null or not public.fondo_puedo_ver(p.id) then raise exception 'No encontramos ese perfil.'; end if;
    if p.id = yo then raise exception 'No puedes reportar tu propio fondo.'; end if;
    if p.fondo_animado <> 'propio' or p.fondo_animado_url is null or not public.es_premium(p.id) then
        raise exception 'Ese perfil no tiene un fondo propio.';
    end if;
    if exists (select 1 from public.fondo_aprobado a where a.dueno = p.id and a.cambio is not distinct from p.fondo_animado_cambio) then
        return 'Gracias. Ese fondo ya fue revisado por el equipo de Caudal.';
    end if;
    insert into public.fondo_reportes (dueno, quien, motivo)
    values (p.id, yo, left(btrim(coalesce(p_motivo, '')), 200))
    on conflict (dueno, quien) do nothing;
    return 'Gracias por avisar. Lo revisaremos.';
end $$;

-- Para los dueños de Caudal: los fondos propios con reportes, los ocultos primero.
create or replace function public.fondos_reportados()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
    if not public.fondo_soy_dueno() then raise exception 'Solo el equipo de Caudal puede ver esto.'; end if;
    return coalesce((
        select jsonb_agg(jsonb_build_object('usuario', p.usuario, 'url', p.fondo_animado_url,
                   'cambio', p.fondo_animado_cambio, 'reportes', x.n, 'motivos', x.motivos)
                   order by x.n desc, p.usuario)
          from (select dueno, count(*)::int as n, jsonb_agg(motivo) as motivos
                  from public.fondo_reportes group by dueno) x
          join public.perfiles p on p.id = x.dueno), '[]'::jsonb);
end $$;

-- Aprobar: se borran los reportes y ese archivo ya no se puede volver a reportar.
-- Rechazar: se quita el fondo propio (vuelve a «ninguno») y se borran los reportes.
create or replace function public.revisar_fondo_perfil(p_usuario text, p_aprobar boolean)
returns boolean language plpgsql security definer set search_path = public as $$
declare
    p public.perfiles;
begin
    if not public.fondo_soy_dueno() then raise exception 'Solo el equipo de Caudal puede revisar fondos.'; end if;
    select * into p from public.perfiles where usuario = lower(btrim(coalesce(p_usuario, '')));
    if p.id is null then return false; end if;
    delete from public.fondo_reportes where dueno = p.id;
    if p_aprobar then
        insert into public.fondo_aprobado (dueno, cambio) values (p.id, p.fondo_animado_cambio)
        on conflict (dueno) do update set cambio = excluded.cambio;
    else
        perform set_config('caudal.revision_fondo', 'si', true);
        update public.perfiles set fondo_animado = 'ninguno', fondo_animado_url = null where id = p.id;
        perform set_config('caudal.revision_fondo', '', true);
        delete from public.fondo_aprobado where dueno = p.id;
    end if;
    return true;
end $$;

-- ---------------------------------------------------------------- 5. leer
-- Las insignias y fuentes de varias personas a la vez (chats, notas, «Juntos», un perfil), por usuario
-- o por id: [{"usuario", "id", "tipo": "donador"|"fundador"|null, "numero": 12|null, "fuente": clave|null}].
-- Solo salen quienes tienen algo vigente; con bloqueo, nadie. Hasta 200 por llamada.
create or replace function public.distintivos_donador(p_usuarios text[] default null, p_ids uuid[] default null)
returns jsonb language sql stable security definer set search_path = public as $$
    select coalesce(jsonb_agg(jsonb_build_object(
               'usuario', q.usuario, 'id', q.id,
               'tipo', q.insignia ->> 'tipo',
               'numero', (q.insignia ->> 'numero')::int,
               'fuente', q.fuente)), '[]'::jsonb)
    from (select p.usuario, p.id, public.insignia_donador_de(p.id) as insignia,
                 case when p.fuente_perfil <> 'predeterminada' and public.es_premium(p.id)
                      then p.fuente_perfil end as fuente
            from public.perfiles p
           where auth.uid() is not null
             and (p.usuario = any (select lower(btrim(u)) from unnest(coalesce(p_usuarios, '{}'::text[]))
                                          with ordinality as x(u, n) where n <= 200)
                  or p.id = any (select i from unnest(coalesce(p_ids, '{}'::uuid[])) with ordinality as y(i, n)
                                  where n <= 200))
             and (p.id = auth.uid() or not coalesce(public.hay_bloqueo(auth.uid(), p.id), false))) q
    where q.insignia is not null or q.fuente is not null;
$$;

-- El fondo animado del perfil de alguien: {"fondo": clave, "url": ruta|null, "cambio": fecha|null} o null
-- (sin permiso para ver el perfil, sin beneficios vigentes o sin fondo). El GIF propio oculto por reportes
-- no se le enseña a nadie más que al dueño.
create or replace function public.fondo_perfil_donador(p_usuario text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    p public.perfiles;
begin
    select * into p from public.perfiles where usuario = lower(btrim(coalesce(p_usuario, '')));
    if p.id is null or not public.fondo_puedo_ver(p.id) or not public.es_premium(p.id) then return null; end if;
    if p.fondo_animado = 'ninguno' then return null; end if;
    if p.fondo_animado = 'propio' then
        if p.fondo_animado_url is null then return null; end if;
        if p.id <> auth.uid() and public.fondo_propio_oculto(p.id) then return null; end if;
        return jsonb_build_object('fondo', 'propio', 'url', p.fondo_animado_url, 'cambio', p.fondo_animado_cambio);
    end if;
    return jsonb_build_object('fondo', p.fondo_animado, 'url', null, 'cambio', null);
end $$;

-- Lo mío, tal cual está guardado (aunque ahora no tenga beneficios), con mi número y si mi fondo propio
-- está oculto por reportes.
create or replace function public.mis_beneficios_donador()
returns jsonb language sql stable security definer set search_path = public as $$
    select jsonb_build_object(
        'tipo', public.tipo_premium(p.id),
        'numero', (select numero from public.numeros_donador where user_id = p.id),
        'fondo', p.fondo_animado,
        'url', p.fondo_animado_url,
        'cambio', p.fondo_animado_cambio,
        'fuente', p.fuente_perfil,
        'oculto', public.fondo_propio_oculto(p.id))
    from public.perfiles p
    where p.id = auth.uid();
$$;

-- ---------------------------------------------------------------- 6. permisos
revoke execute on function public.asignar_numero_donador(uuid), public.titulo_numero_donador(),
    public.insignia_donador_de(uuid), public.perfil_beneficios_validar(), public.fondo_propio_oculto(uuid),
    public.fondo_puedo_ver(uuid), public.fondo_soy_dueno() from public, anon, authenticated;
revoke execute on function public.distintivos_donador(text[], uuid[]), public.fondo_perfil_donador(text),
    public.mis_beneficios_donador(), public.reportar_fondo_perfil(text, text), public.fondos_reportados(),
    public.revisar_fondo_perfil(text, boolean) from public, anon;
grant execute on function public.distintivos_donador(text[], uuid[]), public.fondo_perfil_donador(text),
    public.mis_beneficios_donador(), public.reportar_fondo_perfil(text, text), public.fondos_reportados(),
    public.revisar_fondo_perfil(text, boolean) to authenticated;
-- las listas son públicas (las usa la restricción de la tabla)
grant execute on function public.fondos_animados_validos(), public.fuentes_perfil_validas() to anon, authenticated;
