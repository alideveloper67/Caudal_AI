-- ================================================================ Caudal: historias musicales (24 h)
-- Como las historias de Instagram, pero musicales. Una historia = una canción del buscador + el
-- segundo donde empieza su fragmento (suenan 15 s) + la letra de ese tramo (para animarla sobre la
-- carátula) + un texto y un emoji opcionales + un estilo de colores.
--
-- NO se sube ningún video: aquí solo se guardan esos datos y cada app la reproduce en vivo (el audio
-- del fragmento y la letra animada). Así no se gasta almacenamiento.
--
-- Reglas (las mismas de las notas de perfil_social.sql):
--   · La ven sus amigos y, si el perfil es público y es mayor de edad, cualquiera con sesión. Nunca
--     con un bloqueo de por medio. Lo de un menor solo lo ven sus amigos.
--   · Varias al día: como mucho 10 activas a la vez y 20 publicadas por día (día de Lima).
--   · Caducan a las 24 horas. Su dueño las puede borrar antes.
--   · «Visto por»: el dueño ve cuántas personas la vieron y los NOMBRES solo de sus amigos que no
--     activaron «Que no se vea que visité perfiles» (ocultar_visitas de perfil_social.sql).
--   · Responder con un emoji o un mensaje: solo amigos; la respuesta llega por el chat de siempre
--     (la tarjeta de la canción, con la clave `historia` dentro de su pista, y el texto).
--
-- Se pega entero en el SQL Editor de Supabase DESPUÉS de perfil_social.sql (y de todo lo que ese
-- archivo pide antes: esquema.sql, social.sql, listas.sql, listas_perfil.sql, premium.sql,
-- perfil_portada.sql, logros.sql, cumpleanos.sql y perfil_publico_defecto.sql). Se puede ejecutar de
-- nuevo sin romper nada. Solo AÑADE: no cambia ninguna función ni tabla que ya exista.
-- Las pruebas están en supabase/pruebas/historias.prueba.mjs.

-- ---------------------------------------------------------------- 0. listas curadas
-- Las mismas listas viven en la app (lib/nucleo/historias.dart) y en el escritorio (historias.py).
create or replace function public.historia_emojis()
returns text[] language sql immutable as $$
    select array['💖', '🔥', '😍', '😂', '😮', '😢', '🙌', '🎶', '✨', '🌙', '🥳', '💫', '🎧', '💜', '😎', '🌈']
$$;

create or replace function public.historia_estilos()
returns text[] language sql immutable as $$
    select array['portada', 'aurora', 'atardecer', 'sakura', 'oceano', 'bosque', 'medianoche']
$$;

-- ---------------------------------------------------------------- 1. tablas
create table if not exists public.historias (
    id       bigint generated always as identity primary key,
    user_id  uuid not null references auth.users (id) on delete cascade,
    cancion  jsonb not null check (jsonb_typeof(cancion) = 'object' and pg_column_size(cancion) < 2000),
    inicio   int not null default 0 check (inicio between 0 and 600),
    texto    text not null default '' check (char_length(texto) <= 80),
    emoji    text check (emoji is null or emoji = any(public.historia_emojis())),
    estilo   text not null default 'portada' check (estilo = any(public.historia_estilos())),
    -- la letra del tramo: [[ms desde el inicio del fragmento, línea], ...] (como mucho 12 líneas)
    letra    jsonb not null default '[]'::jsonb
             check (jsonb_typeof(letra) = 'array' and jsonb_array_length(letra) <= 12 and pg_column_size(letra) < 3000),
    creado   timestamptz not null default now(),
    vence    timestamptz not null default now() + interval '24 hours'
);
create index if not exists historias_usuario on public.historias (user_id, vence desc);
create index if not exists historias_vence on public.historias (vence);

create table if not exists public.historias_vistas (
    historia bigint not null references public.historias (id) on delete cascade,
    quien    uuid not null references auth.users (id) on delete cascade,
    creado   timestamptz not null default now(),
    primary key (historia, quien)
);
create index if not exists historias_vistas_quien on public.historias_vistas (quien);

-- cuántas publicó cada persona cada día (para el tope diario, aunque las borre)
create table if not exists public.historias_dia (
    user_id     uuid not null references auth.users (id) on delete cascade,
    dia         date not null,
    publicadas  int not null default 0,
    primary key (user_id, dia)
);

-- respuestas mandadas (solo para el tope: que nadie inunde un chat respondiendo historias)
create table if not exists public.historias_respuestas (
    id        bigint generated always as identity primary key,
    quien     uuid not null references auth.users (id) on delete cascade,
    historia  bigint not null,
    creado    timestamptz not null default now()
);
create index if not exists historias_respuestas_quien on public.historias_respuestas (quien, creado desc);

-- nadie lee ni escribe estas tablas directamente: todo pasa por las funciones
alter table public.historias            enable row level security;
alter table public.historias_vistas     enable row level security;
alter table public.historias_dia        enable row level security;
alter table public.historias_respuestas enable row level security;
revoke all on public.historias, public.historias_vistas, public.historias_dia, public.historias_respuestas
    from anon, authenticated;

-- ---------------------------------------------------------------- 2. ayudas internas
-- La letra del tramo limpia: hasta 12 líneas [ms, texto], ms entre 0 y 15 000, texto de una línea
-- (120 letras como mucho), sin líneas vacías y en orden.
create or replace function public.historia_letra_limpia(l jsonb)
returns jsonb language plpgsql immutable as $$
declare
    x jsonb;
    ms int;
    t text;
    res jsonb := '[]'::jsonb;
begin
    if l is null or jsonb_typeof(l) <> 'array' then return '[]'::jsonb; end if;
    for x in select value from jsonb_array_elements(l) limit 40 loop
        exit when jsonb_array_length(res) >= 12;
        continue when jsonb_typeof(x) <> 'array' or jsonb_array_length(x) < 2;
        continue when jsonb_typeof(x -> 0) <> 'number' or jsonb_typeof(x -> 1) <> 'string';
        ms := least(greatest(floor((x ->> 0)::numeric), 0), 15000)::int;
        t := left(btrim(regexp_replace(x ->> 1, '\s+', ' ', 'g')), 120);
        continue when t = '';
        res := res || jsonb_build_array(jsonb_build_array(ms, t));
    end loop;
    return coalesce((select jsonb_agg(e order by (e ->> 0)::int, o)
                       from jsonb_array_elements(res) with ordinality as q(e, o)), '[]'::jsonb);
end $$;

-- ¿Quien llama puede ver las historias de esta persona? Las mismas reglas que lo social del perfil.
create or replace function public.historia_visible(h public.historias)
returns boolean language sql stable security definer set search_path = public as $$
    select h.id is not null and h.vence > now() and public.perfil_social_visible(h.user_id);
$$;

-- Una historia tal como la ve quien llama. A su dueño le llega además cuántos la vieron.
create or replace function public.historia_json(h public.historias)
returns jsonb language sql stable security definer set search_path = public as $$
    select jsonb_build_object(
        'id', h.id, 'cancion', h.cancion, 'inicio', h.inicio, 'largo', 15, 'texto', h.texto,
        'emoji', h.emoji, 'estilo', h.estilo, 'letra', h.letra, 'creado', h.creado, 'vence', h.vence,
        'es_mia', h.user_id = auth.uid(),
        'vista', h.user_id = auth.uid()
                 or exists (select 1 from public.historias_vistas v where v.historia = h.id and v.quien = auth.uid()))
    || case when h.user_id = auth.uid() then jsonb_build_object(
        'vistas', (select count(*)::int from public.historias_vistas v
                    where v.historia = h.id and not public.bloqueo_entre(v.quien, h.user_id)))
       else '{}'::jsonb end;
$$;

-- El grupo de historias vigentes de una persona (en orden de publicación) con sus datos para la fila.
create or replace function public.historias_grupo(p_id uuid)
returns jsonb language sql stable security definer set search_path = public as $$
    select jsonb_build_object(
        'usuario', p.usuario, 'nombre', p.nombre, 'foto_url', p.foto_url, 'user_id', p.id,
        'marco', public.marco_de(p.id), 'es_mio', p.id = auth.uid(),
        'total', (select count(*)::int from public.historias h where h.user_id = p.id and h.vence > now()),
        'sin_ver', case when p.id = auth.uid() then 0 else (
            select count(*)::int from public.historias h
             where h.user_id = p.id and h.vence > now()
               and not exists (select 1 from public.historias_vistas v where v.historia = h.id and v.quien = auth.uid())) end,
        'ultima', (select max(h.creado) from public.historias h where h.user_id = p.id and h.vence > now()),
        'historias', coalesce((select jsonb_agg(public.historia_json(h) order by h.creado, h.id)
                                 from public.historias h where h.user_id = p.id and h.vence > now()), '[]'::jsonb))
      from public.perfiles p where p.id = p_id;
$$;

-- ---------------------------------------------------------------- 3. publicar y borrar
create or replace function public.publicar_historia(
    p_cancion jsonb, p_inicio int default 0, p_texto text default '', p_emoji text default null,
    p_estilo text default 'portada', p_letra jsonb default '[]'::jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    c jsonb := public.perfil_cancion_limpia(p_cancion);
    t text := left(btrim(regexp_replace(coalesce(p_texto, ''), '\s+', ' ', 'g')), 80);
    e text := nullif(btrim(coalesce(p_emoji, '')), '');
    est text := lower(btrim(coalesce(p_estilo, '')));
    hoy date := (now() at time zone 'America/Lima')::date;
    hechas int;
    h public.historias;
begin
    if yo is null then raise exception 'Inicia sesión para publicar una historia.'; end if;
    if c is null then raise exception 'Elige una canción para tu historia.'; end if;
    -- lo caducado se va (lo mío ya, lo de todos pasado un día)
    delete from public.historias where user_id = yo and vence <= now();
    delete from public.historias where vence < now() - interval '1 day';
    if (select count(*) from public.historias where user_id = yo and vence > now()) >= 10 then
        raise exception 'Ya tienes 10 historias activas. Borra una o espera a que alguna caduque.';
    end if;
    select publicadas into hechas from public.historias_dia where user_id = yo and dia = hoy for update;
    if coalesce(hechas, 0) >= 20 then
        raise exception 'Hoy ya publicaste muchas historias. Prueba mañana.';
    end if;
    if e is not null and not (e = any(public.historia_emojis())) then e := null; end if;
    if not (est = any(public.historia_estilos())) then est := 'portada'; end if;
    insert into public.historias (user_id, cancion, inicio, texto, emoji, estilo, letra)
    values (yo, c, least(greatest(coalesce(p_inicio, 0), 0), 600), t, e, est, public.historia_letra_limpia(p_letra))
    returning * into h;
    insert into public.historias_dia (user_id, dia, publicadas) values (yo, hoy, 1)
    on conflict (user_id, dia) do update set publicadas = public.historias_dia.publicadas + 1;
    delete from public.historias_dia where user_id = yo and dia < hoy - 2;
    return public.historia_json(h);
end $$;

create or replace function public.borrar_historia(p_id bigint)
returns boolean language plpgsql security definer set search_path = public as $$
begin
    if auth.uid() is null then return false; end if;
    delete from public.historias where id = p_id and user_id = auth.uid();
    return found;
end $$;

-- ---------------------------------------------------------------- 4. leer
-- Las historias vigentes de alguien: {es_mio, total, sin_ver, historias: [...]}. Null si no se pueden
-- ver (sin sesión, bloqueo, privado sin ser amigo, menor para un extraño). Sin historias: total 0.
create or replace function public.historias_de(p_usuario text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare p_id uuid;
begin
    if auth.uid() is null then return null; end if;
    select id into p_id from public.perfiles where usuario = lower(btrim(coalesce(p_usuario, '')));
    if p_id is null or not public.perfil_social_visible(p_id) then return null; end if;
    return public.historias_grupo(p_id);
end $$;

-- La fila de historias: las mías primero y después las de mis AMIGOS (nunca con bloqueo), con lo que
-- falta por ver delante y lo más reciente antes.
create or replace function public.historias_amigos()
returns jsonb language sql stable security definer set search_path = public as $$
    select coalesce(jsonb_agg(public.historias_grupo(x.user_id)
                              order by x.mio desc, x.sin_ver desc, x.ultima desc), '[]'::jsonb)
      from (select h.user_id, h.user_id = auth.uid() as mio, max(h.creado) as ultima,
                   bool_or(h.user_id <> auth.uid() and not exists (
                       select 1 from public.historias_vistas v where v.historia = h.id and v.quien = auth.uid())) as sin_ver
              from public.historias h
             where auth.uid() is not null and h.vence > now()
               and (h.user_id = auth.uid()
                    or (public.son_amigos(auth.uid(), h.user_id) and not public.bloqueo_entre(auth.uid(), h.user_id)))
             group by h.user_id
             order by (h.user_id = auth.uid()) desc, max(h.creado) desc
             limit 60) x;
$$;

-- ---------------------------------------------------------------- 5. visto por
-- Al abrir una historia ajena que se puede ver. Devuelve true si quedó anotada.
create or replace function public.ver_historia(p_id bigint)
returns boolean language plpgsql security definer set search_path = public as $$
declare h public.historias;
begin
    if auth.uid() is null then return false; end if;
    select * into h from public.historias where id = p_id;
    if h.id is null or h.user_id = auth.uid() or not public.historia_visible(h) then return false; end if;
    insert into public.historias_vistas (historia, quien) values (h.id, auth.uid()) on conflict do nothing;
    return true;
end $$;

-- Quién vio MI historia: {total, personas: [...], sin_nombre}. Cuenta a todos (menos con bloqueo); con
-- nombre solo salen amigos que no esconden sus visitas. Null si no es mía.
create or replace function public.vistas_historia(p_id bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    h public.historias;
    total int;
    personas jsonb;
begin
    if auth.uid() is null then return null; end if;
    select * into h from public.historias where id = p_id and user_id = auth.uid();
    if h.id is null then return null; end if;
    select count(*)::int into total from public.historias_vistas v
     where v.historia = h.id and not public.bloqueo_entre(v.quien, h.user_id);
    select coalesce(jsonb_agg(jsonb_build_object('usuario', p.usuario, 'nombre', p.nombre, 'foto_url', p.foto_url,
                                                 'marco', public.marco_de(p.id), 'creado', v.creado)
                              order by v.creado desc), '[]'::jsonb)
      into personas
      from public.historias_vistas v join public.perfiles p on p.id = v.quien
     where v.historia = h.id and not public.bloqueo_entre(v.quien, h.user_id)
       and public.son_amigos(h.user_id, v.quien) and not p.ocultar_visitas;
    return jsonb_build_object('total', total, 'personas', personas,
                              'sin_nombre', greatest(total - jsonb_array_length(personas), 0));
end $$;

-- ---------------------------------------------------------------- 6. responder (por el chat)
-- Responder a la historia de un AMIGO con un emoji o un mensaje. Llega por el chat de siempre como dos
-- mensajes normales: la tarjeta de la canción de la historia (su pista lleva la clave `historia`; va
-- una sola vez por historia) y el texto. Así se lee bien incluso en apps que no conocen las historias.
-- Devuelve {chat, mensaje (el del texto), tarjeta (el de la canción, o null si ya estaba)}.
create or replace function public.responder_historia(p_id bigint, p_texto text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    h public.historias;
    t text := left(btrim(regexp_replace(replace(coalesce(p_texto, ''), E'\r', ''), E'\n{3,}', E'\n\n', 'g')), 300);
    x uuid; y uuid; ch uuid;
    m bigint;
    tarjeta bigint;
    la_pista jsonb;
begin
    if yo is null then raise exception 'Inicia sesión para responder.'; end if;
    if t = '' then raise exception 'Escribe algo o elige un emoji.'; end if;
    select * into h from public.historias where id = p_id and vence > now();
    if h.id is null then raise exception 'Esa historia ya no está.'; end if;
    if h.user_id = yo then raise exception 'No puedes responder a tu propia historia.'; end if;
    if public.bloqueo_entre(yo, h.user_id) or not public.son_amigos(yo, h.user_id) then
        raise exception 'Solo sus amigos pueden responder a sus historias.';
    end if;
    if (select count(*) from public.historias_respuestas
         where quien = yo and creado > now() - interval '1 hour') >= 30 then
        raise exception 'Respondiste muchas historias seguidas. Espera un rato.';
    end if;
    x := least(yo, h.user_id); y := greatest(yo, h.user_id);
    insert into public.chats (a, b) values (x, y) on conflict (a, b) do nothing;
    select id into ch from public.chats where a = x and b = y;
    -- con la hora del reloj (no la de la transacción): si el chat se acaba de abrir, los mensajes
    -- quedan después de su «leído» y le salen como nuevos a quien los recibe
    if not exists (select 1 from public.mensajes
                    where chat = ch and autor = yo and pista -> 'historia' ->> 'id' = h.id::text) then
        la_pista := jsonb_build_object(
            'tipo', 'pista', 'clave', 'yt:' || (h.cancion ->> 'video_id'),
            'video_id', h.cancion ->> 'video_id', 'titulo', h.cancion ->> 'titulo',
            'artista', h.cancion ->> 'artista', 'miniatura', h.cancion ->> 'miniatura',
            'historia', jsonb_build_object('id', h.id, 'inicio', h.inicio, 'texto', h.texto, 'emoji', h.emoji,
                                           'estilo', h.estilo));
        insert into public.mensajes (chat, autor, texto, pista, creado)
        values (ch, yo, '', la_pista, clock_timestamp()) returning id into tarjeta;
    end if;
    insert into public.mensajes (chat, autor, texto, creado)
    values (ch, yo, t, clock_timestamp()) returning id into m;
    insert into public.historias_respuestas (quien, historia) values (yo, h.id);
    delete from public.historias_respuestas where quien = yo and creado < now() - interval '2 days';
    return jsonb_build_object('chat', ch, 'mensaje', m, 'tarjeta', tarjeta);
end $$;

-- ---------------------------------------------------------------- 7. permisos
do $$
declare f text;
begin
    foreach f in array array[
        'publicar_historia(jsonb, int, text, text, text, jsonb)', 'borrar_historia(bigint)',
        'historias_de(text)', 'historias_amigos()', 'ver_historia(bigint)', 'vistas_historia(bigint)',
        'responder_historia(bigint, text)']
    loop
        execute format('revoke execute on function public.%s from public, anon', f);
        execute format('grant execute on function public.%s to authenticated', f);
    end loop;
    -- ayudas internas: nadie las llama desde la app
    foreach f in array array[
        'historia_letra_limpia(jsonb)', 'historia_visible(public.historias)', 'historia_json(public.historias)',
        'historias_grupo(uuid)']
    loop
        execute format('revoke execute on function public.%s from public, anon, authenticated', f);
    end loop;
end $$;
