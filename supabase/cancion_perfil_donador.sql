-- ================================================================ Beneficio de donador: canción de fondo del perfil
-- El donador elige una canción (de YouTube o de la Comunidad de Caudal; NO archivos de su teléfono, que nadie
-- más puede oír) y un tramo de hasta 30 segundos. Cuando alguien visita su perfil, suena ese fragmento suave
-- (la app lo hace con un motor aparte: no toca la cola, ni el historial, ni la notificación del visitante).
--
--   · perfiles.cancion_perfil: la canción, en el mismo formato que las historias y las notas
--       YouTube:    {"video_id", "titulo", "artista", "miniatura"}
--       Comunidad:  {"subida_id", "titulo", "artista", "miniatura"}   (solo canciones publicadas)
--   · perfiles.cancion_perfil_inicio: el segundo donde empieza el tramo (0..3600).
--   · perfiles.cancion_perfil_largo: cuántos segundos suena (5..30; lo que pase de 30 se queda en 30).
--
-- Mismo patrón que fuente_perfil (donadores_beneficios.sql): lo que no sirve se descarta sin romper el
-- guardado del resto del perfil y, sin beneficios vigentes (es_premium: donador, fundador, moderador o pase
-- de prueba), nada de esto se escribe. Lo guardado se conserva y vuelve a sonar al volver a donar.
--
-- Quién la oye: quien puede ver el perfil (la misma regla que el fondo animado: yo, mis amigos, o un perfil
-- público de alguien mayor de edad); nunca con un bloqueo de por medio, ni con el autor de la canción de la
-- Comunidad. Sin sesión, nada.
--
-- ORDEN: se pega entero en el SQL Editor DESPUÉS de esquema.sql, social.sql, premium.sql y
-- donadores_beneficios.sql (usa es_premium, fondo_puedo_ver y hay_bloqueo). Se puede ejecutar de nuevo sin
-- romper nada. Pruebas: supabase/pruebas/cancion_perfil_donador.prueba.mjs.

-- ---------------------------------------------------------------- 1. columnas
alter table public.perfiles add column if not exists cancion_perfil jsonb;
alter table public.perfiles add column if not exists cancion_perfil_inicio integer not null default 0;
alter table public.perfiles add column if not exists cancion_perfil_largo integer not null default 20;

alter table public.perfiles drop constraint if exists perfil_cancion_forma;
alter table public.perfiles add constraint perfil_cancion_forma check (
    (cancion_perfil is null
     or (jsonb_typeof(cancion_perfil) = 'object' and pg_column_size(cancion_perfil) < 2000
         and (cancion_perfil ? 'video_id' or cancion_perfil ? 'subida_id')))
    and cancion_perfil_inicio between 0 and 3600
    and cancion_perfil_largo between 5 and 30
);

-- ---------------------------------------------------------------- 2. ayudas
-- La canción limpia: solo sus claves y con tope de largo. Null si no sirve: sin video_id válido ni una
-- canción de la Comunidad publicada (las de archivos del teléfono no traen ninguna de las dos).
create or replace function public.cancion_perfil_limpia(c jsonb)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    vid text;
    sid text;
    s public.canciones_subidas;
begin
    if c is null or jsonb_typeof(c) <> 'object' then return null; end if;
    vid := btrim(coalesce(c ->> 'video_id', ''));
    if vid ~ '^[A-Za-z0-9_-]{1,32}$' then
        return jsonb_build_object(
            'video_id', vid,
            'titulo', left(btrim(coalesce(c ->> 'titulo', '')), 150),
            'artista', left(btrim(coalesce(c ->> 'artista', '')), 150),
            'miniatura', left(btrim(coalesce(c ->> 'miniatura', '')), 300));
    end if;
    sid := lower(btrim(coalesce(c ->> 'subida_id', '')));
    if sid !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then return null; end if;
    select * into s from public.canciones_subidas where id = sid::uuid and estado = 'publicada';
    if s.id is null then return null; end if;
    -- el título y el artista salen de la canción de verdad (no de lo que mande la app)
    return jsonb_build_object(
        'subida_id', s.id::text,
        'titulo', left(s.titulo, 150),
        'artista', left(s.artista, 150),
        'miniatura', '');
end $$;

-- ---------------------------------------------------------------- 3. el servidor manda
-- Una canción que no sirve se descarta (en una fila existente se conserva la de antes; en una nueva, ninguna).
-- El inicio y el largo se acomodan a su rango (el largo nunca pasa de 30 s). Sin beneficios vigentes no se
-- escribe nada de esto. Si estas tres columnas no cambian, no se mira nada más (el perfil se guarda a menudo).
create or replace function public.perfil_cancion_validar()
returns trigger language plpgsql security definer set search_path = public as $$
declare
    nuevo boolean := tg_op = 'INSERT';
    c jsonb;
    dur integer;
begin
    if not nuevo
       and new.cancion_perfil is not distinct from old.cancion_perfil
       and new.cancion_perfil_inicio is not distinct from old.cancion_perfil_inicio
       and new.cancion_perfil_largo is not distinct from old.cancion_perfil_largo then
        return new;
    end if;

    if new.cancion_perfil is not null then
        if not nuevo and new.cancion_perfil = old.cancion_perfil then
            c := old.cancion_perfil;            -- la misma de antes: no se vuelve a revisar
        else
            c := public.cancion_perfil_limpia(new.cancion_perfil);
        end if;
        new.cancion_perfil := case when c is not null then c when nuevo then null else old.cancion_perfil end;
    end if;
    new.cancion_perfil_inicio := least(greatest(coalesce(new.cancion_perfil_inicio, 0), 0), 3600);
    new.cancion_perfil_largo := least(greatest(coalesce(new.cancion_perfil_largo, 20), 5), 30);
    -- en una canción de la Comunidad, el tramo empieza dentro de la canción
    if new.cancion_perfil ? 'subida_id' then
        select duracion into dur from public.canciones_subidas where id = (new.cancion_perfil ->> 'subida_id')::uuid;
        if coalesce(dur, 0) > 0 and new.cancion_perfil_inicio > greatest(dur - 5, 0) then
            new.cancion_perfil_inicio := greatest(dur - new.cancion_perfil_largo, 0);
        end if;
    end if;

    if not public.es_premium(new.id) then
        if nuevo then
            new.cancion_perfil := null;
            new.cancion_perfil_inicio := 0;
            new.cancion_perfil_largo := 20;
        else
            new.cancion_perfil := old.cancion_perfil;
            new.cancion_perfil_inicio := old.cancion_perfil_inicio;
            new.cancion_perfil_largo := old.cancion_perfil_largo;
        end if;
    end if;
    return new;
end $$;
drop trigger if exists perfil_cancion_validar on public.perfiles;
create trigger perfil_cancion_validar before insert or update on public.perfiles
    for each row execute function public.perfil_cancion_validar();

-- ---------------------------------------------------------------- 4. leer
-- La canción del perfil de alguien: {"cancion": {...}, "inicio": s, "largo": s} o null (sin sesión, sin
-- permiso para ver el perfil, con bloqueo, sin beneficios vigentes o sin canción). Las de la Comunidad
-- llegan con lo necesario para sonar ("audio" y "portada": rutas del cubo musica, "duracion") y solo
-- mientras sigan publicadas.
create or replace function public.cancion_perfil_donador(p_usuario text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    p public.perfiles;
    s public.canciones_subidas;
    c jsonb;
    yo uuid := auth.uid();
begin
    if yo is null then return null; end if;
    select * into p from public.perfiles where usuario = lower(btrim(coalesce(p_usuario, '')));
    if p.id is null or p.cancion_perfil is null then return null; end if;
    if not public.fondo_puedo_ver(p.id) or not public.es_premium(p.id) then return null; end if;
    c := p.cancion_perfil;
    if c ? 'subida_id' then
        select * into s from public.canciones_subidas
         where id = (c ->> 'subida_id')::uuid and estado = 'publicada';
        if s.id is null then return null; end if;
        if s.user_id <> yo and coalesce(public.hay_bloqueo(yo, s.user_id), false) then return null; end if;
        c := jsonb_build_object(
            'subida_id', s.id::text,
            'titulo', s.titulo,
            'artista', s.artista,
            'miniatura', '',
            'audio', s.ruta,
            'portada', s.portada,
            'duracion', s.duracion,
            'subido_por', coalesce((select usuario from public.perfiles where id = s.user_id), ''));
    end if;
    return jsonb_build_object('cancion', c, 'inicio', p.cancion_perfil_inicio, 'largo', p.cancion_perfil_largo);
end $$;

-- Lo mío tal cual está guardado (aunque ahora no tenga beneficios) y si puedo usarlo ahora.
create or replace function public.mi_cancion_perfil()
returns jsonb language sql stable security definer set search_path = public as $$
    select jsonb_build_object('cancion', p.cancion_perfil, 'inicio', p.cancion_perfil_inicio,
                              'largo', p.cancion_perfil_largo, 'puede', public.es_premium(p.id))
      from public.perfiles p where p.id = auth.uid();
$$;

-- ---------------------------------------------------------------- 5. permisos
revoke execute on function public.cancion_perfil_limpia(jsonb), public.perfil_cancion_validar()
    from public, anon, authenticated;
revoke execute on function public.cancion_perfil_donador(text), public.mi_cancion_perfil() from public, anon;
grant execute on function public.cancion_perfil_donador(text), public.mi_cancion_perfil() to authenticated;
