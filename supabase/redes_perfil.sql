-- ================================================================ Caudal: redes sociales en el perfil
-- Cualquier persona (pensado para artistas y DJs) deja sus redes en el perfil: Instagram, TikTok, X
-- (Twitter), Facebook, YouTube, Spotify, SoundCloud y su web. Se ven como íconos en el perfil público.
--
--   · Se acepta «@usuario», «usuario» o el enlace pegado (con o sin https, m., www., parámetros como
--     ?igsh=…) y se GUARDA SOLO el enlace normalizado de la red (instagram.com/u, tiktok.com/@u, x.com/u
--     —también acepta twitter.com—, facebook.com/u o profile.php?id=, youtube.com/@u o /channel/…,
--     open.spotify.com/artist/… o /user/…, soundcloud.com/u). La web: solo https o http con un dominio
--     válido (nada de javascript:, data:, IPs, puertos ni usuario:clave@).
--   · Una red de cada tipo, como mucho 8 enlaces. Lo que no corresponde a la red se rechaza con un mensaje
--     claro en español (guardar_redes_perfil). Si alguien escribe la columna a mano con su sesión, el
--     disparador la limpia: lo que no valga se descarta, nunca se guarda tal cual.
--   · Privacidad: redes_perfil(usuario) devuelve las redes solo a quien puede ver el perfil (las mismas
--     reglas que ver_perfil / perfil_social: el mío, el de un amigo, o un perfil público de un mayor de
--     edad; nunca con bloqueo). Los menores nunca tienen perfil público: sus redes solo las ven sus amigos.
--
-- La MISMA normalización vive en la app (app/lib/nucleo/redes_perfil.dart) y en el escritorio
-- (escritorio/descargador/perfil_social.py solo las muestra). Si se cambia una regla, cambiar las dos;
-- los casos de prueba son los mismos (supabase/pruebas/redes_perfil.prueba.mjs y app/test/redes_perfil_test.dart).
--
-- No reemplaza ver_perfil ni perfil_social (las redefinen premium.sql y perfil_v2.sql, y volver a pegar una
-- copia vieja borraría claves nuevas): las redes se piden aparte con redes_perfil(text).
--
-- ORDEN: se pega DESPUÉS de esquema.sql, social.sql, perfil_social.sql (usa perfil_social_visible y
-- bloqueo_entre) y perfil_publico_defecto.sql. Se puede ejecutar de nuevo sin romper nada. Solo AÑADE.
-- Pruebas: supabase/pruebas/redes_perfil.prueba.mjs.

-- ---------------------------------------------------------------- 1. la columna
alter table public.perfiles add column if not exists redes jsonb not null default '[]'::jsonb;

-- Las redes, en el orden en que se muestran.
create or replace function public.redes_lista()
returns text[] language sql immutable set search_path = public as $$
    select array['instagram', 'tiktok', 'x', 'facebook', 'youtube', 'spotify', 'soundcloud', 'web']::text[];
$$;

-- ---------------------------------------------------------------- 2. normalizar un enlace
-- Devuelve el enlace limpio, null si el valor está vacío, o lanza un error con un mensaje para la persona.
create or replace function public.red_normalizar(p_red text, p_valor text)
returns text language plpgsql immutable set search_path = public as $$
declare
    red text := lower(btrim(coalesce(p_red, '')));
    v text := btrim(coalesce(p_valor, ''));
    nombre text;
    ejemplo text;
    hosts text[];      -- dominios de la red que llevan a un perfil
    familia text;      -- otros dominios de la misma red (enlaces cortos, de videos...)
    reservadas text[]; -- rutas que no son perfiles
    es_url boolean;
    esquema text;
    resto text;
    host text;
    ruta text := '';
    consulta text := '';
    segs text[] := '{}';
    u text;
    m text[];
    perfil_msg text;
begin
    nombre := case red when 'instagram' then 'Instagram' when 'tiktok' then 'TikTok' when 'x' then 'X (Twitter)'
                       when 'facebook' then 'Facebook' when 'youtube' then 'YouTube' when 'spotify' then 'Spotify'
                       when 'soundcloud' then 'SoundCloud' when 'web' then 'tu web' end;
    if nombre is null then raise exception 'Esa red no está en la lista.'; end if;
    if v = '' then return null; end if;
    if length(v) > 300 then raise exception 'El enlace de % es demasiado largo.', nombre; end if;
    if v ~ '[[:space:][:cntrl:]<>"''`\\{}|^]' then
        raise exception 'El enlace de % tiene espacios o caracteres que no van.', nombre;
    end if;

    -- ------------------------------------------------------------ la web
    if red = 'web' then
        m := regexp_match(v, '^([A-Za-z][A-Za-z0-9+.-]*)://(.*)$');
        if m is not null then
            esquema := lower(m[1]);
            resto := m[2];
        elsif v ~* '^(javascript|data|vbscript|file|mailto|tel|blob|about|intent|content):' then
            raise exception 'Tu web debe empezar con https:// o http://.';
        else
            esquema := 'https';
            resto := v;
        end if;
        if esquema not in ('http', 'https') then raise exception 'Tu web debe empezar con https:// o http://.'; end if;
        m := regexp_match(resto, '^([^/?#]*)(.*)$');
        host := lower(m[1]);
        ruta := m[2];
        if host ~ '[@:]' then raise exception 'Escribe solo la dirección de tu web (por ejemplo https://tumusica.com).'; end if;
        host := regexp_replace(host, '\.$', '');
        if length(host) > 253
           or host !~ '^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+([a-z]{2,63}|xn--[a-z0-9-]{1,59})$' then
            raise exception 'Esa web no parece una dirección válida (por ejemplo https://tumusica.com).';
        end if;
        ruta := regexp_replace(ruta, '#.*$', '');
        if ruta !~ '^[-A-Za-z0-9._~:/?@!$&()*+,;=%]*$' then
            raise exception 'El enlace de tu web tiene caracteres que no van.';
        end if;
        if ruta = '/' then ruta := ''; end if;
        return esquema || '://' || host || ruta;
    end if;

    -- ------------------------------------------------------------ las redes
    case red
        when 'instagram' then
            hosts := array['instagram.com', 'instagr.am']; familia := 'instagram\.com|instagr\.am';
            ejemplo := 'instagram.com/tu_usuario';
            reservadas := array['p', 'reel', 'reels', 'stories', 'explore', 'accounts', 'direct', 'tv', 's', 'about', 'legal'];
        when 'tiktok' then
            hosts := array['tiktok.com']; familia := 'tiktok\.com';
            ejemplo := 'tiktok.com/@tu_usuario';
            reservadas := '{}';
        when 'x' then
            hosts := array['x.com', 'twitter.com']; familia := 'x\.com|twitter\.com|t\.co';
            ejemplo := 'x.com/tu_usuario';
            reservadas := array['home', 'i', 'intent', 'share', 'search', 'explore', 'hashtag', 'settings',
                                'messages', 'notifications', 'compose', 'login', 'signup', 'tos', 'privacy'];
        when 'facebook' then
            hosts := array['facebook.com', 'fb.com']; familia := 'facebook\.com|fb\.com|fb\.me|fb\.watch';
            ejemplo := 'facebook.com/tu_usuario';
            reservadas := array['groups', 'events', 'watch', 'share', 'sharer', 'sharer.php', 'photo.php', 'photo',
                                'photos', 'story.php', 'permalink.php', 'login', 'login.php', 'marketplace', 'reel',
                                'reels', 'gaming', 'pages', 'hashtag', 'home.php', 'friends', 'search', 'help', 'stories'];
        when 'youtube' then
            hosts := array['youtube.com', 'music.youtube.com']; familia := 'youtube\.com|youtu\.be';
            ejemplo := 'youtube.com/@tu_canal';
            reservadas := '{}';
        when 'spotify' then
            hosts := array['open.spotify.com', 'play.spotify.com']; familia := 'spotify\.com|spotify\.link';
            ejemplo := 'open.spotify.com/artist/…';
            reservadas := '{}';
        else -- soundcloud
            hosts := array['soundcloud.com']; familia := 'soundcloud\.com|snd\.sc';
            ejemplo := 'soundcloud.com/tu_usuario';
            reservadas := array['discover', 'search', 'stream', 'upload', 'you', 'settings', 'charts', 'pages',
                                'terms-of-use', 'messages', 'notifications', 'feed', 'signin', 'people', 'tags'];
    end case;
    perfil_msg := format('Pega el enlace de tu perfil de %s (por ejemplo %s) o escribe tu @usuario.', nombre, ejemplo);

    -- Spotify también da enlaces «spotify:artist:…»
    if red = 'spotify' then
        m := regexp_match(v, '^spotify:(artist|user):([A-Za-z0-9._-]{1,64})$', 'i');
        if m is not null then
            v := 'https://open.spotify.com/' || lower(m[1]) || '/' || m[2];
        end if;
    end if;

    -- ¿Es un enlace o un usuario? Con @ delante, siempre usuario.
    es_url := left(v, 1) <> '@' and (
        v ~* '^[a-z][a-z0-9+.-]*:' or position('/' in v) > 0
        or lower(split_part(split_part(v, '?', 1), '#', 1)) ~ ('(^|\.)(' || familia || ')$')
        or lower(split_part(split_part(v, '?', 1), '#', 1)) ~ '\.com$');
    if es_url then
        m := regexp_match(v, '^([A-Za-z][A-Za-z0-9+.-]*)://(.*)$');
        if m is not null then
            if lower(m[1]) not in ('http', 'https') then raise exception '%', perfil_msg; end if;
            resto := m[2];
        elsif v ~* '^[a-z][a-z0-9+.-]*:' and v !~* '^[a-z0-9.-]+:[0-9]' then
            raise exception '%', perfil_msg;
        else
            resto := v;
        end if;
        m := regexp_match(resto, '^([^/?#]*)([^?#]*)(\?[^#]*)?');
        host := lower(regexp_replace(m[1], '\.$', ''));
        ruta := coalesce(m[2], '');
        consulta := coalesce(substr(m[3], 2), '');
        host := regexp_replace(host, '^(www\.|m\.|mobile\.|web\.)', '');
        if not (host ~ ('(^|\.)(' || familia || ')$')) then
            raise exception 'Ese enlace no es de %. %', nombre, perfil_msg;
        end if;
        if not (host = any(hosts)) then raise exception '%', perfil_msg; end if;
        select coalesce(array_agg(s order by o), '{}') into segs
          from unnest(string_to_array(ruta, '/')) with ordinality as t(s, o) where s <> '';
        if coalesce(array_length(segs, 1), 0) = 0 then raise exception '%', perfil_msg; end if;
    else
        u := regexp_replace(v, '^@', '');
        if u = '' then raise exception '%', perfil_msg; end if;
        if position('@' in u) > 0 or position('/' in u) > 0 or position('?' in u) > 0 then
            raise exception '%', perfil_msg;
        end if;
    end if;

    if red = 'instagram' then
        if es_url then
            if lower(segs[1]) = any(reservadas) then raise exception '%', perfil_msg; end if;
            u := segs[1];
        end if;
        if u !~ '^[A-Za-z0-9._]{1,30}$' then
            raise exception 'Ese usuario de Instagram no vale: solo letras, números, puntos y guiones bajos (hasta 30).';
        end if;
        return 'https://www.instagram.com/' || lower(u);

    elsif red = 'tiktok' then
        if es_url then
            if left(segs[1], 1) <> '@' then raise exception '%', perfil_msg; end if;
            u := substr(segs[1], 2);
        end if;
        if u !~ '^[A-Za-z0-9._]{2,24}$' then
            raise exception 'Ese usuario de TikTok no vale: solo letras, números, puntos y guiones bajos (de 2 a 24).';
        end if;
        return 'https://www.tiktok.com/@' || lower(u);

    elsif red = 'x' then
        if es_url then
            if lower(segs[1]) = any(reservadas) then raise exception '%', perfil_msg; end if;
            u := segs[1];
        end if;
        if u !~ '^[A-Za-z0-9_]{1,15}$' then
            raise exception 'Ese usuario de X no vale: solo letras, números y guiones bajos (hasta 15).';
        end if;
        return 'https://x.com/' || lower(u);

    elsif red = 'facebook' then
        if es_url then
            if lower(segs[1]) = 'profile.php' then
                m := regexp_match(consulta, '(^|&)id=([0-9]{5,20})(&|$)');
                if m is null then raise exception '%', perfil_msg; end if;
                return 'https://www.facebook.com/profile.php?id=' || m[2];
            end if;
            if lower(segs[1]) = 'people' and coalesce(array_length(segs, 1), 0) >= 3 and segs[3] ~ '^[0-9]{5,20}$' then
                return 'https://www.facebook.com/profile.php?id=' || segs[3];
            end if;
            if lower(segs[1]) = any(reservadas) then raise exception '%', perfil_msg; end if;
            u := segs[1];
        elsif u ~ '^[0-9]{5,20}$' then
            return 'https://www.facebook.com/profile.php?id=' || u;
        end if;
        if u !~ '^[A-Za-z0-9.-]{5,50}$' then
            raise exception 'Ese usuario de Facebook no vale: solo letras, números y puntos (al menos 5).';
        end if;
        return 'https://www.facebook.com/' || lower(u);

    elsif red = 'youtube' then
        if es_url then
            if left(segs[1], 1) = '@' then
                u := substr(segs[1], 2);
            elsif lower(segs[1]) = 'channel' and coalesce(array_length(segs, 1), 0) >= 2
                  and segs[2] ~ '^UC[A-Za-z0-9_-]{22}$' then
                return 'https://www.youtube.com/channel/' || segs[2];
            elsif lower(segs[1]) in ('c', 'user') and coalesce(array_length(segs, 1), 0) >= 2
                  and segs[2] ~ '^[A-Za-z0-9._-]{1,100}$' then
                return 'https://www.youtube.com/' || lower(segs[1]) || '/' || segs[2];
            else
                raise exception 'Pega el enlace de tu canal de YouTube (por ejemplo youtube.com/@tu_canal), no el de un video.';
            end if;
        elsif u ~ '^UC[A-Za-z0-9_-]{22}$' then
            return 'https://www.youtube.com/channel/' || u;
        end if;
        if u !~ '^[A-Za-z0-9._-]{3,30}$' then
            raise exception 'Ese canal de YouTube no vale: solo letras, números, puntos, guiones (de 3 a 30).';
        end if;
        return 'https://www.youtube.com/@' || lower(u);

    elsif red = 'spotify' then
        if es_url then
            if segs[1] ~* '^intl-[a-z]{2}(-[a-z]{2})?$' then segs := segs[2:]; end if;
            if coalesce(array_length(segs, 1), 0) >= 2 then
                if lower(segs[1]) = 'artist' and segs[2] ~ '^[A-Za-z0-9]{22}$' then
                    return 'https://open.spotify.com/artist/' || segs[2];
                elsif lower(segs[1]) = 'user' and segs[2] ~ '^[A-Za-z0-9._-]{1,64}$' then
                    return 'https://open.spotify.com/user/' || segs[2];
                end if;
            end if;
            raise exception 'Pega el enlace de tu perfil de artista o de usuario de Spotify (open.spotify.com/artist/… o /user/…), no el de una canción o lista.';
        elsif u ~ '^[A-Za-z0-9]{22}$' then
            return 'https://open.spotify.com/artist/' || u;
        elsif u ~ '^[A-Za-z0-9._-]{1,64}$' then
            return 'https://open.spotify.com/user/' || u;
        end if;
        raise exception 'Ese usuario de Spotify no vale. Mejor pega el enlace de tu perfil (open.spotify.com/artist/…).';

    else -- soundcloud
        if es_url then
            if lower(segs[1]) = any(reservadas) then raise exception '%', perfil_msg; end if;
            u := segs[1];
        end if;
        if u !~ '^[A-Za-z0-9_-]{3,25}$' then
            raise exception 'Ese usuario de SoundCloud no vale: solo letras, números, guiones y guiones bajos (de 3 a 25).';
        end if;
        return 'https://soundcloud.com/' || lower(u);
    end if;
end $$;

-- ---------------------------------------------------------------- 3. limpiar una lista entera
-- [{red, url}, ...] → solo redes conocidas, una de cada tipo, enlaces normalizados, en el orden de
-- redes_lista(), como mucho 8. Lo que no vale se descarta (nunca se guarda tal cual).
create or replace function public.redes_limpiar(p_redes jsonb)
returns jsonb language plpgsql immutable set search_path = public as $$
declare
    x jsonb;
    r text;
    u text;
    vistos jsonb := '{}'::jsonb;
    res jsonb := '[]'::jsonb;
begin
    if p_redes is null or jsonb_typeof(p_redes) <> 'array' then return '[]'::jsonb; end if;
    for x in select value from jsonb_array_elements(p_redes) loop
        continue when jsonb_typeof(x) <> 'object' or jsonb_typeof(x -> 'red') <> 'string'
                      or jsonb_typeof(x -> 'url') <> 'string';
        r := lower(x ->> 'red');
        continue when not (r = any(public.redes_lista())) or vistos ? r;
        begin
            u := public.red_normalizar(r, x ->> 'url');
        exception when others then
            u := null;
        end;
        continue when u is null;
        vistos := vistos || jsonb_build_object(r, u);
    end loop;
    foreach r in array public.redes_lista() loop
        exit when jsonb_array_length(res) >= 8;
        if vistos ? r then res := res || jsonb_build_array(jsonb_build_object('red', r, 'url', vistos ->> r)); end if;
    end loop;
    return res;
end $$;

-- ---------------------------------------------------------------- 4. el servidor manda (disparador)
create or replace function public.perfil_redes_validar()
returns trigger language plpgsql security definer set search_path = public as $$
begin
    if tg_op = 'UPDATE' and new.redes is not distinct from old.redes then return new; end if;
    new.redes := public.redes_limpiar(new.redes);
    return new;
end $$;
drop trigger if exists perfil_redes_validar on public.perfiles;
create trigger perfil_redes_validar before insert or update on public.perfiles
    for each row execute function public.perfil_redes_validar();

-- ---------------------------------------------------------------- 5. guardar las mías
-- p_redes: {"instagram": "@dj", "web": "tumusica.com", ...} con TODAS las redes que quedan (lo que no
-- llega o llega vacío se borra). Si algo no vale, no se guarda nada y el error dice qué red y por qué.
create or replace function public.guardar_redes_perfil(p_redes jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    k jsonb := coalesce(p_redes, '{}'::jsonb);
    r text;
    valor jsonb;
    u text;
    lista jsonb := '[]'::jsonb;
begin
    if yo is null then raise exception 'Inicia sesión para guardar tus redes.'; end if;
    if jsonb_typeof(k) <> 'object' or length(k::text) > 4000 then raise exception 'Datos no válidos.'; end if;
    for r, valor in select key, value from jsonb_each(k) loop
        if not (lower(r) = any(public.redes_lista())) then raise exception 'Esa red no está en la lista.'; end if;
        continue when jsonb_typeof(valor) = 'null';
        if jsonb_typeof(valor) <> 'string' then raise exception 'Datos no válidos.'; end if;
        u := public.red_normalizar(lower(r), valor #>> '{}');
        continue when u is null;
        lista := lista || jsonb_build_array(jsonb_build_object('red', lower(r), 'url', u));
    end loop;
    if jsonb_array_length(lista) > 8 then raise exception 'Puedes dejar hasta 8 redes.'; end if;
    update public.perfiles set redes = lista where id = yo;
    return coalesce((select redes from public.perfiles where id = yo), '[]'::jsonb);
end $$;

-- ---------------------------------------------------------------- 6. leer las de un perfil
-- Null si no se puede ver el perfil (sin sesión, bloqueo, privado sin ser amigo, menor para extraños).
create or replace function public.redes_perfil(p_usuario text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    p public.perfiles;
begin
    if auth.uid() is null then return null; end if;
    select * into p from public.perfiles where usuario = lower(btrim(regexp_replace(coalesce(p_usuario, ''), '^\s*@', '')));
    if p.id is null or not public.perfil_social_visible(p.id) then return null; end if;
    -- se vuelve a limpiar al leer: aunque alguien hubiera colado algo antes de este archivo, nunca sale
    return public.redes_limpiar(p.redes);
end $$;

-- ---------------------------------------------------------------- 7. permisos
revoke execute on function public.guardar_redes_perfil(jsonb), public.redes_perfil(text) from public, anon;
grant execute on function public.guardar_redes_perfil(jsonb), public.redes_perfil(text) to authenticated;
revoke execute on function public.perfil_redes_validar() from public, anon, authenticated;
