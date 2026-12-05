-- ================================================================ Caudal: perfil social (para todos)
-- Lo que hace que la gente use más su perfil. Todo es para todas las cuentas (no solo donadores):
--
--   1. Notas musicales (como las notas de Instagram): una canción + un texto corto (60 letras) que
--      dura 24 horas. La ven los amigos y, si el perfil es público, cualquiera. Los amigos reaccionan
--      con un emoji. Una nota por persona: publicar otra reemplaza la anterior.
--   2. Canción de presentación: un fragmento que suena al abrir el perfil (la app decide si suena).
--      Si no hay una elegida, a quien puede ver la portada de donador se le ofrece esa canción.
--   3. Racha: días seguidos escuchando, sacada de la tabla de logros (logros.sql). Respeta «mostrar
--      mis estadísticas».
--   4. Vitrina musical: hasta 3 listas propias o canciones fijas para presumir. (La vitrina de LOGROS
--      sigue en logros.sql; esta es la de música. Una lista privada no se le enseña a nadie más.)
--   6. Visitas y «quién te escuchó»: el contador cuenta a todos; los nombres solo de amigos que no
--      activaron «Que no se vea que visité perfiles». No cuentan las visitas propias ni las repetidas
--      en menos de 6 horas.
--   7. Estado de ánimo: un emoji y un color de una paleta curada.
--   8. Mural: los amigos dejan canciones dedicadas en el perfil. El dueño borra lo que quiera y puede
--      cerrarlo; se puede reportar (con 3 reportes se oculta); respeta bloqueos y protege a menores.
--   9. Resumen semanal: lo que la app enseña como aviso («esta semana 3 personas vieron tu perfil…»).
--  10. Perfil completo: foto, descripción, nota, vitrina, canción de presentación y ánimo. Al
--      completarlo se desbloquea para siempre el «Aro Caudal» (no toca los marcos de donadores).
--  11. Cumpleaños: el perfil sabe si su dueño cumple hoy (solo lo ven él y sus amigos; nunca la fecha),
--      y lo que se deja en el mural ese día queda marcado como saludo de cumpleaños.
--
-- Se pega entero en el SQL Editor de Supabase DESPUÉS de esquema.sql, social.sql, listas.sql,
-- listas_perfil.sql, premium.sql, perfil_portada.sql, logros.sql, cumpleanos.sql y
-- perfil_publico_defecto.sql. Se puede ejecutar de nuevo sin romper nada. Solo AÑADE: no cambia
-- ninguna función que ya exista (el escritorio y las apps viejas siguen igual).
-- Las pruebas están en supabase/pruebas/perfil_social.prueba.mjs.

-- ---------------------------------------------------------------- 0. paletas curadas
-- Las mismas listas viven en la app (lib/nucleo/perfil_social.dart). Solo un punto de código por
-- emoji (sin selectores de variante), para que la comparación sea exacta en todas las plataformas.
create or replace function public.perfil_animo_emojis()
returns text[] language sql immutable as $$
    select array['😊', '😌', '🥰', '🔥', '😴', '😢', '🤩', '😎', '🥳', '🎧', '💭', '🌙', '💪', '🫶', '🤘', '🌈']
$$;

create or replace function public.perfil_animo_colores()
returns text[] language sql immutable as $$
    select array['#FF5C8A', '#FF7A45', '#FFC857', '#7CFFB2', '#22D3EE', '#4DA8FF', '#A78BFA', '#FF4DD2']
$$;

create or replace function public.nota_emojis()
returns text[] language sql immutable as $$
    select array['💖', '🔥', '😍', '😂', '😮', '😢', '🙌', '🎶']
$$;

-- ---------------------------------------------------------------- 1. columnas del perfil
alter table public.perfiles add column if not exists presentacion jsonb;              -- {video_id, titulo, artista, miniatura, inicio}
alter table public.perfiles add column if not exists animo_emoji text;
alter table public.perfiles add column if not exists animo_color text;
alter table public.perfiles add column if not exists vitrina_musica jsonb not null default '[]'::jsonb;
alter table public.perfiles add column if not exists mural_abierto boolean not null default true;
alter table public.perfiles add column if not exists ocultar_visitas boolean not null default false;
alter table public.perfiles add column if not exists usar_aro_completo boolean not null default true;
-- estas dos solo las escriben las funciones de abajo (el disparador lo impone)
alter table public.perfiles add column if not exists nota_alguna_vez boolean not null default false;
alter table public.perfiles add column if not exists perfil_completo timestamptz;

alter table public.perfiles drop constraint if exists perfil_social_forma;
alter table public.perfiles add constraint perfil_social_forma check (
    (presentacion is null or (jsonb_typeof(presentacion) = 'object' and pg_column_size(presentacion) < 2000))
    and jsonb_typeof(vitrina_musica) = 'array' and jsonb_array_length(vitrina_musica) <= 3
    and pg_column_size(vitrina_musica) < 4000
    and (animo_emoji is null or animo_emoji = any(public.perfil_animo_emojis()))
    and (animo_color is null or animo_color = any(public.perfil_animo_colores()))
);

-- ---------------------------------------------------------------- 2. ayudas internas
-- Una canción limpia: solo sus claves, con tope de largo. Null si no sirve (sin video_id válido).
create or replace function public.perfil_cancion_limpia(c jsonb)
returns jsonb language sql immutable as $$
    select case
        when c is null or jsonb_typeof(c) <> 'object'
             or btrim(coalesce(c ->> 'video_id', '')) !~ '^[A-Za-z0-9_-]{1,32}$' then null
        else jsonb_build_object(
            'video_id', btrim(c ->> 'video_id'),
            'titulo', left(btrim(coalesce(c ->> 'titulo', '')), 150),
            'artista', left(btrim(coalesce(c ->> 'artista', '')), 150),
            'miniatura', left(btrim(coalesce(c ->> 'miniatura', '')), 300))
    end
$$;

-- ¿Hay un bloqueo entre estas dos personas (en cualquier sentido)? A diferencia de hay_bloqueo, sirve
-- para mirar entre dos personas que no son quien llama (p. ej. el dueño de un mural y quien escribió).
create or replace function public.bloqueo_entre(p_x uuid, p_y uuid)
returns boolean language sql stable security definer set search_path = public as $$
    select exists (select 1 from public.bloqueos
                    where (quien = p_x and a = p_y) or (quien = p_y and a = p_x));
$$;

-- ¿Quien llama puede ver lo social de este perfil? Mismas reglas que ver_perfil: el mío, el de un
-- amigo, o un perfil público de alguien mayor de edad; nunca con bloqueo.
create or replace function public.perfil_social_visible(p_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
    select auth.uid() is not null and p_id is not null and (
        p_id = auth.uid()
        or (not public.bloqueo_entre(auth.uid(), p_id)
            and (public.son_amigos(auth.uid(), p_id)
                 or exists (select 1 from public.perfiles where id = p_id and perfil_publico
                            and public.es_mayor(id)))));
$$;

-- ¿Cumple años hoy (día de Lima)? Misma regla del 29 de febrero que cumpleanos.sql. Nunca sale la fecha.
create or replace function public.cumple_es_hoy(p_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
    with h as (select (now() at time zone 'America/Lima')::date as d)
    select coalesce((
        select (extract(month from p.fecha_nacimiento) = extract(month from h.d)
                and extract(day from p.fecha_nacimiento) = extract(day from h.d))
            or (extract(month from p.fecha_nacimiento) = 2 and extract(day from p.fecha_nacimiento) = 29
                and extract(month from h.d) = 2 and extract(day from h.d) = 28
                and not ((extract(year from h.d)::int % 4 = 0 and extract(year from h.d)::int % 100 <> 0)
                         or extract(year from h.d)::int % 400 = 0))
          from public.perfiles p, h
         where p.id = p_id and p.fecha_nacimiento is not null), false);
$$;

-- ---------------------------------------------------------------- 3. el servidor manda (disparador)
-- Limpia lo que llegue (aunque alguien escriba las columnas a mano con su sesión): la canción de
-- presentación, el ánimo y la vitrina. Las marcas «nota alguna vez» y «perfil completo» solo cambian
-- desde las funciones de este archivo.
create or replace function public.perfil_social_validar()
returns trigger language plpgsql security definer set search_path = public as $$
declare
    interno boolean := coalesce(current_setting('caudal.perfil_social_interno', true), '') = '1';
    x jsonb;
    limpia jsonb := '[]'::jsonb;
    vistos text[] := '{}';
    clave text;
    c jsonb;
    inicio int;
begin
    -- canción de presentación + segundo donde empieza (0 a 600)
    if new.presentacion is not null then
        c := public.perfil_cancion_limpia(new.presentacion);
        if c is null then
            new.presentacion := null;
        else
            inicio := case when jsonb_typeof(new.presentacion -> 'inicio') = 'number'
                           then least(greatest(floor((new.presentacion ->> 'inicio')::numeric), 0), 600)::int
                           else 0 end;
            new.presentacion := c || jsonb_build_object('inicio', inicio);
        end if;
    end if;

    -- ánimo: sin emoji no hay ánimo; un color que no es de la paleta toma el primero
    new.animo_emoji := nullif(btrim(coalesce(new.animo_emoji, '')), '');
    if new.animo_emoji is null or not (new.animo_emoji = any(public.perfil_animo_emojis())) then
        new.animo_emoji := null;
        new.animo_color := null;
    else
        new.animo_color := upper(btrim(coalesce(new.animo_color, '')));
        if not (new.animo_color = any(public.perfil_animo_colores())) then
            new.animo_color := (public.perfil_animo_colores())[1];
        end if;
    end if;

    -- vitrina: hasta 3, sin repetir; canciones con video_id o listas PROPIAS
    if new.vitrina_musica is null or jsonb_typeof(new.vitrina_musica) <> 'array' then
        new.vitrina_musica := '[]'::jsonb;
    end if;
    for x in select value from jsonb_array_elements(new.vitrina_musica) loop
        exit when jsonb_array_length(limpia) >= 3;
        continue when jsonb_typeof(x) <> 'object';
        if x ->> 'tipo' = 'lista' then
            continue when coalesce(x ->> 'id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
            continue when not exists (select 1 from public.listas l
                                       where l.id = (x ->> 'id')::uuid and l.user_id = new.id);
            clave := 'l:' || lower(x ->> 'id');
            continue when clave = any(vistos);
            limpia := limpia || jsonb_build_array(jsonb_build_object('tipo', 'lista', 'id', lower(x ->> 'id')));
        else
            c := public.perfil_cancion_limpia(x);
            continue when c is null;
            clave := 'c:' || (c ->> 'video_id');
            continue when clave = any(vistos);
            limpia := limpia || jsonb_build_array(jsonb_build_object('tipo', 'cancion') || c);
        end if;
        vistos := vistos || clave;
    end loop;
    new.vitrina_musica := limpia;

    new.mural_abierto := coalesce(new.mural_abierto, true);
    new.ocultar_visitas := coalesce(new.ocultar_visitas, false);
    new.usar_aro_completo := coalesce(new.usar_aro_completo, true);

    if not interno then
        if tg_op = 'UPDATE' then
            new.nota_alguna_vez := old.nota_alguna_vez;
            new.perfil_completo := old.perfil_completo;
        else
            new.nota_alguna_vez := false;
            new.perfil_completo := null;
        end if;
    end if;
    return new;
end $$;
drop trigger if exists perfil_social_validar on public.perfiles;
create trigger perfil_social_validar before insert or update on public.perfiles
    for each row execute function public.perfil_social_validar();

-- ---------------------------------------------------------------- 4. notas musicales
create table if not exists public.notas_perfil (
    id          bigint generated always as identity primary key,
    user_id     uuid not null references auth.users (id) on delete cascade,
    cancion     jsonb not null check (jsonb_typeof(cancion) = 'object' and pg_column_size(cancion) < 2000),
    texto       text not null default '' check (char_length(texto) <= 60),
    creado      timestamptz not null default now(),
    vence       timestamptz not null default now() + interval '24 hours',
    -- cuántas veces la cambió hoy (para que nadie la cambie cien veces al día)
    cambios_dia int not null default 1,
    dia         date not null default (now() at time zone 'America/Lima')::date
);
create unique index if not exists notas_perfil_una on public.notas_perfil (user_id);
create index if not exists notas_perfil_vence on public.notas_perfil (vence);

create table if not exists public.notas_reacciones (
    nota    bigint not null references public.notas_perfil (id) on delete cascade,
    quien   uuid not null references auth.users (id) on delete cascade,
    emoji   text not null,
    creado  timestamptz not null default now(),
    primary key (nota, quien)
);

-- Lo que pasa en el perfil (visitas, escuchas de la nota o de la presentación, reacciones): solo para
-- contarlo y para el aviso semanal. Se guardan 35 días.
create table if not exists public.actividad_perfil (
    id      bigint generated always as identity primary key,
    perfil  uuid not null references auth.users (id) on delete cascade,
    quien   uuid not null references auth.users (id) on delete cascade,
    tipo    text not null check (tipo in ('visita', 'play_nota', 'play_presentacion', 'reaccion_nota')),
    creado  timestamptz not null default now(),
    check (perfil <> quien)
);
create index if not exists actividad_perfil_perfil on public.actividad_perfil (perfil, creado desc);
create index if not exists actividad_perfil_quien on public.actividad_perfil (quien, perfil, tipo, creado desc);

-- nadie lee ni escribe estas tablas directamente: todo pasa por las funciones
alter table public.notas_perfil     enable row level security;
alter table public.notas_reacciones enable row level security;
alter table public.actividad_perfil enable row level security;
revoke all on public.notas_perfil, public.notas_reacciones, public.actividad_perfil from anon, authenticated;

-- Una nota tal como la ve quien llama. A su dueño le llegan también las reacciones con nombre.
create or replace function public.nota_json(n public.notas_perfil)
returns jsonb language sql stable security definer set search_path = public as $$
    select jsonb_build_object(
        'id', n.id, 'cancion', n.cancion, 'texto', n.texto, 'creado', n.creado, 'vence', n.vence,
        'es_mia', n.user_id = auth.uid(),
        'mi_reaccion', (select r.emoji from public.notas_reacciones r where r.nota = n.id and r.quien = auth.uid()),
        'total_reacciones', (select count(*)::int from public.notas_reacciones r
                              where r.nota = n.id and not public.bloqueo_entre(r.quien, n.user_id)),
        'reacciones', case when n.user_id = auth.uid() then coalesce((
            select jsonb_agg(jsonb_build_object('usuario', p.usuario, 'nombre', p.nombre, 'foto_url', p.foto_url,
                                                'emoji', r.emoji) order by r.creado desc)
              from public.notas_reacciones r join public.perfiles p on p.id = r.quien
             where r.nota = n.id and not public.bloqueo_entre(r.quien, n.user_id)), '[]'::jsonb)
            else '[]'::jsonb end)
$$;

-- Publicar (o reemplazar) mi nota. Devuelve la nota nueva.
create or replace function public.publicar_nota(p_cancion jsonb, p_texto text default '')
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    c jsonb := public.perfil_cancion_limpia(p_cancion);
    t text := left(btrim(regexp_replace(coalesce(p_texto, ''), '\s+', ' ', 'g')), 60);
    hoy date := (now() at time zone 'America/Lima')::date;
    vieja public.notas_perfil;
    n public.notas_perfil;
    cambios int := 1;
begin
    if yo is null then raise exception 'Inicia sesión para publicar una nota.'; end if;
    if c is null then raise exception 'Elige una canción para tu nota.'; end if;
    select * into vieja from public.notas_perfil where user_id = yo for update;
    if vieja.id is not null and vieja.dia = hoy then
        cambios := vieja.cambios_dia + 1;
        if cambios > 20 then raise exception 'Hoy ya cambiaste tu nota muchas veces. Prueba mañana.'; end if;
    end if;
    delete from public.notas_perfil where user_id = yo;   -- sus reacciones se van con ella
    insert into public.notas_perfil (user_id, cancion, texto, cambios_dia, dia)
    values (yo, c, btrim(t), cambios, hoy) returning * into n;
    perform set_config('caudal.perfil_social_interno', '1', true);
    update public.perfiles set nota_alguna_vez = true where id = yo and not nota_alguna_vez;
    perform set_config('caudal.perfil_social_interno', '', true);
    perform public.revisar_perfil_completo_de(yo);
    return public.nota_json(n);
end $$;

create or replace function public.borrar_nota()
returns void language sql security definer set search_path = public as $$
    delete from public.notas_perfil where user_id = auth.uid();
$$;

-- La nota vigente de alguien (null si no tiene o no se puede ver).
create or replace function public.nota_de(p_usuario text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    p public.perfiles;
    n public.notas_perfil;
begin
    if auth.uid() is null then return null; end if;
    select * into p from public.perfiles where usuario = lower(btrim(coalesce(p_usuario, '')));
    if p.id is null or not public.perfil_social_visible(p.id) then return null; end if;
    select * into n from public.notas_perfil where user_id = p.id and vence > now();
    if n.id is null then return null; end if;
    return public.nota_json(n);
end $$;

-- Las notas vigentes de mis amigos (y la mía primero) para la fila de burbujas.
create or replace function public.notas_amigos()
returns jsonb language sql stable security definer set search_path = public as $$
    select coalesce(jsonb_agg(x.j order by x.mia desc, x.creado desc), '[]'::jsonb) from (
        select n.user_id = auth.uid() as mia, n.creado,
               public.nota_json(n) || jsonb_build_object(
                   'usuario', p.usuario, 'nombre', p.nombre, 'foto_url', p.foto_url,
                   'user_id', p.id, 'marco', public.marco_de(p.id)) as j
          from public.notas_perfil n join public.perfiles p on p.id = n.user_id
         where auth.uid() is not null and n.vence > now()
           and (n.user_id = auth.uid()
                or (public.son_amigos(auth.uid(), n.user_id) and not public.bloqueo_entre(auth.uid(), n.user_id)))
         order by (n.user_id = auth.uid()) desc, n.creado desc
         limit 60) x;
$$;

-- Reaccionar (o quitar la reacción con un emoji vacío) a la nota de un AMIGO.
create or replace function public.reaccionar_nota(p_nota bigint, p_emoji text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    n public.notas_perfil;
    e text := nullif(btrim(coalesce(p_emoji, '')), '');
begin
    if yo is null then raise exception 'Inicia sesión para reaccionar.'; end if;
    select * into n from public.notas_perfil where id = p_nota and vence > now();
    if n.id is null then raise exception 'Esa nota ya no está.'; end if;
    if n.user_id = yo then raise exception 'No puedes reaccionar a tu propia nota.'; end if;
    if public.bloqueo_entre(yo, n.user_id) or not public.son_amigos(yo, n.user_id) then
        raise exception 'Solo los amigos pueden reaccionar a esta nota.';
    end if;
    if e is null then
        delete from public.notas_reacciones where nota = n.id and quien = yo;
    else
        if not (e = any(public.nota_emojis())) then raise exception 'Ese emoji no se puede usar.'; end if;
        insert into public.notas_reacciones (nota, quien, emoji) values (n.id, yo, e)
        on conflict (nota, quien) do update set emoji = excluded.emoji, creado = now();
        perform public.anotar_actividad(n.user_id, 'reaccion_nota');
    end if;
    return public.nota_json(n);
end $$;

-- ---------------------------------------------------------------- 5. visitas y escuchas
-- Anota algo que pasó en un perfil ajeno, sin repetir lo mismo de la misma persona en 6 horas y con
-- tope diario por persona. Devuelve true si se anotó.
create or replace function public.anotar_actividad(p_perfil uuid, p_tipo text)
returns boolean language plpgsql security definer set search_path = public as $$
declare yo uuid := auth.uid();
begin
    if yo is null or p_perfil is null or p_perfil = yo then return false; end if;
    if exists (select 1 from public.actividad_perfil
                where quien = yo and perfil = p_perfil and tipo = p_tipo and creado > now() - interval '6 hours') then
        return false;
    end if;
    if (select count(*) from public.actividad_perfil where quien = yo and creado > now() - interval '1 day') >= 400 then
        return false;
    end if;
    insert into public.actividad_perfil (perfil, quien, tipo) values (p_perfil, yo, p_tipo);
    delete from public.actividad_perfil where perfil = p_perfil and creado < now() - interval '35 days';
    return true;
end $$;

-- Al abrir el perfil de alguien. No cuenta el propio ni con bloqueo.
create or replace function public.registrar_visita_perfil(p_usuario text)
returns boolean language plpgsql security definer set search_path = public as $$
declare p_id uuid;
begin
    if auth.uid() is null then return false; end if;
    select id into p_id from public.perfiles where usuario = lower(btrim(coalesce(p_usuario, '')));
    if p_id is null or p_id = auth.uid() or public.bloqueo_entre(auth.uid(), p_id) then return false; end if;
    return public.anotar_actividad(p_id, 'visita');
end $$;

-- Al escuchar la nota ('nota') o la canción de presentación ('presentacion') de alguien.
create or replace function public.registrar_escucha_perfil(p_usuario text, p_que text)
returns boolean language plpgsql security definer set search_path = public as $$
declare p_id uuid;
begin
    if auth.uid() is null or p_que not in ('nota', 'presentacion') then return false; end if;
    select id into p_id from public.perfiles where usuario = lower(btrim(coalesce(p_usuario, '')));
    if p_id is null or p_id = auth.uid() or not public.perfil_social_visible(p_id) then return false; end if;
    return public.anotar_actividad(p_id, 'play_' || p_que);
end $$;

-- Lo que pasó en MI perfil en los últimos días: números (de todos) y nombres (solo de amigos que no
-- esconden sus visitas; las reacciones siempre llevan nombre porque son a la vista).
create or replace function public.actividad_mi_perfil(p_dias int default 7)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    desde timestamptz := now() - make_interval(days => least(greatest(coalesce(p_dias, 7), 1), 30));
begin
    if yo is null then return null; end if;
    return jsonb_build_object(
        'dias', least(greatest(coalesce(p_dias, 7), 1), 30),
        'visitas', (select count(distinct quien)::int from public.actividad_perfil
                     where perfil = yo and tipo = 'visita' and creado > desde
                       and not public.bloqueo_entre(yo, quien)),
        'escuchas', (select count(distinct quien)::int from public.actividad_perfil
                      where perfil = yo and tipo in ('play_nota', 'play_presentacion') and creado > desde
                        and not public.bloqueo_entre(yo, quien)),
        'reacciones', (select count(distinct quien)::int from public.actividad_perfil
                        where perfil = yo and tipo = 'reaccion_nota' and creado > desde
                          and not public.bloqueo_entre(yo, quien)),
        'personas', coalesce((
            select jsonb_agg(jsonb_build_object('usuario', q.usuario, 'nombre', q.nombre, 'foto_url', q.foto_url,
                                                'tipos', q.tipos, 'ultimo', q.ultimo) order by q.ultimo desc)
              from (select p.usuario, p.nombre, p.foto_url,
                           jsonb_agg(distinct a.tipo) as tipos, max(a.creado) as ultimo
                      from public.actividad_perfil a join public.perfiles p on p.id = a.quien
                     where a.perfil = yo and a.creado > desde
                       and public.son_amigos(yo, a.quien) and not public.bloqueo_entre(yo, a.quien)
                       and (a.tipo = 'reaccion_nota' or not p.ocultar_visitas)
                     group by p.id, p.usuario, p.nombre, p.foto_url
                     order by max(a.creado) desc limit 30) q), '[]'::jsonb));
end $$;

-- ---------------------------------------------------------------- 6. mural
create table if not exists public.mural_perfil (
    id         bigint generated always as identity primary key,
    perfil     uuid not null references auth.users (id) on delete cascade,
    autor      uuid not null references auth.users (id) on delete cascade,
    cancion    jsonb not null check (jsonb_typeof(cancion) = 'object' and pg_column_size(cancion) < 2000),
    mensaje    text not null default '' check (char_length(mensaje) <= 140),
    de_cumple  boolean not null default false,
    oculto     boolean not null default false,
    creado     timestamptz not null default now(),
    check (perfil <> autor)
);
create index if not exists mural_perfil_perfil on public.mural_perfil (perfil, id desc);
create index if not exists mural_perfil_autor on public.mural_perfil (autor, creado desc);

create table if not exists public.mural_reportes (
    entrada  bigint not null references public.mural_perfil (id) on delete cascade,
    quien    uuid not null references auth.users (id) on delete cascade,
    motivo   text not null default '' check (char_length(motivo) <= 300),
    creado   timestamptz not null default now(),
    primary key (entrada, quien)
);

alter table public.mural_perfil   enable row level security;
alter table public.mural_reportes enable row level security;
revoke all on public.mural_perfil, public.mural_reportes from anon, authenticated;

-- Dejar una canción dedicada en el mural de un AMIGO.
create or replace function public.dejar_en_mural(p_usuario text, p_cancion jsonb, p_mensaje text default '')
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    p public.perfiles;
    c jsonb := public.perfil_cancion_limpia(p_cancion);
    m text := left(btrim(regexp_replace(coalesce(p_mensaje, ''), '[\r\n]+', ' ', 'g')), 140);
    e public.mural_perfil;
begin
    if yo is null then raise exception 'Inicia sesión para dedicar una canción.'; end if;
    select * into p from public.perfiles where usuario = lower(btrim(coalesce(p_usuario, '')));
    if p.id is null then raise exception 'Esa persona no existe.'; end if;
    if p.id = yo then raise exception 'No puedes dejarte canciones a ti mismo.'; end if;
    if public.bloqueo_entre(yo, p.id) or not public.son_amigos(yo, p.id) then
        raise exception 'Solo sus amigos pueden dejarle canciones.';
    end if;
    if not p.mural_abierto then raise exception 'Su mural está cerrado.'; end if;
    if c is null then raise exception 'Elige una canción para dedicarle.'; end if;
    if (select count(*) from public.mural_perfil where autor = yo and perfil = p.id
         and creado > now() - interval '1 day') >= 5 then
        raise exception 'Ya le dejaste varias canciones hoy. Prueba mañana.';
    end if;
    if (select count(*) from public.mural_perfil where autor = yo and creado > now() - interval '1 day') >= 30 then
        raise exception 'Hoy ya dejaste muchas canciones. Prueba mañana.';
    end if;
    insert into public.mural_perfil (perfil, autor, cancion, mensaje, de_cumple)
    values (p.id, yo, c, m, public.cumple_es_hoy(p.id)) returning * into e;
    -- como mucho 200 por mural: se van las más viejas
    delete from public.mural_perfil where perfil = p.id
       and id not in (select id from public.mural_perfil where perfil = p.id order by id desc limit 200);
    return jsonb_build_object('id', e.id, 'de_cumple', e.de_cumple, 'creado', e.creado);
end $$;

-- El mural de alguien: {abierto, puedo_escribir, entradas: [...]}. Null si no se puede ver el perfil.
-- No salen: lo oculto por reportes, lo de alguien con bloqueo (con el dueño o con quien mira) y, para
-- quien no es el dueño, ni el autor, ni su amigo, lo que escribió un menor de edad.
create or replace function public.mural_de(p_usuario text, p_limite int default 30, p_antes bigint default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    p public.perfiles;
    propio boolean;
begin
    if yo is null then return null; end if;
    select * into p from public.perfiles where usuario = lower(btrim(coalesce(p_usuario, '')));
    if p.id is null or not public.perfil_social_visible(p.id) then return null; end if;
    propio := p.id = yo;
    return jsonb_build_object(
        'abierto', p.mural_abierto,
        'puedo_escribir', not propio and p.mural_abierto and public.son_amigos(yo, p.id),
        'cumple_hoy', case when propio or public.son_amigos(yo, p.id) then public.cumple_es_hoy(p.id) else false end,
        'entradas', case when not p.mural_abierto and not propio then '[]'::jsonb else coalesce((
            select jsonb_agg(jsonb_build_object(
                       'id', q.id, 'cancion', q.cancion, 'mensaje', q.mensaje, 'de_cumple', q.de_cumple,
                       'creado', q.creado, 'es_mia', q.autor = yo, 'puedo_borrar', propio or q.autor = yo,
                       'autor', jsonb_build_object('usuario', a.usuario, 'nombre', a.nombre,
                                                   'foto_url', a.foto_url, 'marco', public.marco_de(a.id)))
                     order by q.id desc)
              from (select * from public.mural_perfil m
                     where m.perfil = p.id and not m.oculto
                       and (p_antes is null or m.id < p_antes)
                       and not public.bloqueo_entre(m.autor, p.id)
                       and not public.bloqueo_entre(m.autor, yo)
                       and (propio or m.autor = yo or public.son_amigos(yo, m.autor) or public.es_mayor(m.autor))
                     order by m.id desc
                     limit least(greatest(coalesce(p_limite, 30), 1), 60)) q
              join public.perfiles a on a.id = q.autor), '[]'::jsonb) end);
end $$;

-- Borrar una entrada: el dueño del mural (cualquiera) o quien la escribió (la suya).
create or replace function public.borrar_de_mural(p_id bigint)
returns boolean language plpgsql security definer set search_path = public as $$
begin
    if auth.uid() is null then return false; end if;
    delete from public.mural_perfil where id = p_id and auth.uid() in (perfil, autor);
    return found;
end $$;

-- Reportar una entrada que se puede ver; con 3 reportes de personas distintas se oculta.
create or replace function public.reportar_mural(p_id bigint, p_motivo text default '')
returns void language plpgsql security definer set search_path = public as $$
declare e public.mural_perfil;
begin
    if auth.uid() is null then raise exception 'Inicia sesión para reportar.'; end if;
    select * into e from public.mural_perfil where id = p_id;
    if e.id is null or not public.perfil_social_visible(e.perfil) then raise exception 'Esa canción ya no está.'; end if;
    if e.autor = auth.uid() then raise exception 'No puedes reportar lo que escribiste tú.'; end if;
    insert into public.mural_reportes (entrada, quien, motivo)
    values (e.id, auth.uid(), left(btrim(coalesce(p_motivo, '')), 300)) on conflict do nothing;
    update public.mural_perfil set oculto = true
     where id = e.id and (select count(*) from public.mural_reportes where entrada = e.id) >= 3;
end $$;

-- ---------------------------------------------------------------- 7. perfil completo
-- Los pasos para completar el perfil (todos booleanos).
create or replace function public.perfil_pasos(p public.perfiles)
returns jsonb language sql stable security definer set search_path = public as $$
    select jsonb_build_object(
        'foto', coalesce(p.foto_url, '') <> '',
        'descripcion', btrim(coalesce(p.bio, '')) <> '',
        'nota', p.nota_alguna_vez or exists (select 1 from public.notas_perfil n where n.user_id = p.id),
        'vitrina', jsonb_array_length(coalesce(p.vitrina_musica, '[]'::jsonb)) > 0,
        'presentacion', p.presentacion is not null,
        'animo', p.animo_emoji is not null)
$$;

-- Si ya tiene todos los pasos, el «Aro Caudal» queda desbloqueado para siempre. Devuelve si lo tiene.
create or replace function public.revisar_perfil_completo_de(p_id uuid)
returns boolean language plpgsql security definer set search_path = public as $$
declare
    p public.perfiles;
    pasos jsonb;
begin
    select * into p from public.perfiles where id = p_id;
    if p.id is null then return false; end if;
    if p.perfil_completo is not null then return true; end if;
    pasos := public.perfil_pasos(p);
    if exists (select 1 from jsonb_each(pasos) where value <> 'true'::jsonb) then return false; end if;
    perform set_config('caudal.perfil_social_interno', '1', true);
    update public.perfiles set perfil_completo = now() where id = p_id and perfil_completo is null;
    perform set_config('caudal.perfil_social_interno', '', true);
    return true;
end $$;

-- Lo que llama la app (por si se completó con un cambio hecho desde «Editar perfil»).
create or replace function public.revisar_perfil_completo()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    p public.perfiles;
    tiene boolean;
begin
    if auth.uid() is null then return null; end if;
    tiene := public.revisar_perfil_completo_de(auth.uid());
    select * into p from public.perfiles where id = auth.uid();
    return jsonb_build_object('completo', tiene, 'pasos', public.perfil_pasos(p), 'desde', p.perfil_completo);
end $$;

-- ---------------------------------------------------------------- 8. guardar lo mío
-- Cambia solo las claves que lleguen en p_cambios: presentacion, animo_emoji, animo_color, vitrina,
-- mural_abierto, ocultar_visitas, usar_aro_completo. El disparador limpia lo que llegue.
create or replace function public.guardar_perfil_social(p_cambios jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    k jsonb := coalesce(p_cambios, '{}'::jsonb);
    u text;
begin
    if yo is null then raise exception 'Inicia sesión para guardar tu perfil.'; end if;
    if jsonb_typeof(k) <> 'object' or length(k::text) > 8000 then raise exception 'Datos no válidos.'; end if;
    update public.perfiles set
        presentacion = case when k ? 'presentacion' then nullif(k -> 'presentacion', 'null'::jsonb) else presentacion end,
        animo_emoji = case when k ? 'animo_emoji' then k ->> 'animo_emoji' else animo_emoji end,
        animo_color = case when k ? 'animo_color' then k ->> 'animo_color' else animo_color end,
        vitrina_musica = case when k ? 'vitrina' and jsonb_typeof(k -> 'vitrina') = 'array'
                              then k -> 'vitrina' else vitrina_musica end,
        mural_abierto = case when jsonb_typeof(k -> 'mural_abierto') = 'boolean'
                             then (k ->> 'mural_abierto')::boolean else mural_abierto end,
        ocultar_visitas = case when jsonb_typeof(k -> 'ocultar_visitas') = 'boolean'
                               then (k ->> 'ocultar_visitas')::boolean else ocultar_visitas end,
        usar_aro_completo = case when jsonb_typeof(k -> 'usar_aro_completo') = 'boolean'
                                 then (k ->> 'usar_aro_completo')::boolean else usar_aro_completo end
     where id = yo
    returning usuario into u;
    perform public.revisar_perfil_completo_de(yo);
    return public.perfil_social(u);
end $$;

-- ---------------------------------------------------------------- 9. leer todo junto
-- Racha en curso: días seguidos que terminan hoy o ayer (día de Lima; se acepta «mañana» por los
-- teléfonos con otra hora). Sale de los días guardados por logros.sql.
create or replace function public.racha_en_curso(p_dias text[])
returns int language plpgsql stable as $$
declare
    hoy date := (now() at time zone 'America/Lima')::date;
    d date;
    n int := 0;
    dias date[];
begin
    select coalesce(array_agg(distinct x::date), '{}') into dias
      from unnest(coalesce(p_dias, '{}')) x where x ~ '^\d{4}-\d{2}-\d{2}$';
    if (hoy + 1) = any(dias) then d := hoy + 1;
    elsif hoy = any(dias) then d := hoy;
    elsif (hoy - 1) = any(dias) then d := hoy - 1;
    else return 0;
    end if;
    while d = any(dias) and n < 1000 loop
        n := n + 1;
        d := d - 1;
    end loop;
    return n;
end $$;

-- Todo lo social de un perfil en una sola llamada. Null si no se puede ver (sin sesión, bloqueo,
-- privado sin ser amigo). En el propio llegan además los pasos y los ajustes.
create or replace function public.perfil_social(p_usuario text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    p public.perfiles;
    l public.logros;
    n public.notas_perfil;
    propio boolean;
    amigo boolean;
    pres jsonb;
    vit jsonb := '[]'::jsonb;
    x jsonb;
    li public.listas;
    racha jsonb := null;
    res jsonb;
begin
    if yo is null then return null; end if;
    select * into p from public.perfiles where usuario = lower(btrim(coalesce(p_usuario, '')));
    if p.id is null or not public.perfil_social_visible(p.id) then return null; end if;
    propio := p.id = yo;
    amigo := not propio and public.son_amigos(yo, p.id);

    select * into n from public.notas_perfil where user_id = p.id and vence > now();

    pres := p.presentacion;
    -- sin presentación elegida, quien puede ver la portada de donador oye esa canción
    if pres is null and (propio or amigo) and public.es_premium(p.id) and p.portada_cancion is not null then
        pres := public.perfil_cancion_limpia(p.portada_cancion);
        if pres is not null then pres := pres || jsonb_build_object('inicio', 0, 'de_portada', true); end if;
    end if;

    if propio or p.mostrar_top then
        select * into l from public.logros where user_id = p.id;
        if l.user_id is not null then
            racha := jsonb_build_object(
                'actual', public.racha_en_curso(l.dias),
                'record', greatest(coalesce((l.contadores ->> 'racha_max')::int, 0), public.racha_en_curso(l.dias)));
        end if;
    end if;

    for x in select value from jsonb_array_elements(coalesce(p.vitrina_musica, '[]'::jsonb)) loop
        if x ->> 'tipo' = 'lista' then
            select * into li from public.listas where id = (x ->> 'id')::uuid and user_id = p.id;
            continue when li.id is null or (not propio and not li.publica);
            vit := vit || jsonb_build_array(jsonb_build_object(
                'tipo', 'lista', 'id', li.id, 'nombre', li.nombre, 'publica', li.publica,
                'total', (select count(*)::int from public.lista_items i where i.lista_id = li.id),
                'miniatura', coalesce((select coalesce(i.datos ->> 'miniatura', i.datos ->> 'portada', '')
                                         from public.lista_items i where i.lista_id = li.id
                                        order by i.orden, i.agregada limit 1), '')));
        else
            vit := vit || jsonb_build_array(x);
        end if;
    end loop;

    res := jsonb_build_object(
        'es_mio', propio,
        'nota', case when n.id is null then null else public.nota_json(n) end,
        'presentacion', pres,
        'racha', racha,
        'animo', case when p.animo_emoji is null then null
                      else jsonb_build_object('emoji', p.animo_emoji, 'color', p.animo_color) end,
        'vitrina', vit,
        'mural_abierto', p.mural_abierto,
        'puedo_escribir_mural', amigo and p.mural_abierto,
        'cumple_hoy', case when propio or amigo then public.cumple_es_hoy(p.id) else false end,
        'completo', p.perfil_completo is not null,
        'aro', p.perfil_completo is not null and p.usar_aro_completo);
    if propio then
        res := res || jsonb_build_object(
            'pasos', public.perfil_pasos(p),
            'ocultar_visitas', p.ocultar_visitas,
            'usar_aro_completo', p.usar_aro_completo);
    end if;
    return res;
end $$;

-- ---------------------------------------------------------------- 10. permisos
do $$
declare f text;
begin
    foreach f in array array[
        'publicar_nota(jsonb, text)', 'borrar_nota()', 'nota_de(text)', 'notas_amigos()',
        'reaccionar_nota(bigint, text)', 'registrar_visita_perfil(text)', 'registrar_escucha_perfil(text, text)',
        'actividad_mi_perfil(int)', 'dejar_en_mural(text, jsonb, text)', 'mural_de(text, int, bigint)',
        'borrar_de_mural(bigint)', 'reportar_mural(bigint, text)', 'revisar_perfil_completo()',
        'guardar_perfil_social(jsonb)', 'perfil_social(text)']
    loop
        execute format('revoke execute on function public.%s from public, anon', f);
        execute format('grant execute on function public.%s to authenticated', f);
    end loop;
    -- ayudas internas: nadie las llama desde la app
    foreach f in array array[
        'perfil_social_validar()', 'bloqueo_entre(uuid, uuid)', 'perfil_social_visible(uuid)',
        'cumple_es_hoy(uuid)', 'nota_json(public.notas_perfil)', 'anotar_actividad(uuid, text)',
        'perfil_pasos(public.perfiles)', 'revisar_perfil_completo_de(uuid)', 'racha_en_curso(text[])',
        'perfil_cancion_limpia(jsonb)']
    loop
        execute format('revoke execute on function public.%s from public, anon, authenticated', f);
    end loop;
end $$;
