-- ================================================================ Beneficio de donador: tono de notificación propio
-- El donador elige un tono (lista cerrada: los mismos que trae la app en res/raw) y, cuando ESE donador le
-- escribe a alguien (chat privado o grupo), el teléfono de quien recibe suena con ese tono en vez del sonido
-- normal (si quien recibe no apagó «Tonos de donadores» en Ajustes › Notificaciones).
--
--   · perfiles.tono_aviso: 'ninguno' (el sonido normal) o una clave de tonos_aviso_validos(). Mismo patrón
--     que fuente_perfil (donadores_beneficios.sql): lo desconocido se descarta y, sin beneficios vigentes
--     (es_premium: donador, fundador o pase de prueba), no se escribe; lo guardado se conserva y vuelve a
--     sonar al volver a donar.
--   · mi_tono_aviso(): {tono, puede} de quien llama (para la pantalla de Beneficios de donador).
--   · novedades_dispositivo_v5: se REDEFINE aquí con la misma salida + `tono` (clave o null):
--       mensajes[]            `tono` del otro (el que escribe)
--       grupos[].recientes[]  `tono` de cada autor
--       grupos[]              `tono` del último autor (el mensaje más nuevo sin leer)
--     El tono solo sale si quien escribe tiene beneficios vigentes AHORA y eligió uno.
--
-- ORDEN: se pega entero en el SQL Editor DESPUÉS de premium.sql y novedades_v5.sql. Si alguna vez se vuelve a
-- pegar novedades_v5.sql, hay que volver a pegar este archivo (si no, la v5 sigue igual pero sin `tono`).
-- Se puede ejecutar de nuevo sin romper nada. Pruebas: supabase/pruebas/tono_donador.prueba.mjs.

-- ---------------------------------------------------------------- 1. la columna y la lista cerrada
alter table public.perfiles add column if not exists tono_aviso text not null default 'ninguno';

-- las mismas claves que app/lib/nucleo/tonos_aviso.dart y NotificacionesCaudal.kt (res/raw/tono_<clave>.ogg)
create or replace function public.tonos_aviso_validos()
returns text[] language sql immutable as $$
    select array['ninguno', 'gota', 'campanita', 'burbujas', 'arpa', 'marimba', 'estrella', 'pixel', 'cristal',
                 'silbido', 'acorde', 'kalimba']
$$;

alter table public.perfiles drop constraint if exists perfil_tono_aviso_forma;
alter table public.perfiles add constraint perfil_tono_aviso_forma check (tono_aviso = any (public.tonos_aviso_validos()));

-- ---------------------------------------------------------------- 2. el servidor manda
-- Lo desconocido se descarta sin romper el guardado del resto del perfil (en una fila existente se conserva
-- lo de antes; en una nueva, 'ninguno'). Sin beneficios vigentes no se escribe.
create or replace function public.perfil_tono_validar()
returns trigger language plpgsql security definer set search_path = public as $$
declare
    nuevo boolean := tg_op = 'INSERT';
begin
    new.tono_aviso := lower(btrim(coalesce(new.tono_aviso, 'ninguno')));
    if not (new.tono_aviso = any (public.tonos_aviso_validos())) then
        new.tono_aviso := case when nuevo then 'ninguno' else old.tono_aviso end;
    end if;
    if not public.es_premium(new.id) then
        new.tono_aviso := case when nuevo then 'ninguno' else old.tono_aviso end;
    end if;
    return new;
end $$;
drop trigger if exists perfil_tono_validar on public.perfiles;
create trigger perfil_tono_validar before insert or update on public.perfiles
    for each row execute function public.perfil_tono_validar();

-- ---------------------------------------------------------------- 3. leer
-- El tono con el que suena [p_id] ahora mismo: su clave, o null (sin beneficios vigentes o sin tono).
create or replace function public.tono_aviso_de(p_id uuid)
returns text language sql stable security definer set search_path = public as $$
    select case when p.tono_aviso <> 'ninguno' and public.es_premium(p.id) then p.tono_aviso end
      from public.perfiles p where p.id = p_id;
$$;

-- Lo mío tal cual está guardado (aunque ahora no tenga beneficios) y si puedo usarlo ahora.
create or replace function public.mi_tono_aviso()
returns jsonb language sql stable security definer set search_path = public as $$
    select jsonb_build_object('tono', p.tono_aviso, 'puede', public.es_premium(p.id))
      from public.perfiles p where p.id = auth.uid();
$$;

-- ---------------------------------------------------------------- 4. los tonos en los avisos
-- Añade `tono` a lo que arma la v4/v5: en cada chat el del otro; en cada grupo, el de cada autor de
-- `recientes` (se rehacen con las mismas reglas que la v4: sin leer, sin ocultos, sin bloqueos, sin mí) y el
-- del último autor en el propio grupo.
create or replace function public.aviso_con_tonos(r jsonb, yo uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    men jsonb := '[]'::jsonb;
    gru jsonb := '[]'::jsonb;
    x jsonb;
    rec jsonb;
begin
    if r is null or yo is null then return r; end if;

    for x in select value from jsonb_array_elements(coalesce(r -> 'mensajes', '[]'::jsonb)) loop
        men := men || jsonb_build_array(x || jsonb_build_object('tono', (
            select public.tono_aviso_de(case when c.a = yo then c.b else c.a end)
              from public.chats c where c.id = (x ->> 'chat')::uuid)));
    end loop;

    for x in select value from jsonb_array_elements(coalesce(r -> 'grupos', '[]'::jsonb)) loop
        rec := coalesce((
            select jsonb_agg(jsonb_build_object('autor', z.autor, 'foto_url', z.foto, 'texto', z.t, 'ms', z.ms,
                                                'tono', z.tono) order by z.id)
              from (select m.id, coalesce(nullif(p.nombre, ''), p.usuario) as autor,
                           coalesce(p.foto_url, '') as foto,
                           left(case when m.audio is not null then '🎤 Nota de voz'
                                     when m.pista is not null then '♪ ' || coalesce(m.pista ->> 'titulo', 'Una canción')
                                     else m.texto end, 300) as t,
                           (extract(epoch from m.creado) * 1000)::bigint as ms,
                           public.tono_aviso_de(m.autor) as tono
                      from public.grupo_mensajes m
                      join public.grupo_miembros gm on gm.grupo = m.grupo and gm.user_id = yo
                      join public.perfiles p on p.id = m.autor
                     where m.grupo = (x ->> 'grupo')::uuid and m.creado > gm.leido
                       and m.autor is distinct from yo and not m.oculto
                       and not public.bloqueo_entre(yo, m.autor)
                     order by m.id desc limit 6) z), '[]'::jsonb);
        gru := gru || jsonb_build_array(x || jsonb_build_object(
            'recientes', rec,
            'tono', case when jsonb_array_length(rec) > 0 then rec -> -1 -> 'tono' else 'null'::jsonb end));
    end loop;

    return r || jsonb_build_object('mensajes', men, 'grupos', gru);
end $$;

-- ---------------------------------------------------------------- 5. novedades_dispositivo_v5 (con tonos)
-- Idéntica a la de novedades_v5.sql salvo la última línea: el resultado pasa por aviso_con_tonos.
create or replace function public.novedades_dispositivo_v5(p_token uuid, p_desde jsonb default '{}'::jsonb)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    r jsonb;
    yo uuid;
    d jsonb := case when jsonb_typeof(p_desde) = 'object' then p_desde else '{}'::jsonb end;
    ahora timestamptz := now();
    hoy date := (now() at time zone 'America/Lima')::date;
    c_seg bigint; segs jsonb := '[]'::jsonb; seg_total int := 0; seg_max bigint;
    c_jue bigint; retos jsonb := '[]'::jsonb; partidas jsonb := '[]'::jsonb;
    c_vot text; votar jsonb; c_ins timestamptz; insig jsonb := '[]'::jsonb;
    c_mom text; mom jsonb; h timestamptz;
    vivo jsonb := '[]'::jsonb;
begin
    r := public.novedades_dispositivo_v4(p_token, p_desde);
    if r is null then return null; end if;
    select user_id into yo from public.dispositivos_aviso where token = p_token;
    if yo is null then return r; end if;

    -- ---- seguidores nuevos (la primera vez solo se toma el punto de partida)
    begin c_seg := (d ->> 'seguidores')::bigint; exception when others then c_seg := null; end;
    select max(id) into seg_max from public.seguidores_avisos where para = yo;
    if c_seg is not null then
        select coalesce(jsonb_agg(jsonb_build_object('id', z.id, 'usuario', z.usuario, 'nombre', z.nombre,
                                                     'foto_url', z.foto) order by z.id desc), '[]'::jsonb)
          into segs
          from (select sa.id, p.usuario, coalesce(nullif(p.nombre, ''), p.usuario) as nombre,
                       coalesce(p.foto_url, '') as foto
                  from public.seguidores_avisos sa join public.perfiles p on p.id = sa.de
                 where sa.para = yo and sa.id > c_seg
                   and not public.bloqueo_entre(yo, sa.de)
                   and exists (select 1 from public.seguidores s where s.quien = sa.de and s.a = yo)
                   and (public.es_mayor(sa.de) or public.aviso_son_amigos(sa.de, yo))
                 order by sa.id desc limit 20) z;
        select count(*)::int into seg_total
          from public.seguidores_avisos sa
         where sa.para = yo and sa.id > c_seg
           and not public.bloqueo_entre(yo, sa.de)
           and exists (select 1 from public.seguidores s where s.quien = sa.de and s.a = yo)
           and (public.es_mayor(sa.de) or public.aviso_son_amigos(sa.de, yo));
        c_seg := greatest(c_seg, coalesce(seg_max, c_seg));
    else
        c_seg := coalesce(seg_max, 0);
    end if;
    update public.seguidores_avisos set enviado = true where para = yo and id <= c_seg and not enviado;

    -- ---- juegos: retos de Adivina y partidas nuevas de mis grupos
    begin c_jue := (d ->> 'juegos')::bigint; exception when others then c_jue := null; end;
    if c_jue is not null then
        select coalesce(jsonb_agg(jsonb_build_object('id', z.id, 'usuario', z.usuario, 'nombre', z.nombre,
                                                     'foto_url', z.foto) order by z.id), '[]'::jsonb)
          into retos
          from (select a.id, p.usuario, coalesce(nullif(p.nombre, ''), p.usuario) as nombre,
                       coalesce(p.foto_url, '') as foto
                  from public.juegos_adivina a join public.perfiles p on p.id = a.creador
                 where a.id > c_jue and a.modo = 'duelo' and a.rival = yo and not a.resuelto and a.vence > ahora
                   and not public.bloqueo_entre(a.creador, yo)
                   and not exists (select 1 from public.juegos_adivina_jugadores j
                                    where j.partida = a.id and j.user_id = yo and (j.terminado is not null or j.rechazado))
                 order by a.id limit 10) z;
        select coalesce(jsonb_agg(jsonb_build_object('id', z.id, 'grupo', z.grupo, 'grupo_nombre', z.gnombre,
                                                     'usuario', z.usuario, 'nombre', z.nombre) order by z.id), '[]'::jsonb)
          into partidas
          from (select a.id, a.grupo, g.nombre as gnombre, p.usuario,
                       coalesce(nullif(p.nombre, ''), p.usuario) as nombre
                  from public.juegos_adivina a
                  join public.grupos g on g.id = a.grupo
                  join public.grupo_miembros m on m.grupo = a.grupo and m.user_id = yo
                  join public.perfiles p on p.id = a.creador
                 where a.id > c_jue and a.modo = 'grupo' and a.creador <> yo and a.vence > ahora and not g.cerrado
                   and not public.bloqueo_entre(a.creador, yo)
                   and not exists (select 1 from public.juegos_adivina_jugadores j
                                    where j.partida = a.id and j.user_id = yo and j.terminado is not null)
                 order by a.id limit 10) z;
    end if;
    select greatest(coalesce(c_jue, 0), coalesce(max(id), 0)) into c_jue from public.juegos_adivina;

    -- ---- «Te toca votar el duelo de hoy»: una vez al día, de 10:00 a 22:00 de Lima
    c_vot := d ->> 'juegos_votar';
    votar := public.aviso_votar(yo, ahora, c_vot);
    if votar is not null then c_vot := hoy::text; end if;

    -- ---- insignias de los juegos (la primera vez solo se toma el punto de partida)
    begin c_ins := (d ->> 'juegos_insignias')::timestamptz; exception when others then c_ins := null; end;
    if c_ins is not null then
        select coalesce(jsonb_agg(jsonb_build_object('clave', z.clave, 'juego', z.juego, 'titulo', z.titulo,
                                                     'detalle', z.detalle) order by z.ganada), '[]'::jsonb),
               coalesce(max(z.ganada), c_ins)
          into insig, c_ins
          from (select i.clave, i.juego, i.titulo, i.detalle, i.ganada from public.juegos_insignias i
                 where i.user_id = yo and i.ganada > c_ins order by i.ganada limit 10) z;
    else
        c_ins := ahora;
    end if;

    -- ---- Momento Caudal (y, si toca, el anuncio a todos)
    begin
        perform public.momento_anunciar(ahora);
        c_mom := d ->> 'momento';
        h := public.momento_hora(hoy);
        if ahora >= h and ahora < h + interval '2 hours' and c_mom is distinct from hoy::text
           and not exists (select 1 from public.momentos where user_id = yo and dia = hoy) then
            mom := jsonb_build_object(
                'dia', hoy,
                'empezo', (extract(epoch from h) * 1000)::bigint,
                'a_tiempo_hasta', (extract(epoch from h + public.momento_ventana()) * 1000)::bigint,
                'ahora', (extract(epoch from ahora) * 1000)::bigint);
            c_mom := hoy::text;
        end if;
    exception when others then
        mom := null;
    end;

    -- ---- emisoras en vivo (solo si la emisora ya existe en esta base)
    vivo := public.aviso_en_vivo(yo);

    r := r || jsonb_build_object(
        'seguidores', segs,
        'seguidores_total', seg_total,
        'juegos', jsonb_build_object('retos', retos, 'grupos', partidas, 'votar', votar, 'insignias', insig),
        'momento', mom,
        'en_vivo', vivo,
        'cursores', coalesce(r -> 'cursores', '{}'::jsonb) || jsonb_strip_nulls(jsonb_build_object(
            'seguidores', c_seg, 'juegos', c_jue, 'juegos_votar', c_vot, 'juegos_insignias', c_ins,
            'momento', c_mom)));

    -- ---- tonos de donadores (si algo falla, los avisos salen igual, sin tono)
    begin
        r := public.aviso_con_tonos(r, yo);
    exception when others then null;
    end;
    return r;
end $$;

-- ---------------------------------------------------------------- 6. permisos
revoke execute on function public.novedades_dispositivo_v5(uuid, jsonb) from public;
grant execute on function public.novedades_dispositivo_v5(uuid, jsonb) to anon, authenticated;
revoke execute on function public.perfil_tono_validar(), public.tono_aviso_de(uuid), public.aviso_con_tonos(jsonb, uuid)
    from public, anon, authenticated;
revoke execute on function public.mi_tono_aviso() from public, anon;
grant execute on function public.mi_tono_aviso() to authenticated;
-- la lista es pública (la usa la restricción de la tabla)
grant execute on function public.tonos_aviso_validos() to anon, authenticated;
