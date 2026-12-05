-- ================================================================ Caudal: encuestas musicales en los grupos
-- Una encuesta es una pregunta con 2 a 6 opciones; cada opción es una CANCIÓN (de la búsqueda de Caudal)
-- o un texto corto. Se elige si vale una o varias respuestas, si es anónima o con nombres, y cuándo
-- cierra (1 hora, 24 horas, 3 días o nunca). Quien la creó o quien modera el grupo la puede cerrar antes.
--
-- Se pega entero en el SQL Editor de Supabase DESPUÉS de grupos.sql. Se puede repetir. No cambia nada de
-- grupos.sql: solo agrega dos tablas y unas funciones nuevas.
--
-- Cómo conviven las versiones de la app:
--   · La encuesta viaja como un mensaje normal del grupo (grupo_mensajes) cuyo texto es legible:
--       «📊 Encuesta: ¿Cuál ponemos?» + las opciones + «Actualiza Caudal para votar.»
--     Las versiones viejas la ven así, como texto. Las nuevas ven que el texto empieza por «📊 Encuesta:»
--     y piden los datos con grupo_encuestas_ver (si alguien escribe ese texto a mano, no hay encuesta
--     detrás y se sigue viendo como texto).
--   · Borrar el mensaje borra la encuesta y sus votos.
--
-- Reglas que pone la base (no dependen de la app):
--   · Solo los miembros del grupo ven y votan; nadie lee las tablas directo.
--   · Un voto por persona, o varias opciones si la encuesta lo permite; se puede cambiar el voto
--     mientras está abierta. Después del cierre no se vota.
--   · Bloqueos: quien bloqueó (o fue bloqueado por) quien hizo la encuesta no la ve ni vota, y en las
--     listas de quién votó no salen las personas con bloqueo de por medio.
--   · Menores: votan como todos, pero su nombre NUNCA sale en la lista de quién votó (cuentan en el
--     número, como «y 2 más»). Lo mismo quien no tiene fecha de nacimiento (no se sabe si es mayor).
--   · Anónima es anónima para todos, también para quien modera: la base no devuelve quién votó.
--   · Freno: 10 encuestas al día por persona, y cuentan en el freno de mensajes (8 por 20 s).
--     Silenciado o en grupo cerrado no se crea.

-- ---------------------------------------------------------------- tablas
create table if not exists public.grupo_encuestas (
    mensaje      bigint primary key references public.grupo_mensajes (id) on delete cascade,
    grupo        uuid not null references public.grupos (id) on delete cascade,
    autor        uuid references auth.users (id) on delete cascade,
    pregunta     text not null check (length(pregunta) between 3 and 200),
    -- [{n, texto, pista}] con n = 0..5 (el número que se vota)
    opciones     jsonb not null check (jsonb_typeof(opciones) = 'array'
                                       and jsonb_array_length(opciones) between 2 and 6),
    varias       boolean not null default false,
    anonima      boolean not null default false,
    cierra       timestamptz,                 -- null = sin cierre
    cerrada      timestamptz,                 -- la cerraron a mano antes de tiempo
    cerrada_por  uuid references auth.users (id) on delete set null,
    creado       timestamptz not null default now()
);
create index if not exists grupo_encuestas_autor on public.grupo_encuestas (autor, creado desc);
create index if not exists grupo_encuestas_grupo on public.grupo_encuestas (grupo, mensaje desc);

create table if not exists public.grupo_encuesta_votos (
    encuesta     bigint not null references public.grupo_encuestas (mensaje) on delete cascade,
    opcion       smallint not null check (opcion between 0 and 5),
    user_id      uuid not null references auth.users (id) on delete cascade,
    creado       timestamptz not null default now(),
    primary key (encuesta, user_id, opcion)
);
create index if not exists grupo_encuesta_votos_opcion on public.grupo_encuesta_votos (encuesta, opcion, creado);

alter table public.grupo_encuestas      enable row level security;
alter table public.grupo_encuesta_votos enable row level security;
revoke all on public.grupo_encuestas, public.grupo_encuesta_votos from anon, authenticated;

-- ---------------------------------------------------------------- ayudas
-- marca con la que empieza el texto del mensaje (las apps nuevas la buscan)
create or replace function public.grupo_encuesta_marca()
returns text language sql immutable set search_path = public as $$
    select '📊 Encuesta: '::text;
$$;

create or replace function public.grupo_encuesta_abierta(e public.grupo_encuestas)
returns boolean language sql stable set search_path = public as $$
    select e.cerrada is null and (e.cierra is null or e.cierra > now());
$$;

-- una opción limpia: canción (lo justo para sonar, carátula solo de YouTube/Google) o texto corto
create or replace function public.grupo_encuesta_opcion(p jsonb, p_n int)
returns jsonb language plpgsql immutable set search_path = public as $$
declare
    t text;
begin
    if p is null or jsonb_typeof(p) <> 'object' then
        raise exception 'cada opción necesita una canción o un texto';
    end if;
    if jsonb_typeof(p -> 'pista') = 'object' then
        return jsonb_build_object('n', p_n, 'texto', '', 'pista', public.grupo_pista_limpia(p -> 'pista'));
    end if;
    t := public.grupo_texto(p ->> 'texto', 80);
    if length(t) = 0 then
        raise exception 'cada opción necesita una canción o un texto';
    end if;
    return jsonb_build_object('n', p_n, 'texto', t, 'pista', null);
end $$;

-- lo que leen las versiones viejas de la app: la pregunta, las opciones y que actualicen
create or replace function public.grupo_encuesta_texto(p_pregunta text, p_opciones jsonb)
returns text language sql immutable set search_path = public as $$
    select left(public.grupo_encuesta_marca() || p_pregunta || E'\n'
        || coalesce((select string_agg(
               (o.i)::text || '. ' ||
               case when jsonb_typeof(o.op -> 'pista') = 'object'
                    then '♪ ' || coalesce(o.op -> 'pista' ->> 'titulo', 'Una canción')
                         || case when coalesce(o.op -> 'pista' ->> 'artista', '') <> ''
                                 then ' — ' || (o.op -> 'pista' ->> 'artista') else '' end
                    else coalesce(o.op ->> 'texto', '') end,
               E'\n' order by o.i)
             from jsonb_array_elements(p_opciones) with ordinality as o(op, i)), '')
        || E'\nActualiza Caudal para votar.', 2000);
$$;

-- la encuesta como la ve quien pregunta
create or replace function public.grupo_encuesta_json(e public.grupo_encuestas)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    abierta boolean := public.grupo_encuesta_abierta(e);
    r text := public.grupo_rol_de(e.grupo, yo);
    maximo int;
    gente int;
    ops jsonb;
begin
    select coalesce(max(c), 0) into maximo
      from (select count(*)::int c from public.grupo_encuesta_votos where encuesta = e.mensaje group by opcion) t;
    select count(distinct user_id)::int into gente from public.grupo_encuesta_votos where encuesta = e.mensaje;
    select jsonb_agg(o.op || jsonb_build_object(
               'votos', v.votos,
               'mio', v.mio,
               'ganadora', not abierta and maximo > 0 and v.votos = maximo,
               'votantes', v.lista,
               -- los que cuentan pero no salen con nombre (anónima, menores, bloqueos, o más de 30)
               'sin_nombre', v.votos - jsonb_array_length(v.lista))
             order by o.i)
      into ops
      from jsonb_array_elements(e.opciones) with ordinality as o(op, i)
      cross join lateral (
          select (select count(*)::int from public.grupo_encuesta_votos x
                   where x.encuesta = e.mensaje and x.opcion = (o.op ->> 'n')::int) as votos,
                 exists (select 1 from public.grupo_encuesta_votos x
                          where x.encuesta = e.mensaje and x.opcion = (o.op ->> 'n')::int and x.user_id = yo) as mio,
                 case when e.anonima then '[]'::jsonb else coalesce((
                     select jsonb_agg(jsonb_build_object('id', p.id, 'usuario', p.usuario, 'nombre', p.nombre,
                                                        'foto_url', p.foto_url) order by w.creado)
                       from (select x.user_id, x.creado from public.grupo_encuesta_votos x
                              where x.encuesta = e.mensaje and x.opcion = (o.op ->> 'n')::int
                                and public.es_mayor(x.user_id)
                                and not public.hay_bloqueo(yo, x.user_id)
                              order by x.creado limit 30) w
                       join public.perfiles p on p.id = w.user_id), '[]'::jsonb) end as lista
      ) v;
    return jsonb_build_object(
        'mensaje', e.mensaje, 'grupo', e.grupo, 'pregunta', e.pregunta,
        'varias', e.varias, 'anonima', e.anonima, 'cierra', e.cierra,
        'abierta', abierta,
        'cerrada_en', case when not abierta then coalesce(e.cerrada, e.cierra) end,
        'votantes', gente,
        'he_votado', exists (select 1 from public.grupo_encuesta_votos x where x.encuesta = e.mensaje and x.user_id = yo),
        'mia', coalesce(e.autor = yo, false),
        'puedo_cerrar', coalesce(abierta and (e.autor = yo or r in ('dueno', 'moderador') or public.grupo_moderador_caudal()), false),
        'opciones', coalesce(ops, '[]'::jsonb));
end $$;

-- ---------------------------------------------------------------- crear
-- p_opciones: [{"pista": {...}} | {"texto": "..."}], de 2 a 6. p_horas: 1, 24, 72 o 0 (sin cierre).
drop function if exists public.grupo_encuesta_crear(uuid, text, jsonb, boolean, boolean, int);
create function public.grupo_encuesta_crear(p_grupo uuid, p_pregunta text, p_opciones jsonb,
                                            p_varias boolean default false, p_anonima boolean default false,
                                            p_horas int default 24)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    m public.grupo_miembros;
    g public.grupos;
    v_pregunta text := public.grupo_texto(p_pregunta, 200);
    ops jsonb := '[]'::jsonb;
    op jsonb;
    claves text[] := '{}';
    clave text;
    x public.grupo_mensajes;
    e public.grupo_encuestas;
begin
    if yo is null then
        raise exception 'entra con tu cuenta para hacer una encuesta';
    end if;
    select * into m from public.grupo_miembros where grupo = p_grupo and user_id = yo;
    if not found then
        raise exception 'no estás en este grupo';
    end if;
    select * into g from public.grupos where id = p_grupo;
    if g.cerrado then
        raise exception 'este grupo está cerrado';
    end if;
    if m.silenciado_hasta is not null and m.silenciado_hasta > now() then
        raise exception 'quien modera el grupo te silenció un rato; podrás escribir a las %',
            to_char(m.silenciado_hasta at time zone 'America/Lima', 'HH24:MI');
    end if;
    -- una a la vez por persona: así el tope del día no se salta mandando varias juntas
    perform pg_advisory_xact_lock(hashtext('encuesta-crear'), hashtext(yo::text));
    if (select count(*) from public.grupo_mensajes
         where autor = yo and creado > now() - interval '20 seconds') >= 8 then
        raise exception 'vas muy rápido; espera unos segundos';
    end if;
    if (select count(*) from public.grupo_encuestas
         where autor = yo and creado > now() - interval '1 day') >= 10 then
        raise exception 'ya hiciste 10 encuestas hoy; prueba mañana';
    end if;
    if length(v_pregunta) < 3 then
        raise exception 'la pregunta es muy corta';
    end if;
    if p_opciones is null or jsonb_typeof(p_opciones) <> 'array'
       or jsonb_array_length(p_opciones) not between 2 and 6 then
        raise exception 'una encuesta lleva de 2 a 6 opciones';
    end if;
    if coalesce(p_horas, -1) not in (0, 1, 24, 72) then
        raise exception 'la encuesta cierra en 1 hora, 24 horas, 3 días o nunca';
    end if;
    for i in 0 .. jsonb_array_length(p_opciones) - 1 loop
        op := public.grupo_encuesta_opcion(p_opciones -> i, i);
        clave := case when op -> 'pista' is not null and jsonb_typeof(op -> 'pista') = 'object'
                      then 'v:' || (op -> 'pista' ->> 'video_id')
                      else 't:' || lower(op ->> 'texto') end;
        if clave = any (claves) then
            raise exception 'hay dos opciones iguales';
        end if;
        claves := claves || clave;
        ops := ops || jsonb_build_array(op);
    end loop;

    insert into public.grupo_mensajes (grupo, autor, texto)
    values (p_grupo, yo, public.grupo_encuesta_texto(v_pregunta, ops))
    returning * into x;
    insert into public.grupo_encuestas (mensaje, grupo, autor, pregunta, opciones, varias, anonima, cierra)
    values (x.id, p_grupo, yo, v_pregunta, ops, coalesce(p_varias, false), coalesce(p_anonima, false),
            case when p_horas = 0 then null else now() + make_interval(hours => p_horas) end)
    returning * into e;
    update public.grupos set ultimo = now() where id = p_grupo;
    update public.grupo_miembros set leido = now() where grupo = p_grupo and user_id = yo;
    perform public.grupo_avisar(p_grupo, 'nuevo', jsonb_build_object('id', x.id));
    return public.grupo_mensaje_json(x) || jsonb_build_object('encuesta', public.grupo_encuesta_json(e));
end $$;

-- ---------------------------------------------------------------- ver
-- los datos de las encuestas de esos mensajes (la app los pide para los que empiezan por «📊 Encuesta:»)
drop function if exists public.grupo_encuestas_ver(uuid, bigint[]);
create function public.grupo_encuestas_ver(p_grupo uuid, p_mensajes bigint[])
returns setof jsonb language plpgsql stable security definer set search_path = public as $$
declare
    r text := public.grupo_rol_de(p_grupo, auth.uid());
begin
    if auth.uid() is null or r is null then
        raise exception 'no estás en este grupo';
    end if;
    return query
        select public.grupo_encuesta_json(e)
        from public.grupo_encuestas e join public.grupo_mensajes x on x.id = e.mensaje
        where e.grupo = p_grupo
          and e.mensaje = any ((coalesce(p_mensajes, '{}'::bigint[]))[1:100])
          and (not x.oculto or r in ('dueno', 'moderador') or x.autor = auth.uid())
          and not public.hay_bloqueo(auth.uid(), e.autor)
        order by e.mensaje;
end $$;

-- una sola (para quien no tiene a mano el grupo)
create or replace function public.grupo_encuesta_visible(p_encuesta bigint)
returns public.grupo_encuestas language plpgsql stable security definer set search_path = public as $$
declare
    e public.grupo_encuestas;
    x public.grupo_mensajes;
    r text;
begin
    if auth.uid() is null then
        raise exception 'entra con tu cuenta para usar los grupos';
    end if;
    select * into e from public.grupo_encuestas where mensaje = p_encuesta;
    if not found then
        raise exception 'esa encuesta no existe';
    end if;
    r := public.grupo_rol_de(e.grupo, auth.uid());
    if r is null then
        raise exception 'no estás en este grupo';
    end if;
    select * into x from public.grupo_mensajes where id = e.mensaje;
    if public.hay_bloqueo(auth.uid(), e.autor)
       or (x.oculto and r not in ('dueno', 'moderador') and x.autor is distinct from auth.uid()) then
        raise exception 'esa encuesta no existe';
    end if;
    return e;
end $$;

-- ---------------------------------------------------------------- votar
-- p_opciones: los números elegidos (0 a 5). Vacío = quitar el voto. Votar de nuevo cambia el voto.
drop function if exists public.grupo_encuesta_votar(bigint, int[]);
create function public.grupo_encuesta_votar(p_encuesta bigint, p_opciones int[])
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    e public.grupo_encuestas := public.grupo_encuesta_visible(p_encuesta);
    elegidas int[];
    n int;
begin
    if (select cerrado from public.grupos where id = e.grupo) then
        raise exception 'este grupo está cerrado';
    end if;
    if (select oculto from public.grupo_mensajes where id = e.mensaje) then
        raise exception 'esa encuesta está oculta por reportes';
    end if;
    if not public.grupo_encuesta_abierta(e) then
        raise exception 'esta encuesta ya cerró';
    end if;
    select coalesce(array_agg(distinct o order by o), '{}') into elegidas
      from unnest(coalesce(p_opciones, '{}'::int[])) o where o is not null;
    n := jsonb_array_length(e.opciones);
    if exists (select 1 from unnest(elegidas) o where o < 0 or o >= n) then
        raise exception 'esa opción no existe';
    end if;
    if not e.varias and cardinality(elegidas) > 1 then
        raise exception 'en esta encuesta se elige una sola opción';
    end if;
    -- un voto a la vez por persona y encuesta (dos toques seguidos no dejan dos votos)
    perform pg_advisory_xact_lock(hashtext('encuesta-' || e.mensaje::text), hashtext(yo::text));
    delete from public.grupo_encuesta_votos where encuesta = e.mensaje and user_id = yo;
    insert into public.grupo_encuesta_votos (encuesta, opcion, user_id)
    select e.mensaje, o, yo from unnest(elegidas) o;
    perform public.grupo_avisar(e.grupo, 'encuesta', jsonb_build_object('id', e.mensaje));
    return public.grupo_encuesta_json(e);
end $$;

-- ---------------------------------------------------------------- cerrar antes de tiempo
drop function if exists public.grupo_encuesta_cerrar(bigint);
create function public.grupo_encuesta_cerrar(p_encuesta bigint)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    e public.grupo_encuestas := public.grupo_encuesta_visible(p_encuesta);
    r text := public.grupo_rol_de(e.grupo, yo);
begin
    if not coalesce(e.autor = yo or r in ('dueno', 'moderador') or public.grupo_moderador_caudal(), false) then
        raise exception 'solo quien hizo la encuesta o quien modera el grupo la puede cerrar';
    end if;
    if public.grupo_encuesta_abierta(e) then
        update public.grupo_encuestas set cerrada = now(), cerrada_por = yo
         where mensaje = e.mensaje returning * into e;
        perform public.grupo_avisar(e.grupo, 'encuesta', jsonb_build_object('id', e.mensaje));
    end if;
    return public.grupo_encuesta_json(e);
end $$;

-- ---------------------------------------------------------------- permisos
revoke execute on function public.grupo_encuesta_json(public.grupo_encuestas),
    public.grupo_encuesta_visible(bigint), public.grupo_encuesta_opcion(jsonb, int),
    public.grupo_encuesta_texto(text, jsonb), public.grupo_encuesta_abierta(public.grupo_encuestas)
    from public, anon, authenticated;

revoke execute on function public.grupo_encuesta_crear(uuid, text, jsonb, boolean, boolean, int),
    public.grupo_encuestas_ver(uuid, bigint[]), public.grupo_encuesta_votar(bigint, int[]),
    public.grupo_encuesta_cerrar(bigint)
    from public, anon;
grant execute on function public.grupo_encuesta_crear(uuid, text, jsonb, boolean, boolean, int),
    public.grupo_encuestas_ver(uuid, bigint[]), public.grupo_encuesta_votar(bigint, int[]),
    public.grupo_encuesta_cerrar(bigint)
    to authenticated;
