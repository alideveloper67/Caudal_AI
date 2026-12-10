-- ================================================================ Caudal: me gusta y respuestas a notas e historias
-- Las notas musicales y las historias dejan de reaccionarse con emojis. Ahora, como en Instagram:
--
--   · Me gusta (un corazón). Lo da quien puede ver la nota o la historia (las reglas de siempre de
--     perfil_social_visible: amigos y, si el perfil es público y es mayor de edad, cualquiera con
--     sesión; nunca con un bloqueo de por medio). Solo el dueño ve cuántos hay y quién los dio.
--   · Responder con un mensaje: llega al chat privado con el autor, con una tarjeta que cita la nota o
--     la historia («Respondió a tu nota» / «Respondió a tu historia»). Solo amigos (el chat es de amigos).
--
-- Datos de antes: las reacciones con emoji de las notas (notas_reacciones) cuentan como me gusta. Un
-- me gusta nuevo se guarda en esa misma tabla con 💖, así el conteo, «quién reaccionó», los logros y
-- los avisos de siempre (notificaciones_v2.sql) siguen funcionando igual. Las historias guardan sus me
-- gusta en una tabla nueva (historias_likes). Responder a una historia sigue siendo responder_historia
-- (historias.sql); aquí se añade responder_nota.
--
-- Avisos: un me gusta a una nota usa el aviso de reacciones que ya existe; uno a una historia manda el
-- ping «al instante» (si notificaciones_v2.sql está aplicado) y sale en novedades_dispositivo_v3, que es
-- novedades_dispositivo_v2 más los me gusta a tus historias (la v2 no se toca: las apps instaladas la
-- usan). Las respuestas llegan como mensajes de chat y avisan como cualquier mensaje.
--
-- Se pega entero en el SQL Editor de Supabase DESPUÉS de perfil_social.sql e historias.sql (y, si se
-- quieren los avisos, después de notificaciones_v2.sql). Se puede ejecutar de nuevo sin romper nada.
-- Solo AÑADE: no cambia ninguna función ni tabla que ya exista.
-- Pruebas: supabase/pruebas/likes_respuestas.prueba.mjs.

-- ---------------------------------------------------------------- 1. tablas
create table if not exists public.historias_likes (
    historia bigint not null references public.historias (id) on delete cascade,
    quien    uuid not null references auth.users (id) on delete cascade,
    creado   timestamptz not null default now(),
    primary key (historia, quien)
);
create index if not exists historias_likes_quien on public.historias_likes (quien, creado desc);

-- respuestas a notas mandadas (solo para el tope: que nadie inunde un chat)
create table if not exists public.notas_respuestas (
    id     bigint generated always as identity primary key,
    quien  uuid not null references auth.users (id) on delete cascade,
    nota   bigint not null,
    creado timestamptz not null default now()
);
create index if not exists notas_respuestas_quien on public.notas_respuestas (quien, creado desc);

-- nadie lee ni escribe estas tablas directamente: todo pasa por las funciones
alter table public.historias_likes  enable row level security;
alter table public.notas_respuestas enable row level security;
revoke all on public.historias_likes, public.notas_respuestas from anon, authenticated;

-- ---------------------------------------------------------------- 2. me gusta a una nota
-- Da (p_si) o quita el me gusta a la nota de alguien que se puede ver. Devuelve la nota como la ve
-- quien llama (nota_json): `mi_reaccion` no nula = le di me gusta. Una reacción vieja con otro emoji ya
-- cuenta como me gusta y no se cambia.
create or replace function public.me_gusta_nota(p_nota bigint, p_si boolean default true)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    n public.notas_perfil;
begin
    if yo is null then raise exception 'Inicia sesión para dar me gusta.'; end if;
    select * into n from public.notas_perfil where id = p_nota and vence > now();
    if n.id is null then raise exception 'Esa nota ya no está.'; end if;
    if n.user_id = yo then raise exception 'No puedes darle me gusta a tu propia nota.'; end if;
    if public.bloqueo_entre(yo, n.user_id) or not public.perfil_social_visible(n.user_id) then
        raise exception 'Esa nota ya no está.';
    end if;
    if coalesce(p_si, true) then
        if not exists (select 1 from public.notas_reacciones where nota = n.id and quien = yo) then
            if (select count(*) from public.notas_reacciones
                 where quien = yo and creado > now() - interval '1 hour') >= 120 then
                raise exception 'Diste muchos me gusta seguidos. Espera un rato.';
            end if;
            insert into public.notas_reacciones (nota, quien, emoji) values (n.id, yo, '💖')
            on conflict (nota, quien) do nothing;
            perform public.anotar_actividad(n.user_id, 'reaccion_nota');
        end if;
    else
        delete from public.notas_reacciones where nota = n.id and quien = yo;
    end if;
    return public.nota_json(n);
end $$;

-- ---------------------------------------------------------------- 3. me gusta a una historia
-- Lo que ve quien llama de los me gusta de una historia: {es_mia, me_gusta} y, solo a su dueño, el
-- total y quién los dio (sin bloqueados). Ayuda interna.
create or replace function public.historia_likes_json(h public.historias)
returns jsonb language sql stable security definer set search_path = public as $$
    select jsonb_build_object(
        'id', h.id,
        'es_mia', h.user_id = auth.uid(),
        'me_gusta', exists (select 1 from public.historias_likes l where l.historia = h.id and l.quien = auth.uid()))
    || case when h.user_id = auth.uid() then jsonb_build_object(
        'total', (select count(*)::int from public.historias_likes l
                   where l.historia = h.id and not public.bloqueo_entre(l.quien, h.user_id)),
        'personas', coalesce((
            select jsonb_agg(jsonb_build_object('usuario', p.usuario, 'nombre', p.nombre, 'foto_url', p.foto_url,
                                                'marco', public.marco_de(p.id), 'creado', l.creado)
                             order by l.creado desc)
              from (select * from public.historias_likes x
                     where x.historia = h.id and not public.bloqueo_entre(x.quien, h.user_id)
                     order by x.creado desc limit 200) l
              join public.perfiles p on p.id = l.quien), '[]'::jsonb))
       else '{}'::jsonb end;
$$;

-- Los me gusta de una historia vigente que se puede ver (null si no).
create or replace function public.likes_historia(p_id bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare h public.historias;
begin
    if auth.uid() is null then return null; end if;
    select * into h from public.historias where id = p_id and vence > now();
    if h.id is null then return null; end if;
    if h.user_id <> auth.uid() and (public.bloqueo_entre(auth.uid(), h.user_id) or not public.historia_visible(h)) then
        return null;
    end if;
    return public.historia_likes_json(h);
end $$;

-- Da (p_si) o quita el me gusta a la historia de otra persona.
create or replace function public.me_gusta_historia(p_id bigint, p_si boolean default true)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    h public.historias;
begin
    if yo is null then raise exception 'Inicia sesión para dar me gusta.'; end if;
    select * into h from public.historias where id = p_id and vence > now();
    if h.id is null then raise exception 'Esa historia ya no está.'; end if;
    if h.user_id = yo then raise exception 'No puedes darle me gusta a tu propia historia.'; end if;
    if public.bloqueo_entre(yo, h.user_id) or not public.historia_visible(h) then
        raise exception 'Esa historia ya no está.';
    end if;
    if coalesce(p_si, true) then
        if not exists (select 1 from public.historias_likes where historia = h.id and quien = yo) then
            if (select count(*) from public.historias_likes
                 where quien = yo and creado > now() - interval '1 hour') >= 300 then
                raise exception 'Diste muchos me gusta seguidos. Espera un rato.';
            end if;
            insert into public.historias_likes (historia, quien) values (h.id, yo) on conflict do nothing;
        end if;
    else
        delete from public.historias_likes where historia = h.id and quien = yo;
    end if;
    return public.historia_likes_json(h);
end $$;

-- ---------------------------------------------------------------- 4. responder a una nota (por el chat)
-- Como responder_historia: dos mensajes normales en el chat con el autor. Primero la tarjeta de la
-- canción de la nota (su pista lleva la clave `nota` con su texto; va una sola vez por nota) y luego el
-- texto. Solo amigos. Devuelve {chat, mensaje, tarjeta}.
create or replace function public.responder_nota(p_nota bigint, p_texto text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    n public.notas_perfil;
    t text := left(btrim(regexp_replace(replace(coalesce(p_texto, ''), E'\r', ''), E'\n{3,}', E'\n\n', 'g')), 300);
    x uuid; y uuid; ch uuid;
    m bigint;
    tarjeta bigint;
    la_pista jsonb;
begin
    if yo is null then raise exception 'Inicia sesión para responder.'; end if;
    if t = '' then raise exception 'Escribe algo para responder.'; end if;
    select * into n from public.notas_perfil where id = p_nota and vence > now();
    if n.id is null then raise exception 'Esa nota ya no está.'; end if;
    if n.user_id = yo then raise exception 'No puedes responder a tu propia nota.'; end if;
    if public.bloqueo_entre(yo, n.user_id) or not public.son_amigos(yo, n.user_id) then
        raise exception 'Solo sus amigos pueden responder a su nota.';
    end if;
    if (select count(*) from public.notas_respuestas
         where quien = yo and creado > now() - interval '1 hour') >= 30 then
        raise exception 'Respondiste muchas notas seguidas. Espera un rato.';
    end if;
    x := least(yo, n.user_id); y := greatest(yo, n.user_id);
    insert into public.chats (a, b) values (x, y) on conflict (a, b) do nothing;
    select id into ch from public.chats where a = x and b = y;
    if not exists (select 1 from public.mensajes
                    where chat = ch and autor = yo and pista -> 'nota' ->> 'id' = n.id::text) then
        la_pista := jsonb_build_object(
            'tipo', 'pista', 'clave', 'yt:' || (n.cancion ->> 'video_id'),
            'video_id', n.cancion ->> 'video_id', 'titulo', n.cancion ->> 'titulo',
            'artista', n.cancion ->> 'artista', 'miniatura', n.cancion ->> 'miniatura',
            'nota', jsonb_build_object('id', n.id, 'texto', n.texto));
        insert into public.mensajes (chat, autor, texto, pista, creado)
        values (ch, yo, '', la_pista, clock_timestamp()) returning id into tarjeta;
    end if;
    insert into public.mensajes (chat, autor, texto, creado)
    values (ch, yo, t, clock_timestamp()) returning id into m;
    insert into public.notas_respuestas (quien, nota) values (yo, n.id);
    delete from public.notas_respuestas where quien = yo and creado < now() - interval '2 days';
    return jsonb_build_object('chat', ch, 'mensaje', m, 'tarjeta', tarjeta);
end $$;

-- ---------------------------------------------------------------- 5. avisos
-- Un me gusta nuevo a una historia: ping «al instante» al dueño (si notificaciones_v2.sql está). Nunca
-- hace fallar el me gusta.
create or replace function public.aviso_like_historia_trg()
returns trigger language plpgsql security definer set search_path = public as $$
declare dueno uuid;
begin
    begin
        select user_id into dueno from public.historias where id = new.historia;
        if dueno is not null and not public.bloqueo_entre(dueno, new.quien) then
            perform public.aviso_al_instante(dueno);
        end if;
    exception when others then null;
    end;
    return null;
end $$;
drop trigger if exists aviso_like_historia on public.historias_likes;
create trigger aviso_like_historia after insert on public.historias_likes
    for each row execute function public.aviso_like_historia_trg();

-- novedades_dispositivo_v2 + `likes_historias`: los me gusta nuevos a mis historias vigentes
-- [{historia, usuario, nombre, creado}] con su cursor (`cursores.likes_historias`). La primera vez (sin
-- cursor) solo arranca el cursor. Si la v2 no está aplicada, falla (y el teléfono usa la v2).
create or replace function public.novedades_dispositivo_v3(p_token uuid, p_desde jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    r jsonb;
    yo uuid;
    d jsonb := case when jsonb_typeof(p_desde) = 'object' then p_desde else '{}'::jsonb end;
    c_lh timestamptz;
    lh jsonb := '[]'::jsonb;
begin
    r := public.novedades_dispositivo_v2(p_token, p_desde);
    if r is null then return null; end if;
    select user_id into yo from public.dispositivos_aviso where token = p_token;
    if yo is null then return r; end if;
    begin c_lh := (d ->> 'likes_historias')::timestamptz; exception when others then c_lh := null; end;
    if c_lh is not null then
        select coalesce(jsonb_agg(jsonb_build_object('historia', x.historia, 'usuario', x.usuario, 'nombre', x.nombre,
                                                     'creado', x.creado) order by x.creado desc), '[]'::jsonb),
               coalesce(max(x.creado), c_lh)
          into lh, c_lh
          from (select l.historia, p.usuario, coalesce(nullif(p.nombre, ''), p.usuario) as nombre, l.creado
                  from public.historias_likes l
                  join public.historias h on h.id = l.historia
                  join public.perfiles p on p.id = l.quien
                 where h.user_id = yo and h.vence > now() and l.creado > c_lh
                   and not public.bloqueo_entre(yo, l.quien)
                 order by l.creado desc limit 20) x;
    else
        c_lh := now();
    end if;
    return r || jsonb_build_object(
        'likes_historias', lh,
        'cursores', coalesce(r -> 'cursores', '{}'::jsonb) || jsonb_build_object('likes_historias', c_lh));
end $$;

-- ---------------------------------------------------------------- 6. permisos
do $$
declare f text;
begin
    foreach f in array array[
        'me_gusta_nota(bigint, boolean)', 'me_gusta_historia(bigint, boolean)', 'likes_historia(bigint)',
        'responder_nota(bigint, text)']
    loop
        execute format('revoke execute on function public.%s from public, anon', f);
        execute format('grant execute on function public.%s to authenticated', f);
    end loop;
    -- como la v2: el teléfono pregunta sin sesión, solo con el token del dispositivo
    execute 'revoke execute on function public.novedades_dispositivo_v3(uuid, jsonb) from public';
    execute 'grant execute on function public.novedades_dispositivo_v3(uuid, jsonb) to anon, authenticated';
    -- ayudas internas: nadie las llama desde la app
    foreach f in array array['historia_likes_json(public.historias)', 'aviso_like_historia_trg()']
    loop
        execute format('revoke execute on function public.%s from public, anon, authenticated', f);
    end loop;
end $$;
