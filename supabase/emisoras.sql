-- ================================================================ Caudal: Emisora en vivo
-- Cualquiera puede ponerse «En vivo»: lo que suena en su Caudal lo oyen, sincronizado, quienes entren
-- (como un directo de radio). Cada oyente reproduce la canción en su propia app.
--
-- Qué guarda ESTA base y qué no:
--   · La sincronía (qué suena, posición, pausa), el chat y las reacciones viajan por Supabase Realtime
--     (Broadcast + Presence), con el MISMO protocolo de «Escuchar juntos» (supabase/JUNTOS.md), en un
--     canal cuyo nombre es secreto: solo lo recibe quien pasa por emisora_entrar (que mira quién puede
--     oírla, los bloqueos y las expulsiones).
--   · Aquí queda la emisora (título, alcance, lo que suena para la lista, latido), quién escucha y la
--     moderación (expulsados y silenciados).
--
-- Reglas:
--   · Alcance: 'amigos' (solo amigos), 'seguidores' (seguidores y amigos) o 'todos'.
--   · Un MENOR de edad puede escuchar emisoras, pero la suya es siempre «Solo amigos» (se ajusta sola) y
--     nunca sale a desconocidos (también se comprueba al ver, no solo al crear).
--   · Con un bloqueo, en cualquier sentido, no se ve ni se entra.
--   · Un expulsado no vuelve a entrar en esa emisora. Un silenciado escucha pero no escribe.
--   · Una emisora por persona: empezar otra termina la anterior.
--   · Si el locutor deja de mandar su latido (cerró la app, se quedó sin internet) durante
--     90 segundos, la emisora deja de verse y se da por terminada ('inactividad').
--   · El módulo «grupos» de moderación (moderador_tiene('grupos')) puede cerrar una emisora pública
--     ('todos'); quien la tenía no puede volver a ponerse en vivo en 30 minutos.
--   · Límites: título de 1 a 60 letras, como mucho 12 emisoras nuevas por hora y persona.
--
-- RPC para la app:
--   emisora_iniciar(p_titulo, p_alcance)            → {estado, emisora_id, canal, clave, alcance, ajustado}
--   emisora_latido(p_id, p_pista, p_oyentes)         → {viva, motivo}     (solo el locutor, cada ~25 s)
--   emisora_ajustar(p_id, p_titulo, p_alcance)       → {estado, alcance, ajustado}
--   emisora_terminar(p_id)                           → {estado}
--   emisora_entrar(p_id)                             → {estado, emisora:{…}, canal, clave, mi_nombre,
--                                                        soy_locutor, silenciado, puedo_cerrar}
--   emisora_oyente_latido(p_id)                      → {viva, motivo, expulsado, silenciado, silenciados[]}
--   emisora_salir(p_id)                              → nada
--   emisora_oyentes(p_id)                            → filas (clave, nombre, usuario, foto_url, silenciado,
--                                                        entro)   (solo el locutor)
--   emisora_moderar_oyente(p_id, p_clave, p_accion)  → {estado}  ('expulsar' | 'silenciar' | 'quitar_silencio')
--   emisoras_en_vivo(p_limite)                       → filas de las emisoras que quien llama puede oír,
--                                                        primero la gente que sigue y sus amigos
--   emisora_de(p_usuario)                            → {id, titulo, oyentes} o null (anillo «EN VIVO»)
--   emisora_cerrar_moderacion(p_id, p_motivo)        → {estado}  (módulo «grupos», solo públicas)
-- Interna (sin permisos para anon ni authenticated; la usa el sistema de avisos):
--   emisoras_avisos_para(p_user) → filas (usuario, nombre, foto_url, emisora_id, titulo, empezo)
--
-- Se pega entero en el SQL Editor DESPUÉS de social.sql, perfil_social.sql, seguidores.sql y
-- moderadores_modulos.sql. Se puede ejecutar de nuevo sin romper nada. Solo AÑADE.
-- Pruebas: supabase/pruebas/emisoras.prueba.mjs.

-- ---------------------------------------------------------------- 1. tablas
create table if not exists public.emisoras (
    id               uuid primary key default gen_random_uuid(),
    locutor          uuid not null references auth.users (id) on delete cascade,
    titulo           text not null check (length(titulo) between 1 and 60),
    alcance          text not null default 'amigos' check (alcance in ('amigos', 'seguidores', 'todos')),
    canal            text not null,                       -- secreto: realtime:emisora-<canal>
    pista            jsonb check (pista is null or pg_column_size(pista) < 2000),
    oyentes          int not null default 0 check (oyentes between 0 and 100000),
    empezo           timestamptz not null default now(),
    latido           timestamptz not null default now(),
    termino          timestamptz,
    motivo_fin       text check (motivo_fin in ('locutor', 'inactividad', 'moderacion', 'nueva')),
    cerrada_por      uuid references auth.users (id) on delete set null,
    motivo_moderacion text not null default '' check (length(motivo_moderacion) <= 200)
);
create unique index if not exists emisoras_una_viva on public.emisoras (locutor) where termino is null;
create index if not exists emisoras_vivas on public.emisoras (latido desc) where termino is null;
create index if not exists emisoras_locutor on public.emisoras (locutor, empezo desc);

create table if not exists public.emisoras_oyentes (
    emisora    uuid not null references public.emisoras (id) on delete cascade,
    usuario    uuid not null references auth.users (id) on delete cascade,
    entro      timestamptz not null default now(),
    latido     timestamptz not null default now(),
    expulsado  boolean not null default false,
    silenciado boolean not null default false,
    primary key (emisora, usuario)
);
create index if not exists emisoras_oyentes_activos on public.emisoras_oyentes (emisora, latido desc);

-- Todo se lee y escribe con las funciones de abajo (sin políticas: desde la app no se toca la tabla).
alter table public.emisoras enable row level security;
alter table public.emisoras_oyentes enable row level security;
revoke all on public.emisoras, public.emisoras_oyentes from anon, authenticated;

-- ---------------------------------------------------------------- 2. ayudas internas
-- Segundos sin latido tras los que una emisora se da por terminada.
create or replace function public.emisora_espera_latido()
returns interval language sql immutable as $$ select interval '90 seconds' $$;

-- ¿Son amigos? (sin depender de quién llama: sirve también para el sistema de avisos)
create or replace function public.emisora_amigos(p_x uuid, p_y uuid)
returns boolean language sql stable security definer set search_path = public as $$
    select exists (select 1 from public.amistades
                    where estado = 'aceptada'
                      and ((de = p_x and para = p_y) or (de = p_y and para = p_x)));
$$;

-- ¿La emisora sigue en el aire?
create or replace function public.emisora_en_aire(e public.emisoras)
returns boolean language sql stable set search_path = public as $$
    select e.termino is null and e.latido > now() - public.emisora_espera_latido();
$$;

-- ¿Puede esta persona ver/oír esta emisora? (no mira si sigue en el aire)
create or replace function public.emisora_visible_para(e public.emisoras, p_user uuid)
returns boolean language sql stable security definer set search_path = public as $$
    select p_user is not null and (
        p_user = e.locutor
        or (not public.bloqueo_entre(e.locutor, p_user)
            and not exists (select 1 from public.emisoras_oyentes o
                             where o.emisora = e.id and o.usuario = p_user and o.expulsado)
            and (public.emisora_amigos(e.locutor, p_user)
                 -- lo que no es «solo amigos» exige que el locutor sea mayor de edad
                 or (public.es_mayor(e.locutor) and (
                        e.alcance = 'todos'
                        or (e.alcance = 'seguidores'
                            and exists (select 1 from public.seguidores s
                                         where s.quien = p_user and s.a = e.locutor)))))));
$$;

-- ¿Es pública de verdad? «Todos» y de un mayor de edad (la de un menor nunca lo es).
create or replace function public.emisora_publica(e public.emisoras)
returns boolean language sql stable security definer set search_path = public as $$
    select e.alcance = 'todos' and public.es_mayor(e.locutor);
$$;

-- Clave de un oyente dentro de UNA emisora: no descubre su cuenta y no sirve en otra emisora.
create or replace function public.emisora_clave(p_emisora uuid, p_user uuid)
returns text language sql immutable as $$
    select left(md5(p_emisora::text || ':' || p_user::text), 16);
$$;

-- El nombre con el que se ve a alguien en el chat de la emisora (lo ven todos los oyentes): el suyo
-- si su perfil es público de mayor de edad, o si es el locutor; si no, «Oyente XXXX».
create or replace function public.emisora_nombre_chat(p_emisora uuid, p_user uuid, p_locutor uuid)
returns text language sql stable security definer set search_path = public as $$
    select coalesce((
        select coalesce(nullif(btrim(p.nombre), ''), p.usuario)
          from public.perfiles p
         where p.id = p_user and (p_user = p_locutor or (p.perfil_publico and public.es_mayor(p.id)))),
        'Oyente ' || upper(left(public.emisora_clave(p_emisora, p_user), 4)));
$$;

-- Lo que suena, limpio: solo lo que hace falta para la lista (sin rutas de archivos del aparato).
create or replace function public.emisora_pista_limpia(c jsonb)
returns jsonb language sql immutable as $$
    select case when c is null or jsonb_typeof(c) <> 'object' or btrim(coalesce(c ->> 'titulo', '')) = '' then null
    else jsonb_build_object(
            'titulo', left(btrim(c ->> 'titulo'), 150),
            'artista', left(btrim(coalesce(c ->> 'artista', '')), 150),
            'miniatura', case when coalesce(c ->> 'miniatura', '') ~ '^https://' then left(c ->> 'miniatura', 300) else '' end,
            'video_id', case when coalesce(c ->> 'video_id', '') ~ '^[A-Za-z0-9_-]{6,20}$' then c ->> 'video_id' else '' end)
    end
$$;

-- Da por terminadas las emisoras sin latido (se llama sola desde iniciar/latido/entrar; también
-- se puede programar con pg_cron, pero no hace falta: las que no laten ya no se ven).
create or replace function public.emisoras_cerrar_inactivas()
returns int language plpgsql security definer set search_path = public as $$
declare n int;
begin
    update public.emisoras set termino = latido + public.emisora_espera_latido(), motivo_fin = 'inactividad'
     where termino is null and latido <= now() - public.emisora_espera_latido();
    get diagnostics n = row_count;
    return n;
end $$;

-- La emisora vista desde la app.
create or replace function public.emisora_json(e public.emisoras)
returns jsonb language sql stable security definer set search_path = public as $$
    select jsonb_build_object(
        'id', e.id, 'titulo', e.titulo, 'alcance', e.alcance, 'pista', e.pista,
        'oyentes', e.oyentes, 'empezo', e.empezo, 'en_aire', public.emisora_en_aire(e),
        'locutor', jsonb_build_object('usuario', p.usuario,
                                      'nombre', coalesce(nullif(btrim(p.nombre), ''), p.usuario),
                                      'foto_url', coalesce(p.foto_url, '')))
      from public.perfiles p where p.id = e.locutor;
$$;

revoke all on function public.emisora_amigos(uuid, uuid), public.emisora_visible_para(public.emisoras, uuid),
    public.emisora_nombre_chat(uuid, uuid, uuid), public.emisoras_cerrar_inactivas(),
    public.emisora_json(public.emisoras), public.emisora_clave(uuid, uuid), public.emisora_publica(public.emisoras)
    from public, anon, authenticated;

-- ---------------------------------------------------------------- 3. el locutor
create or replace function public.emisora_iniciar(p_titulo text, p_alcance text default 'amigos')
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    t text := btrim(regexp_replace(coalesce(p_titulo, ''), '\s+', ' ', 'g'));
    a text := coalesce(nullif(btrim(p_alcance), ''), 'amigos');
    ajustado boolean := false;
    e public.emisoras;
begin
    if yo is null then return jsonb_build_object('estado', 'sin_sesion'); end if;
    if t = '' then t := 'Mi emisora'; end if;
    if length(t) > 60 then return jsonb_build_object('estado', 'titulo_largo'); end if;
    if a not in ('amigos', 'seguidores', 'todos') then return jsonb_build_object('estado', 'alcance_no_valido'); end if;
    -- un menor solo emite para sus amigos
    if a <> 'amigos' and not public.es_mayor(yo) then a := 'amigos'; ajustado := true; end if;
    -- tras un cierre de moderación, media hora sin ponerse en vivo
    if exists (select 1 from public.emisoras where locutor = yo and motivo_fin = 'moderacion'
                and termino > now() - interval '30 minutes') then
        return jsonb_build_object('estado', 'moderada');
    end if;
    if (select count(*) from public.emisoras where locutor = yo and empezo > now() - interval '1 hour') >= 12 then
        return jsonb_build_object('estado', 'limite');
    end if;
    perform public.emisoras_cerrar_inactivas();
    update public.emisoras set termino = now(), motivo_fin = 'nueva' where locutor = yo and termino is null;
    insert into public.emisoras (locutor, titulo, alcance, canal)
    values (yo, t, a, replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''))
    returning * into e;
    return jsonb_build_object('estado', 'ok', 'emisora_id', e.id, 'canal', e.canal, 'alcance', e.alcance,
        'ajustado', ajustado, 'clave', public.emisora_clave(e.id, yo), 'emisora', public.emisora_json(e));
end $$;

create or replace function public.emisora_latido(p_id uuid, p_pista jsonb default null, p_oyentes int default 0)
returns jsonb language plpgsql security definer set search_path = public as $$
declare e public.emisoras;
begin
    select * into e from public.emisoras where id = p_id and locutor = auth.uid();
    if not found then return jsonb_build_object('viva', false, 'motivo', 'no_existe'); end if;
    if e.termino is not null then return jsonb_build_object('viva', false, 'motivo', e.motivo_fin); end if;
    if not public.emisora_en_aire(e) then
        perform public.emisoras_cerrar_inactivas();
        return jsonb_build_object('viva', false, 'motivo', 'inactividad');
    end if;
    update public.emisoras
       set latido = now(), pista = public.emisora_pista_limpia(p_pista),
           oyentes = least(greatest(coalesce(p_oyentes, 0), 0), 100000)
     where id = p_id;
    return jsonb_build_object('viva', true);
end $$;

create or replace function public.emisora_ajustar(p_id uuid, p_titulo text default null, p_alcance text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    e public.emisoras;
    t text := btrim(regexp_replace(coalesce(p_titulo, ''), '\s+', ' ', 'g'));
    a text := nullif(btrim(coalesce(p_alcance, '')), '');
    ajustado boolean := false;
begin
    select * into e from public.emisoras where id = p_id and locutor = auth.uid() and termino is null;
    if not found then return jsonb_build_object('estado', 'no_existe'); end if;
    if length(t) > 60 then return jsonb_build_object('estado', 'titulo_largo'); end if;
    if a is not null and a not in ('amigos', 'seguidores', 'todos') then
        return jsonb_build_object('estado', 'alcance_no_valido');
    end if;
    if a is not null and a <> 'amigos' and not public.es_mayor(e.locutor) then a := 'amigos'; ajustado := true; end if;
    update public.emisoras set titulo = coalesce(nullif(t, ''), titulo), alcance = coalesce(a, alcance)
     where id = p_id returning * into e;
    return jsonb_build_object('estado', 'ok', 'alcance', e.alcance, 'titulo', e.titulo, 'ajustado', ajustado);
end $$;

create or replace function public.emisora_terminar(p_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
    update public.emisoras set termino = now(), motivo_fin = 'locutor'
     where id = p_id and locutor = auth.uid() and termino is null;
    return jsonb_build_object('estado', 'terminada');
end $$;

-- ---------------------------------------------------------------- 4. los oyentes
create or replace function public.emisora_entrar(p_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    e public.emisoras;
    o public.emisoras_oyentes;
begin
    if yo is null then return jsonb_build_object('estado', 'sin_sesion'); end if;
    select * into e from public.emisoras where id = p_id;
    -- lo que no se puede ver se trata igual que lo que no existe (no descubre nada)
    if not found or not (public.emisora_visible_para(e, yo)
                         or (public.emisora_publica(e) and public.moderador_tiene('grupos')
                             and not public.bloqueo_entre(e.locutor, yo))) then
        if found and exists (select 1 from public.emisoras_oyentes
                              where emisora = e.id and usuario = yo and expulsado) then
            return jsonb_build_object('estado', 'expulsado');
        end if;
        return jsonb_build_object('estado', 'no_disponible');
    end if;
    if not public.emisora_en_aire(e) then
        perform public.emisoras_cerrar_inactivas();
        return jsonb_build_object('estado', 'terminada');
    end if;
    if yo <> e.locutor then
        insert into public.emisoras_oyentes (emisora, usuario) values (e.id, yo)
        on conflict (emisora, usuario) do update set latido = now()
        returning * into o;
    end if;
    return jsonb_build_object(
        'estado', 'ok', 'emisora', public.emisora_json(e), 'canal', e.canal,
        'clave', public.emisora_clave(e.id, yo),
        'clave_locutor', public.emisora_clave(e.id, e.locutor),
        'mi_nombre', public.emisora_nombre_chat(e.id, yo, e.locutor),
        'soy_locutor', yo = e.locutor,
        'silenciado', coalesce(o.silenciado, false),
        'puedo_cerrar', yo <> e.locutor and public.emisora_publica(e) and public.moderador_tiene('grupos'));
end $$;

-- Cada ~30 s: sigue en el aire, ¿me expulsaron o silenciaron?, y a quién no hay que enseñar en el chat.
create or replace function public.emisora_oyente_latido(p_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    e public.emisoras;
    o public.emisoras_oyentes;
begin
    select * into e from public.emisoras where id = p_id;
    if not found or yo is null then return jsonb_build_object('viva', false, 'motivo', 'no_existe'); end if;
    select * into o from public.emisoras_oyentes where emisora = p_id and usuario = yo;
    if o.expulsado then return jsonb_build_object('viva', false, 'motivo', 'expulsado', 'expulsado', true); end if;
    if yo <> e.locutor and not public.emisora_visible_para(e, yo)
       and not (public.emisora_publica(e) and public.moderador_tiene('grupos')) then
        return jsonb_build_object('viva', false, 'motivo', 'no_disponible');
    end if;
    if not public.emisora_en_aire(e) then
        return jsonb_build_object('viva', false, 'motivo', coalesce(e.motivo_fin, 'inactividad'));
    end if;
    if yo <> e.locutor then
        insert into public.emisoras_oyentes (emisora, usuario) values (p_id, yo)
        on conflict (emisora, usuario) do update set latido = now() returning * into o;
    end if;
    return jsonb_build_object('viva', true, 'expulsado', false, 'silenciado', coalesce(o.silenciado, false),
        'oyentes', e.oyentes,
        'silenciados', coalesce((select jsonb_agg(public.emisora_clave(p_id, x.usuario))
                                   from public.emisoras_oyentes x
                                  where x.emisora = p_id and (x.silenciado or x.expulsado)), '[]'::jsonb));
end $$;

create or replace function public.emisora_salir(p_id uuid)
returns void language sql security definer set search_path = public as $$
    -- quien no tiene ninguna marca se borra; un expulsado o silenciado se queda (para que siga valiendo)
    delete from public.emisoras_oyentes where emisora = p_id and usuario = auth.uid() and not expulsado and not silenciado;
    update public.emisoras_oyentes set latido = now() - interval '1 day' where emisora = p_id and usuario = auth.uid();
$$;

-- El locutor ve quién escucha. Nombre y foto solo de sus amigos o de perfiles públicos de mayores;
-- el resto sale como «Oyente XXXX» (puede silenciarlo o expulsarlo igual, por su clave).
create or replace function public.emisora_oyentes(p_id uuid)
returns table (clave text, nombre text, usuario text, foto_url text, silenciado boolean, entro timestamptz)
language sql stable security definer set search_path = public as $$
    select public.emisora_clave(e.id, o.usuario),
           case when ve then coalesce(nullif(btrim(p.nombre), ''), p.usuario)
                else 'Oyente ' || upper(left(public.emisora_clave(e.id, o.usuario), 4)) end,
           case when ve then p.usuario else '' end,
           case when ve then coalesce(p.foto_url, '') else '' end,
           o.silenciado, o.entro
      from public.emisoras e
      join public.emisoras_oyentes o on o.emisora = e.id
      join public.perfiles p on p.id = o.usuario
      cross join lateral (select (public.emisora_amigos(e.locutor, o.usuario)
                                  or (p.perfil_publico and public.es_mayor(p.id)))
                                 and not public.bloqueo_entre(e.locutor, o.usuario) as ve) v
     where e.id = p_id and e.locutor = auth.uid()
       and not o.expulsado and o.latido > now() - public.emisora_espera_latido()
     order by o.entro
     limit 500;
$$;

create or replace function public.emisora_moderar_oyente(p_id uuid, p_clave text, p_accion text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare n int;
begin
    if p_accion not in ('expulsar', 'silenciar', 'quitar_silencio') then
        return jsonb_build_object('estado', 'accion_no_valida');
    end if;
    if not exists (select 1 from public.emisoras where id = p_id and locutor = auth.uid()) then
        return jsonb_build_object('estado', 'no_existe');
    end if;
    update public.emisoras_oyentes o
       set expulsado = o.expulsado or p_accion = 'expulsar',
           silenciado = case p_accion when 'silenciar' then true when 'quitar_silencio' then false else o.silenciado end
     where o.emisora = p_id and public.emisora_clave(p_id, o.usuario) = p_clave;
    get diagnostics n = row_count;
    return jsonb_build_object('estado', case when n > 0 then 'ok' else 'no_esta' end);
end $$;

-- ---------------------------------------------------------------- 5. listas
create or replace function public.emisoras_en_vivo(p_limite int default 30)
returns table (id uuid, titulo text, alcance text, usuario text, nombre text, foto_url text, pista jsonb,
               oyentes int, empezo timestamptz, cercana boolean, es_mia boolean)
language sql stable security definer set search_path = public as $$
    select e.id, e.titulo, e.alcance, p.usuario, coalesce(nullif(btrim(p.nombre), ''), p.usuario),
           coalesce(p.foto_url, ''), e.pista, e.oyentes, e.empezo,
           (public.emisora_amigos(e.locutor, auth.uid())
            or exists (select 1 from public.seguidores s where s.quien = auth.uid() and s.a = e.locutor)) as cercana,
           e.locutor = auth.uid() as es_mia
      from public.emisoras e
      join public.perfiles p on p.id = e.locutor
     where e.termino is null and e.latido > now() - public.emisora_espera_latido()
       and public.emisora_visible_para(e, auth.uid())
     order by (e.locutor = auth.uid()) desc, cercana desc, e.oyentes desc, e.empezo desc
     limit least(greatest(coalesce(p_limite, 30), 1), 100);
$$;

-- Para el anillo «EN VIVO» del avatar: la emisora en el aire de esa persona, si quien mira puede oírla.
create or replace function public.emisora_de(p_usuario text)
returns jsonb language sql stable security definer set search_path = public as $$
    select jsonb_build_object('id', e.id, 'titulo', e.titulo, 'oyentes', e.oyentes)
      from public.emisoras e
      join public.perfiles p on p.id = e.locutor
     where p.usuario = lower(btrim(replace(coalesce(p_usuario, ''), '@', '')))
       and e.termino is null and e.latido > now() - public.emisora_espera_latido()
       and public.emisora_visible_para(e, auth.uid())
     limit 1;
$$;

-- ---------------------------------------------------------------- 6. moderación
create or replace function public.emisora_cerrar_moderacion(p_id uuid, p_motivo text default '')
returns jsonb language plpgsql security definer set search_path = public as $$
declare n int;
begin
    if not public.moderador_tiene('grupos') then return jsonb_build_object('estado', 'sin_permiso'); end if;
    update public.emisoras
       set termino = now(), motivo_fin = 'moderacion', cerrada_por = auth.uid(),
           motivo_moderacion = left(btrim(coalesce(p_motivo, '')), 200)
     where id = p_id and termino is null and alcance = 'todos' and public.es_mayor(locutor);
    get diagnostics n = row_count;
    return jsonb_build_object('estado', case when n > 0 then 'cerrada' else 'no_existe' end);
end $$;

-- ---------------------------------------------------------------- 7. para el sistema de avisos
-- Emisoras en el aire de gente que p_user sigue o de sus amigos, que p_user puede oír (sin bloqueos,
-- sin expulsiones, menores solo ante amigos). Solo la usa el servidor de avisos.
create or replace function public.emisoras_avisos_para(p_user uuid)
returns table (usuario text, nombre text, foto_url text, emisora_id uuid, titulo text, empezo timestamptz)
language sql stable security definer set search_path = public as $$
    select p.usuario, coalesce(nullif(btrim(p.nombre), ''), p.usuario), coalesce(p.foto_url, ''),
           e.id, e.titulo, e.empezo
      from public.emisoras e
      join public.perfiles p on p.id = e.locutor
     where p_user is not null and e.locutor <> p_user
       and e.termino is null and e.latido > now() - public.emisora_espera_latido()
       and (public.emisora_amigos(e.locutor, p_user)
            or exists (select 1 from public.seguidores s where s.quien = p_user and s.a = e.locutor))
       and public.emisora_visible_para(e, p_user)
     order by e.empezo desc;
$$;

-- ---------------------------------------------------------------- 8. permisos
revoke all on function public.emisoras_avisos_para(uuid) from public, anon, authenticated;
revoke all on function public.emisora_iniciar(text, text), public.emisora_latido(uuid, jsonb, int),
    public.emisora_ajustar(uuid, text, text), public.emisora_terminar(uuid), public.emisora_entrar(uuid),
    public.emisora_oyente_latido(uuid), public.emisora_salir(uuid), public.emisora_oyentes(uuid),
    public.emisora_moderar_oyente(uuid, text, text), public.emisoras_en_vivo(int), public.emisora_de(text),
    public.emisora_cerrar_moderacion(uuid, text)
    from public, anon;
grant execute on function public.emisora_iniciar(text, text), public.emisora_latido(uuid, jsonb, int),
    public.emisora_ajustar(uuid, text, text), public.emisora_terminar(uuid), public.emisora_entrar(uuid),
    public.emisora_oyente_latido(uuid), public.emisora_salir(uuid), public.emisora_oyentes(uuid),
    public.emisora_moderar_oyente(uuid, text, text), public.emisoras_en_vivo(int), public.emisora_de(text),
    public.emisora_cerrar_moderacion(uuid, text)
    to authenticated;
