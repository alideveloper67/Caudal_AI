-- ================================================================ Caudal: avisos de música nueva
-- «Beto subió “Título” · Escúchala en Caudal»: cuando alguien publica música en la Comunidad
-- (public.canciones_subidas), se recomienda a quien le importa, sin llenar el teléfono de avisos.
--
-- CUÁNDO cuenta como «música nueva»: cuando la canción QUEDA PUBLICADA (estado = 'publicada'):
--   · al subirla quien publica sin revisión (fundadores y moderadores: registrar_subida la inserta ya
--     publicada), o
--   · cuando un moderador la aprueba (revision_resolver pasa 'pendiente' → 'publicada').
--   Subirla en espera ('pendiente') no avisa. Una canción que se reportó ('revision') y se vuelve a aprobar
--   NO avisa otra vez: cada canción se recomienda una sola vez en su vida (tabla musica_nueva, única por
--   canción).
--
-- A QUIÉN llega:
--   · Recomendación con nombre («Beto subió …»): a sus SEGUIDORES (seguidores.sql) y a sus AMIGOS
--     (social.sql). Nunca a uno mismo ni con un bloqueo en cualquier sentido (como la v5). Si quien sube es
--     menor de edad, solo a sus amigos (un menor nunca sale ante un desconocido, la misma regla de
--     seguidores_avisos).
--   · Al resto: como mucho UN resumen al día, sin nombres, de 18:00 a 21:59 de Lima: «Música nueva en la
--     comunidad: 5 canciones de 3 personas». Solo si hubo al menos 3 canciones en las últimas 24 h de
--     personas mayores de edad, sin contar las tuyas, las de quien ya te recomendamos (sigues o amigos)
--     ni las de alguien con bloqueo.
--   · El ping al instante (Realtime) solo va a seguidores y amigos (como mucho 1000), nunca a todos: el
--     resumen del día llega con la revisión normal del teléfono (sin despertar a nadie).
--
-- ANTI-SPAM:
--   · Agrupado por persona: si Beto sube varias seguidas, llega una sola notificación («Beto subió 3
--     canciones nuevas»), que se reemplaza si sube más (`total` cuenta lo que publicó en las últimas 6 h).
--   · Ping de ráfaga: solo la PRIMERA canción de una tanda despierta los teléfonos; si la misma persona ya
--     publicó otra en los últimos 30 min, no se vuelve a hacer ping (llega con la siguiente revisión).
--   · Tope diario por destinatario: recomendaciones de como mucho 5 personas distintas por día (de Lima).
--     Más canciones de alguien que ya te recomendamos hoy NO gastan el tope. Lo que pasa del tope se
--     salta (no se acumula para mañana). Tampoco se hace ping a quien ya llegó al tope.
--   · Interruptor «Música nueva» en Ajustes › Notificaciones (clave `musica`, encendido por defecto).
--
-- novedades_dispositivo_v6 = v5 (la que haya en la base, también la de tono_donador.sql) + estos campos:
--   `musica`          [{usuario, nombre, foto_url, nuevas, total, canciones: [{id, titulo, artista}]}]
--                     una entrada por persona (la más reciente primero), canciones nuevas hasta 3.
--   `musica_resumen`  {canciones, personas} o null.
--   cursores: `musica` (id de musica_nueva) y `musica_resumen` (el día). La primera vez (sin cursor) solo
--   se toma el punto de partida.
-- v2…v5 no cambian (las usan las apps instaladas).
--
-- Además, para la app: musica_nueva_ver(p_usuario, p_id) → la canción recomendada o lo último de esa
-- persona (mismas columnas que explorar_subidas), para enseñarlo arriba en Comunidad al tocar el aviso.
--
-- Se pega entero en el SQL Editor DESPUÉS de social.sql, seguidores.sql, notificaciones_v2.sql y
-- novedades_v5.sql (si se aplica tono_donador.sql, da igual el orden: la v6 llama a la v5 que haya).
-- Se puede ejecutar de nuevo sin romper nada. Solo AÑADE: no edita social.sql ni moderadores_modulos.sql.
-- Pruebas: supabase/pruebas/musica_nueva_avisos.prueba.mjs.

-- ---------------------------------------------------------------- 1. tablas
-- Cada canción que quedó publicada (una vez en su vida).
create table if not exists public.musica_nueva (
    id         bigint generated always as identity primary key,
    subida     uuid not null unique references public.canciones_subidas (id) on delete cascade,
    de         uuid not null references auth.users (id) on delete cascade,
    publicada  timestamptz not null default now()
);
create index if not exists musica_nueva_de on public.musica_nueva (de, publicada desc);
create index if not exists musica_nueva_publicada on public.musica_nueva (publicada desc);

-- De quién ya se recomendó música a quién hoy (para el tope diario). Se limpia sola (2 días).
create table if not exists public.musica_nueva_entregas (
    para  uuid not null references auth.users (id) on delete cascade,
    dia   date not null,
    de    uuid not null references auth.users (id) on delete cascade,
    primary key (para, dia, de)
);

alter table public.musica_nueva enable row level security;
alter table public.musica_nueva_entregas enable row level security;
revoke all on public.musica_nueva, public.musica_nueva_entregas from anon, authenticated;

-- ---------------------------------------------------------------- 2. ayudas
-- Personas distintas que te pueden recomendar música en un día.
create or replace function public.musica_nueva_tope()
returns int language sql immutable set search_path = public as $$ select 5 $$;

-- ¿A [p_para] se le recomienda con nombre la música de [p_de]? Seguidor o amigo, sin bloqueo, y si [p_de]
-- es menor, solo si son amigos.
create or replace function public.musica_nueva_le_llega(p_para uuid, p_de uuid)
returns boolean language sql stable security definer set search_path = public as $$
    select p_para is not null and p_de is not null and p_para <> p_de
       and not public.bloqueo_entre(p_para, p_de)
       and (public.aviso_son_amigos(p_para, p_de)
            or (public.es_mayor(p_de)
                and exists (select 1 from public.seguidores s where s.quien = p_para and s.a = p_de)));
$$;

-- ¿Ya llegó [p_para] al tope de hoy para música de alguien nuevo ([p_de])?
create or replace function public.musica_nueva_sin_cupo(p_para uuid, p_de uuid, p_dia date)
returns boolean language sql stable security definer set search_path = public as $$
    select not exists (select 1 from public.musica_nueva_entregas where para = p_para and dia = p_dia and de = p_de)
       and (select count(*) from public.musica_nueva_entregas where para = p_para and dia = p_dia)
           >= public.musica_nueva_tope();
$$;

-- ---------------------------------------------------------------- 3. al quedar publicada
create or replace function public.musica_nueva_trg()
returns trigger language plpgsql security definer set search_path = public as $$
declare
    nid bigint;
    hoy date := (now() at time zone 'America/Lima')::date;
    u uuid;
begin
    if new.estado <> 'publicada' then return null; end if;
    if tg_op = 'UPDATE' and old.estado = 'publicada' then return null; end if;
    -- que avisar nunca impida publicar
    begin
        insert into public.musica_nueva (subida, de) values (new.id, new.user_id)
        on conflict (subida) do nothing
        returning id into nid;
        if nid is null then return null; end if;   -- ya se recomendó alguna vez
        -- ráfaga: solo la primera canción de una tanda despierta los teléfonos
        if exists (select 1 from public.musica_nueva
                    where de = new.user_id and id <> nid and publicada > now() - interval '30 minutes') then
            return null;
        end if;
        for u in
            select x.quien from (
                select s.quien from public.seguidores s where s.a = new.user_id
                union
                select case when a.de = new.user_id then a.para else a.de end
                  from public.amistades a
                 where a.estado = 'aceptada' and (a.de = new.user_id or a.para = new.user_id)) x
             where public.musica_nueva_le_llega(x.quien, new.user_id)
               and not public.musica_nueva_sin_cupo(x.quien, new.user_id, hoy)
             limit 1000
        loop
            perform public.aviso_al_instante(u);
        end loop;
    exception when others then null;
    end;
    return null;
end $$;
drop trigger if exists musica_nueva on public.canciones_subidas;
create trigger musica_nueva after insert or update of estado on public.canciones_subidas
    for each row execute function public.musica_nueva_trg();

-- ---------------------------------------------------------------- 4. lo que se avisa a una persona
-- {musica, musica_resumen, cursores: {musica, musica_resumen}}. Separado de la v6 para poder probarlo a
-- cualquier hora (recibe el «ahora»).
create or replace function public.aviso_musica_nueva(p_user uuid, p_desde jsonb, p_ahora timestamptz)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    d jsonb := case when jsonb_typeof(p_desde) = 'object' then p_desde else '{}'::jsonb end;
    hoy date := (p_ahora at time zone 'America/Lima')::date;
    hora int := extract(hour from (p_ahora at time zone 'America/Lima'))::int;
    c_mus bigint; mx bigint; c_res text;
    grupos jsonb := '[]'::jsonb; resumen jsonb;
    g record;
    n_can int; n_per int;
begin
    begin c_mus := (d ->> 'musica')::bigint; exception when others then c_mus := null; end;
    c_res := d ->> 'musica_resumen';
    select max(id) into mx from public.musica_nueva;

    -- lo de anteayer ya no hace falta para el tope
    delete from public.musica_nueva_entregas where para = p_user and dia < hoy - 1;

    if c_mus is null then
        -- primera vez: solo el punto de partida (y nada de resumen hasta la próxima)
        return jsonb_build_object('musica', '[]'::jsonb, 'musica_resumen', null,
            'cursores', jsonb_build_object('musica', coalesce(mx, 0)));
    end if;

    -- ---- recomendaciones con nombre: seguidos y amigos, agrupadas por persona
    for g in
        select n.de, max(n.id) as ultimo, count(*)::int as nuevas
          from public.musica_nueva n
          join public.canciones_subidas s on s.id = n.subida and s.estado = 'publicada'
         where n.id > c_mus and n.de <> p_user
           and public.musica_nueva_le_llega(p_user, n.de)
         group by n.de
         order by max(n.id) desc
    loop
        if public.musica_nueva_sin_cupo(p_user, g.de, hoy) then continue; end if;
        insert into public.musica_nueva_entregas (para, dia, de) values (p_user, hoy, g.de) on conflict do nothing;
        grupos := grupos || jsonb_build_array((
            select jsonb_build_object(
                       'usuario', p.usuario, 'nombre', coalesce(nullif(p.nombre, ''), p.usuario),
                       'foto_url', coalesce(p.foto_url, ''),
                       'nuevas', g.nuevas,
                       'total', greatest(g.nuevas, (
                           select count(*)::int from public.musica_nueva n2
                             join public.canciones_subidas s2 on s2.id = n2.subida and s2.estado = 'publicada'
                            where n2.de = g.de and n2.publicada > p_ahora - interval '6 hours')),
                       'canciones', coalesce((
                           select jsonb_agg(jsonb_build_object('id', z.id, 'titulo', z.titulo, 'artista', z.artista)
                                            order by z.nid desc)
                             from (select s3.id, s3.titulo, s3.artista, n3.id as nid
                                     from public.musica_nueva n3
                                     join public.canciones_subidas s3 on s3.id = n3.subida and s3.estado = 'publicada'
                                    where n3.de = g.de and n3.id > c_mus
                                    order by n3.id desc limit 3) z), '[]'::jsonb))
              from public.perfiles p where p.id = g.de));
    end loop;
    c_mus := greatest(c_mus, coalesce(mx, c_mus));

    -- ---- resumen del día para el resto (sin nombres), de 18:00 a 21:59 de Lima, una vez
    if c_res is distinct from hoy::text and hora between 18 and 21 then
        select count(*)::int, count(distinct n.de)::int into n_can, n_per
          from public.musica_nueva n
          join public.canciones_subidas s on s.id = n.subida and s.estado = 'publicada'
         where n.publicada > p_ahora - interval '24 hours' and n.publicada <= p_ahora
           and n.de <> p_user
           and public.es_mayor(n.de)
           and not public.bloqueo_entre(p_user, n.de)
           and not public.musica_nueva_le_llega(p_user, n.de);
        if n_can >= 3 then
            resumen := jsonb_build_object('canciones', n_can, 'personas', n_per);
            c_res := hoy::text;
        end if;
    end if;

    return jsonb_build_object('musica', grupos, 'musica_resumen', resumen,
        'cursores', jsonb_strip_nulls(jsonb_build_object('musica', c_mus, 'musica_resumen', c_res)));
end $$;

-- ---------------------------------------------------------------- 5. novedades_dispositivo_v6
create or replace function public.novedades_dispositivo_v6(p_token uuid, p_desde jsonb default '{}'::jsonb)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    r jsonb;
    yo uuid;
    m jsonb;
begin
    r := public.novedades_dispositivo_v5(p_token, p_desde);
    if r is null then return null; end if;
    select user_id into yo from public.dispositivos_aviso where token = p_token;
    if yo is null then return r; end if;
    begin
        m := public.aviso_musica_nueva(yo, p_desde, now());
    exception when others then
        -- si algo falla aquí, el resto de avisos sigue llegando
        return r || jsonb_build_object('musica', '[]'::jsonb, 'musica_resumen', null);
    end;
    return r || jsonb_build_object(
        'musica', m -> 'musica',
        'musica_resumen', m -> 'musica_resumen',
        'cursores', coalesce(r -> 'cursores', '{}'::jsonb) || coalesce(m -> 'cursores', '{}'::jsonb));
end $$;

-- ---------------------------------------------------------------- 6. para la app: lo que abre el aviso
-- Con p_id: esa canción (si sigue publicada y no hay bloqueo). Sin p_id: lo último que publicó p_usuario
-- (hasta 10). Mismas columnas que explorar_subidas.
create or replace function public.musica_nueva_ver(p_usuario text default '', p_id uuid default null)
returns table (id uuid, user_id uuid, usuario text, titulo text, artista text, album text,
               duracion int, ruta text, portada text, escuchas int, creado timestamptz, es_artista boolean)
language sql stable security definer set search_path = public as $$
    select s.id, s.user_id, p.usuario, s.titulo, s.artista, s.album, s.duracion, s.ruta, s.portada,
           s.escuchas, s.creado,
           (select count(*) from public.likes_perfil l where l.a = s.user_id) >= 200
      from public.canciones_subidas s
      join public.perfiles p on p.id = s.user_id
      left join public.musica_nueva n on n.subida = s.id
     where auth.uid() is not null and s.estado = 'publicada'
       and not public.bloqueo_entre(auth.uid(), s.user_id)
       and (case when p_id is not null then s.id = p_id
                 else lower(p.usuario) = lower(ltrim(btrim(coalesce(p_usuario, '')), '@')) end)
     order by coalesce(n.publicada, s.creado) desc
     limit 10;
$$;

-- ---------------------------------------------------------------- 7. permisos
-- como la v2…v5: el teléfono pregunta sin sesión, solo con el token del dispositivo
revoke execute on function public.novedades_dispositivo_v6(uuid, jsonb) from public;
grant execute on function public.novedades_dispositivo_v6(uuid, jsonb) to anon, authenticated;
revoke execute on function public.musica_nueva_ver(text, uuid) from public, anon;
grant execute on function public.musica_nueva_ver(text, uuid) to authenticated;
do $$
declare f text;
begin
    -- ayudas internas y el disparador: nadie los llama desde la app
    foreach f in array array[
        'musica_nueva_tope()', 'musica_nueva_le_llega(uuid, uuid)', 'musica_nueva_sin_cupo(uuid, uuid, date)',
        'musica_nueva_trg()', 'aviso_musica_nueva(uuid, jsonb, timestamptz)']
    loop
        execute format('revoke execute on function public.%s from public, anon, authenticated', f);
    end loop;
end $$;
