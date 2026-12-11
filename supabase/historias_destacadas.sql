-- ================================================================ Caudal: historias destacadas (donadores)
-- Como los destacados de Instagram: quien tiene beneficios de donador guarda sus historias en
-- colecciones con nombre y portada que salen como círculos bajo el encabezado de su perfil y NO caducan.
--
-- Cómo se guardan: al destacar una historia se COPIA lo que hace falta para verla (canción, tramo,
-- texto, emoji, diseño y letra). Así historias.sql sigue igual (sus historias se borran al caducar como
-- siempre) y lo destacado no depende de que la original exista. Las etiquetas de amigos NO se copian:
-- una etiqueta de 24 h no se vuelve permanente sin que esa persona lo sepa.
--
-- Reglas:
--   · Hasta 10 colecciones por persona y 50 historias por colección. Solo historias propias.
--   · Crear, añadir, renombrar y cambiar la portada piden beneficios de donador. Quitar y borrar, no
--     (siempre se puede ordenar lo propio).
--   · Quién las ve: las mismas reglas que sus historias y su nota (perfil_social_visible): amigos y, si el
--     perfil es público y es mayor de edad, cualquiera con sesión. Nunca con bloqueo. Lo de un menor solo
--     lo ven sus amigos. Sin sesión, nada.
--   · Si deja de donar: sus destacadas quedan OCULTAS para los demás (no se borran) y vuelven solas si
--     dona de nuevo. Su dueño las sigue viendo, con el aviso de que están ocultas.
--   · Moderación: cualquiera que la vea puede reportar una historia destacada; con 3 reportes de personas
--     distintas se oculta hasta que un moderador con el módulo «revision» la revise. Una historia retirada
--     por moderación no aparece para nadie (su dueño ve cuántas tiene retiradas).
--
-- Va DESPUÉS de historias.sql, etiquetas_y_respuestas.sql, moderadores_modulos.sql y titulo_moderador.sql.
-- Se puede ejecutar de nuevo sin romper nada. Pruebas: supabase/pruebas/historias_destacadas.prueba.mjs.

-- ---------------------------------------------------------------- 1. tablas
create table if not exists public.destacadas (
    id        bigint generated always as identity primary key,
    user_id   uuid not null references auth.users (id) on delete cascade,
    nombre    text not null check (char_length(nombre) between 1 and 30),
    portada   bigint,                       -- la historia destacada que hace de portada (null = la primera)
    creado    timestamptz not null default now(),
    cambiado  timestamptz not null default now()
);
create index if not exists destacadas_usuario on public.destacadas (user_id, creado, id);

create table if not exists public.destacadas_historias (
    id          bigint generated always as identity primary key,
    destacada   bigint not null references public.destacadas (id) on delete cascade,
    user_id     uuid not null references auth.users (id) on delete cascade,
    historia    bigint not null,            -- el id de la historia original (puede que ya no exista)
    cancion     jsonb not null check (jsonb_typeof(cancion) = 'object' and pg_column_size(cancion) < 2000),
    inicio      int not null default 0 check (inicio between 0 and 600),
    texto       text not null default '' check (char_length(texto) <= 80),
    emoji       text,
    estilo      text not null default 'portada' check (char_length(estilo) <= 30),
    letra       jsonb not null default '[]'::jsonb
                check (jsonb_typeof(letra) = 'array' and pg_column_size(letra) < 3000),
    publicada   timestamptz not null,       -- cuándo se publicó la historia
    anadida     timestamptz not null default now(),
    retirada    boolean not null default false,   -- oculta por moderación (o por 3 reportes)
    revisada    boolean not null default false,   -- un moderador la dejó: ya no se oculta por reportes
    unique (destacada, historia)
);
create index if not exists destacadas_historias_coleccion on public.destacadas_historias (destacada, publicada, id);
create index if not exists destacadas_historias_usuario on public.destacadas_historias (user_id);

create table if not exists public.destacadas_reportes (
    item    bigint not null references public.destacadas_historias (id) on delete cascade,
    quien   uuid not null references auth.users (id) on delete cascade,
    motivo  text not null default '' check (char_length(motivo) <= 200),
    creado  timestamptz not null default now(),
    primary key (item, quien)
);

alter table public.destacadas           enable row level security;
alter table public.destacadas_historias enable row level security;
alter table public.destacadas_reportes  enable row level security;
revoke all on public.destacadas, public.destacadas_historias, public.destacadas_reportes from anon, authenticated;

-- ---------------------------------------------------------------- 2. ayudas internas
create or replace function public.destacadas_maximo() returns int language sql immutable as $$ select 10 $$;
create or replace function public.destacadas_maximo_historias() returns int language sql immutable as $$ select 50 $$;

-- El nombre limpio: una línea, sin espacios de más, 30 letras como mucho.
create or replace function public.destacada_nombre_limpio(p text)
returns text language sql immutable as $$
    select left(btrim(regexp_replace(coalesce(p, ''), '\s+', ' ', 'g')), 30)
$$;

-- Una historia destacada tal como la lee el visor de historias de la app (mismo formato que historia_json):
-- su `id` es el de la destacada y `historia` el de la original. No caduca (vence null).
create or replace function public.destacada_item_json(x public.destacadas_historias)
returns jsonb language sql stable security definer set search_path = public as $$
    select jsonb_build_object(
        'id', x.id, 'historia', x.historia, 'cancion', x.cancion, 'inicio', x.inicio, 'largo', 15,
        'texto', x.texto, 'emoji', x.emoji, 'estilo', x.estilo, 'letra', x.letra,
        'creado', x.publicada, 'vence', null, 'destacada', true,
        'es_mia', x.user_id = auth.uid(), 'vista', true, 'etiquetas', '[]'::jsonb)
$$;

-- Una colección: {id, nombre, portada (la historia de portada), total, historias, [retiradas]}. Sin las
-- retiradas por moderación; a su dueño le llega cuántas tiene retiradas.
create or replace function public.destacada_json(d public.destacadas)
returns jsonb language sql stable security definer set search_path = public as $$
    with vis as (
        select x.* from public.destacadas_historias x where x.destacada = d.id and not x.retirada
    )
    select jsonb_build_object(
        'id', d.id, 'nombre', d.nombre, 'creado', d.creado,
        'total', (select count(*)::int from vis),
        'portada', coalesce(
            (select public.destacada_item_json(v) from vis v where v.id = d.portada),
            (select public.destacada_item_json(v) from vis v order by v.publicada, v.id limit 1)),
        'historias', coalesce((select jsonb_agg(public.destacada_item_json(v) order by v.publicada, v.id) from vis v),
                              '[]'::jsonb))
    || case when d.user_id = auth.uid() then jsonb_build_object(
        'retiradas', (select count(*)::int from public.destacadas_historias x where x.destacada = d.id and x.retirada))
       else '{}'::jsonb end;
$$;

-- Las destacadas de una persona como las ve quien llama. Las ajenas solo si tiene beneficios y sin
-- colecciones vacías.
create or replace function public.destacadas_grupo(p_id uuid)
returns jsonb language sql stable security definer set search_path = public as $$
    select jsonb_build_object(
        'usuario', p.usuario, 'nombre', p.nombre, 'foto_url', p.foto_url, 'user_id', p.id,
        'es_mio', p.id = auth.uid(),
        'activas', public.es_premium(p.id),
        'maximo', public.destacadas_maximo(), 'maximo_historias', public.destacadas_maximo_historias(),
        'colecciones', case when p.id <> auth.uid() and not public.es_premium(p.id) then '[]'::jsonb else coalesce((
            select jsonb_agg(j order by d.creado, d.id)
              from public.destacadas d, lateral (select public.destacada_json(d) as j) z
             where d.user_id = p.id
               and (p.id = auth.uid() or (z.j ->> 'total')::int > 0)), '[]'::jsonb) end)
      from public.perfiles p where p.id = p_id;
$$;

-- La colección de quien llama (para cambiarla). Lanza si no existe o no es suya.
create or replace function public.destacada_mia(p_id bigint, p_bloquear boolean default false)
returns public.destacadas language plpgsql security definer set search_path = public as $$
declare d public.destacadas;
begin
    if p_bloquear then
        select * into d from public.destacadas where id = p_id and user_id = auth.uid() for update;
    else
        select * into d from public.destacadas where id = p_id and user_id = auth.uid();
    end if;
    if d.id is null then raise exception 'Esa destacada ya no está.'; end if;
    return d;
end $$;

create or replace function public.destacadas_pedir_donador()
returns void language plpgsql stable security definer set search_path = public as $$
begin
    if auth.uid() is null then raise exception 'Inicia sesión para usar las destacadas.'; end if;
    if not public.es_premium(auth.uid()) then
        raise exception 'Las historias destacadas son un beneficio de donador. Dona o canjea un código de prueba para usarlas.';
    end if;
end $$;

-- Copia una historia MÍA en una colección mía (sin repetir). Ayuda interna: ya se comprobó todo.
create or replace function public.destacada_copiar(p_destacada bigint, p_historia bigint)
returns void language plpgsql security definer set search_path = public as $$
declare h public.historias;
begin
    select * into h from public.historias where id = p_historia and user_id = auth.uid();
    if h.id is null then raise exception 'Esa historia ya no está (o no es tuya).'; end if;
    if exists (select 1 from public.destacadas_historias where destacada = p_destacada and historia = h.id) then
        return;
    end if;
    if (select count(*) from public.destacadas_historias where destacada = p_destacada)
       >= public.destacadas_maximo_historias() then
        raise exception 'Esta destacada ya tiene % historias. Quita alguna o crea otra.', public.destacadas_maximo_historias();
    end if;
    insert into public.destacadas_historias (destacada, user_id, historia, cancion, inicio, texto, emoji, estilo, letra, publicada)
    values (p_destacada, h.user_id, h.id, h.cancion, h.inicio, h.texto, h.emoji, h.estilo, h.letra, h.creado)
    on conflict (destacada, historia) do nothing;
    update public.destacadas set cambiado = now() where id = p_destacada;
end $$;

-- ---------------------------------------------------------------- 3. leer
-- Las destacadas de alguien: {es_mio, activas, maximo, maximo_historias, colecciones: [...]}. Null si no
-- se pueden ver (sin sesión, bloqueo, privado sin ser amigo, menor para un extraño).
create or replace function public.destacadas_de(p_usuario text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare p_id uuid;
begin
    if auth.uid() is null then return null; end if;
    select id into p_id from public.perfiles where usuario = lower(btrim(ltrim(coalesce(p_usuario, ''), '@')));
    if p_id is null or not public.perfil_social_visible(p_id) then return null; end if;
    return public.destacadas_grupo(p_id);
end $$;

-- ---------------------------------------------------------------- 4. cambiar (devuelven mis destacadas)
create or replace function public.destacadas_crear(p_nombre text, p_historia bigint default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    n text := public.destacada_nombre_limpio(p_nombre);
    d public.destacadas;
begin
    perform public.destacadas_pedir_donador();
    if n = '' then raise exception 'Ponle un nombre a tu destacada.'; end if;
    -- de una en una por persona (que dos toques seguidos no pasen el tope)
    perform pg_advisory_xact_lock(hashtext('destacadas:' || auth.uid()::text));
    if (select count(*) from public.destacadas where user_id = auth.uid()) >= public.destacadas_maximo() then
        raise exception 'Ya tienes % destacadas. Borra una para crear otra.', public.destacadas_maximo();
    end if;
    if p_historia is not null
       and not exists (select 1 from public.historias where id = p_historia and user_id = auth.uid()) then
        raise exception 'Esa historia ya no está (o no es tuya).';
    end if;
    insert into public.destacadas (user_id, nombre) values (auth.uid(), n) returning * into d;
    if p_historia is not null then perform public.destacada_copiar(d.id, p_historia); end if;
    return public.destacadas_grupo(auth.uid()) || jsonb_build_object('creada', d.id);
end $$;

create or replace function public.destacadas_renombrar(p_id bigint, p_nombre text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare n text := public.destacada_nombre_limpio(p_nombre);
begin
    perform public.destacadas_pedir_donador();
    perform public.destacada_mia(p_id, true);
    if n = '' then raise exception 'Ponle un nombre a tu destacada.'; end if;
    update public.destacadas set nombre = n, cambiado = now() where id = p_id;
    return public.destacadas_grupo(auth.uid());
end $$;

-- Elegir la portada: una historia de la colección (null = la primera).
create or replace function public.destacadas_portada(p_id bigint, p_item bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
    perform public.destacadas_pedir_donador();
    perform public.destacada_mia(p_id, true);
    if p_item is not null and not exists (
        select 1 from public.destacadas_historias where id = p_item and destacada = p_id and not retirada) then
        raise exception 'Esa historia no está en esta destacada.';
    end if;
    update public.destacadas set portada = p_item, cambiado = now() where id = p_id;
    return public.destacadas_grupo(auth.uid());
end $$;

create or replace function public.destacadas_borrar(p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
    if auth.uid() is null then raise exception 'Inicia sesión para usar las destacadas.'; end if;
    delete from public.destacadas where id = p_id and user_id = auth.uid();
    return public.destacadas_grupo(auth.uid());
end $$;

-- Añadir una historia mía (vigente o recién caducada, mientras exista) a una colección mía.
create or replace function public.destacadas_anadir(p_id bigint, p_historia bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
    perform public.destacadas_pedir_donador();
    perform public.destacada_mia(p_id, true);
    perform public.destacada_copiar(p_id, p_historia);
    return public.destacadas_grupo(auth.uid());
end $$;

-- Quitar una historia de una colección mía (p_item = id de la historia destacada).
create or replace function public.destacadas_quitar(p_id bigint, p_item bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
    if auth.uid() is null then raise exception 'Inicia sesión para usar las destacadas.'; end if;
    perform public.destacada_mia(p_id, true);
    delete from public.destacadas_historias where id = p_item and destacada = p_id;
    update public.destacadas set portada = null where id = p_id and portada = p_item;
    update public.destacadas set cambiado = now() where id = p_id;
    return public.destacadas_grupo(auth.uid());
end $$;

-- ---------------------------------------------------------------- 5. moderación
-- Reportar una historia destacada que se puede ver. Con 3 reportes de personas distintas se oculta hasta
-- que la revise un moderador. Devuelve true si quedó anotado.
create or replace function public.destacadas_reportar(p_item bigint, p_motivo text default '')
returns boolean language plpgsql security definer set search_path = public as $$
declare x public.destacadas_historias;
begin
    if auth.uid() is null then raise exception 'Inicia sesión para reportar.'; end if;
    select * into x from public.destacadas_historias where id = p_item and not retirada;
    if x.id is null or not public.perfil_social_visible(x.user_id) or not public.es_premium(x.user_id) then
        raise exception 'Esa historia ya no está.';
    end if;
    if x.user_id = auth.uid() then raise exception 'No puedes reportar tu propia historia.'; end if;
    insert into public.destacadas_reportes (item, quien, motivo)
    values (x.id, auth.uid(), left(btrim(coalesce(p_motivo, '')), 200))
    on conflict (item, quien) do nothing;
    if not x.revisada and (select count(*) from public.destacadas_reportes where item = x.id) >= 3 then
        update public.destacadas_historias set retirada = true where id = x.id;
    end if;
    return true;
end $$;

-- Lo que espera revisión (moderadores con el módulo «revision»): las ocultas por reportes y las que
-- tienen algún reporte.
create or replace function public.destacadas_reportadas()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
    if not public.moderador_tiene('revision') then raise exception 'No tienes permiso para revisar.'; end if;
    return coalesce((
        select jsonb_agg(public.destacada_item_json(x) || jsonb_build_object(
                   'usuario', p.usuario, 'retirada', x.retirada,
                   'reportes', (select count(*)::int from public.destacadas_reportes r where r.item = x.id),
                   'motivos', (select coalesce(jsonb_agg(r.motivo order by r.creado), '[]'::jsonb)
                                 from public.destacadas_reportes r where r.item = x.id and r.motivo <> ''))
                         order by x.id)
          from public.destacadas_historias x join public.perfiles p on p.id = x.user_id
         where exists (select 1 from public.destacadas_reportes r where r.item = x.id)), '[]'::jsonb);
end $$;

-- Decidir: p_retirar = true la retira (no se ve más); false la deja (se borran los reportes y ya no se
-- oculta por reportes).
create or replace function public.destacadas_moderar(p_item bigint, p_retirar boolean)
returns boolean language plpgsql security definer set search_path = public as $$
begin
    if not public.moderador_tiene('revision') then raise exception 'No tienes permiso para revisar.'; end if;
    update public.destacadas_historias
       set retirada = coalesce(p_retirar, false), revisada = not coalesce(p_retirar, false)
     where id = p_item;
    if not found then raise exception 'Esa historia ya no está.'; end if;
    delete from public.destacadas_reportes where item = p_item;
    update public.destacadas set portada = null
     where portada = p_item and coalesce(p_retirar, false);
    return true;
end $$;

-- ---------------------------------------------------------------- 6. permisos
do $$
declare f text;
begin
    foreach f in array array[
        'destacadas_de(text)', 'destacadas_crear(text, bigint)', 'destacadas_renombrar(bigint, text)',
        'destacadas_portada(bigint, bigint)', 'destacadas_borrar(bigint)', 'destacadas_anadir(bigint, bigint)',
        'destacadas_quitar(bigint, bigint)', 'destacadas_reportar(bigint, text)', 'destacadas_reportadas()',
        'destacadas_moderar(bigint, boolean)']
    loop
        execute format('revoke execute on function public.%s from public, anon', f);
        execute format('grant execute on function public.%s to authenticated', f);
    end loop;
    -- ayudas internas: nadie las llama desde la app
    foreach f in array array[
        'destacada_nombre_limpio(text)', 'destacada_item_json(public.destacadas_historias)',
        'destacada_json(public.destacadas)', 'destacadas_grupo(uuid)', 'destacada_mia(bigint, boolean)',
        'destacadas_pedir_donador()', 'destacada_copiar(bigint, bigint)']
    loop
        execute format('revoke execute on function public.%s from public, anon, authenticated', f);
    end loop;
end $$;
grant execute on function public.destacadas_maximo(), public.destacadas_maximo_historias() to authenticated;
