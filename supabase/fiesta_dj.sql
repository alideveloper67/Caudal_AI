-- ================================================================ Caudal: Fiesta DJ (amplía fiesta.sql)
-- Lo nuevo de la «Fiesta por QR»:
--   · Aprobar pedidos: si el anfitrión lo enciende, lo que piden los invitados queda «esperando» hasta
--     que lo apruebe (entra a la cola) o lo rechace. Al apagarlo, lo que esperaba entra solo a la cola.
--   · Orden de DJ: el aparato del anfitrión ordena la cola por tempo, tonalidad y energía (la misma
--     cuenta de los Platos y del mezclador, con los votos como empujón) y la guarda con fiesta_orden;
--     así suena en ese orden y todos los invitados lo ven igual.
--   · Sin repetir: una canción que ya sonó en la fiesta no se puede volver a pedir.
--   · Datos de ritmo: quien pide desde la app de Caudal manda el tempo, la energía y la tonalidad que
--     ya midió su aparato (opcional; la web no los tiene). El anfitrión usa primero los suyos.
--   · Contra el abuso: 3 pedidos por minuto por invitado, 3 rechazos y ese invitado ya no pide más
--     (sí vota), nombres y títulos filtrados (palabrotas tapadas, enlaces fuera), los pedidos sin
--     respuesta caducan a los 30 minutos y la fiesta entera a las 12 horas (el anfitrión la alarga).
--
-- Se pega entero en el SQL Editor de Supabase DESPUÉS de fiesta.sql. Se puede repetir.
-- Si algún día se vuelve a pegar fiesta.sql, hay que pegar ESTE archivo otra vez justo después
-- (fiesta.sql reescribe fiesta_ver, fiesta_anadir, fiesta_tomar... con su versión sin lo de aquí).
--
-- Las reglas de seguridad son las de fiesta.sql: nadie lee las tablas, todo entra por funciones,
-- el anfitrión se identifica con su clave secreta y cada invitado con su token (solo su md5).

-- ---------------------------------------------------------------- columnas nuevas
alter table public.fiestas add column if not exists aprobar  boolean not null default false;
alter table public.fiestas add column if not exists orden_dj boolean not null default false;
alter table public.fiestas add column if not exists caduca   timestamptz;
update public.fiestas set caduca = creada + interval '12 hours' where caduca is null;
alter table public.fiestas alter column caduca set default (now() + interval '12 hours');

alter table public.fiesta_canciones add column if not exists bpm numeric
    check (bpm is null or bpm between 40 and 240);
alter table public.fiesta_canciones add column if not exists energia numeric
    check (energia is null or energia between 0 and 1);
alter table public.fiesta_canciones add column if not exists camelot text
    check (camelot is null or camelot ~ '^(1[0-2]|[1-9])[AB]$');
alter table public.fiesta_canciones add column if not exists tono_conf numeric
    check (tono_conf is null or tono_conf between 0 and 1);
alter table public.fiesta_canciones add column if not exists puesto int;           -- orden de DJ (1 = la siguiente)
alter table public.fiesta_canciones add column if not exists motivo text not null default ''
    check (motivo in ('', 'rechazada', 'caducada'));

-- los estados nuevos: pendiente (espera la aprobación) y rechazada
alter table public.fiesta_canciones drop constraint if exists fiesta_canciones_estado_check;
alter table public.fiesta_canciones add constraint fiesta_canciones_estado_check
    check (estado in ('pendiente', 'cola', 'sonando', 'sonada', 'quitada', 'rechazada'));

-- una canción no puede estar dos veces esperando, en la cola o sonando
drop index if exists public.fiesta_canciones_sin_repetir;
create unique index if not exists fiesta_canciones_sin_repetir
    on public.fiesta_canciones (codigo, video_id) where estado in ('pendiente', 'cola', 'sonando');
create index if not exists fiesta_canciones_recientes on public.fiesta_canciones (codigo, invitado, anadida);

-- ---------------------------------------------------------------- ayudas internas
-- Minutos que espera un pedido sin respuesta antes de caducar.
create or replace function public.fiesta_minutos_pedido()
returns int language sql immutable set search_path = public as $$ select 30 $$;

-- Lo que se tapa en nombres y títulos (fragmentos de expresión regular, palabras enteras).
create or replace function public.fiesta_palabrotas()
returns text[] language sql immutable set search_path = public as $$
    select array[
        'put[ao]s?', 'putit[ao]s?', 'mierdas?', 'pendej[ao]s?', 'cabr[oó]n(es|a|as)?', 'vergas?',
        'chinga[a-záéíóúñ]*', 'cojud[ao]s?', 'huev[oó]n(es|a|as)?', 'webon(es|a|as)?', 'conchatumadre',
        'concha +(de +)?tu +madre', 'ctm', 'csm', 'ptm', 'hdp', 'hijueputa', 'maric[oó]n(es|a|as)?',
        'maric[ao]s?', 'perras?', 'zorras?', 'imb[eé]cil(es)?', 'est[uú]pid[ao]s?', 'idiotas?',
        'malparid[ao]s?', 'gonorreas?', 'culer[ao]s?', 'culos?', 'tetas?', 'pinga', 'mongol[ao]?s?',
        'retrasad[ao]s?', 'subnormal(es)?', 'fuck[a-z]*', 'shit[a-z]*', 'bitch[a-z]*', 'cunt[a-z]*',
        'dicks?', 'puss(y|ies)', 'whores?', 'slut[a-z]*', 'nigg[a-z]*', 'fag[a-z]*', 'retard[a-z]*',
        'nazis?', 'hitler', 'porn[a-z]*', 'xxx']::text[];
$$;

-- Texto limpio para enseñar a todos: sin controles, sin enlaces y con las palabrotas tapadas.
create or replace function public.fiesta_filtrar(p text, p_largo int)
returns text language plpgsql immutable set search_path = public as $$
declare
    t text := public.fiesta_texto(p, 400);
    w text;
begin
    t := regexp_replace(t, '(https?://|www\.)[^[:space:]]*', ' ', 'gi');
    t := regexp_replace(t, '[[:alnum:]_-]+\.(com|net|org|pe|io|ly|me|xyz|info|link|site|app|gg|tv)(/[^[:space:]]*)?', ' ', 'gi');
    foreach w in array public.fiesta_palabrotas() loop
        t := regexp_replace(t, '\m(' || w || ')\M', '***', 'gi');
    end loop;
    return left(btrim(regexp_replace(t, '[[:space:]]{2,}', ' ', 'g')), p_largo);
end $$;

-- Un número de la app dentro de [lo, hi], o null.
create or replace function public.fiesta_rango(p jsonb, p_lo numeric, p_hi numeric)
returns numeric language plpgsql immutable set search_path = public as $$
declare n numeric;
begin
    if p is null or jsonb_typeof(p) <> 'number' then return null; end if;
    n := (p #>> '{}')::numeric;
    if n < p_lo or n > p_hi then return null; end if;
    return round(n, 3);
end $$;

-- ¿Sigue abierta? (cerrada a mano o pasaron sus horas)
create or replace function public.fiesta_viva(f public.fiestas)
returns boolean language sql stable set search_path = public as $$
    select f.abierta and (f.caduca is null or f.caduca > now());
$$;

-- ¿Este pedido aún espera respuesta? (los de hace más de 30 min caducaron, aunque no se hayan marcado)
create or replace function public.fiesta_espera(c public.fiesta_canciones)
returns boolean language sql stable set search_path = public as $$
    select c.estado = 'pendiente'
       and c.anadida > clock_timestamp() - make_interval(mins => public.fiesta_minutos_pedido());
$$;

-- Marca como caducados los pedidos viejos de una fiesta.
create or replace function public.fiesta_caducar(p_codigo text)
returns int language plpgsql volatile security definer set search_path = public as $$
declare n int;
begin
    update public.fiesta_canciones set estado = 'rechazada', motivo = 'caducada', cambio = clock_timestamp()
     where codigo = p_codigo and estado = 'pendiente'
       and anadida <= clock_timestamp() - make_interval(mins => public.fiesta_minutos_pedido());
    get diagnostics n = row_count;
    return n;
end $$;

-- La fiesta abierta (y no caducada) con ese código, bloqueada para cambiarla.
create or replace function public.fiesta_abierta(p_codigo text)
returns public.fiestas language plpgsql volatile security definer set search_path = public as $$
declare f public.fiestas;
begin
    select * into f from public.fiestas where codigo = public.fiesta_normalizar(p_codigo) for update;
    if not found then raise exception 'Esa fiesta no existe. Revisa el código o vuelve a escanear el QR.'; end if;
    if not f.abierta then raise exception 'Esta fiesta ya terminó: el anfitrión la cerró.'; end if;
    if f.caduca is not null and f.caduca <= now() then
        raise exception 'Esta fiesta ya terminó: pasaron sus 12 horas.';
    end if;
    return f;
end $$;

-- Una canción como la devuelven las funciones (sin la huella del invitado).
create or replace function public.fiesta_cancion_json(c public.fiesta_canciones, p_huella text)
returns jsonb language sql stable security definer set search_path = public as $$
    select jsonb_build_object(
        'id', c.id, 'video_id', c.video_id, 'titulo', c.titulo, 'artista', c.artista,
        'miniatura', c.miniatura, 'duracion', c.duracion, 'nombre', c.nombre,
        'votos', c.votos,
        'estado', case when c.estado = 'pendiente' and not public.fiesta_espera(c) then 'rechazada' else c.estado end,
        'motivo', case when c.estado = 'pendiente' and not public.fiesta_espera(c) then 'caducada' else c.motivo end,
        'puesto', c.puesto,
        'bpm', c.bpm, 'energia', c.energia, 'camelot', c.camelot, 'tono_conf', c.tono_conf,
        'de_anfitrion', c.invitado = 'anfitrion',
        'mia', p_huella is not null and c.invitado = p_huella,
        'vote', p_huella is not null and exists (
            select 1 from public.fiesta_votos v where v.cancion = c.id and v.invitado = p_huella));
$$;

-- Todo lo de una fiesta. p_huella: la del invitado que mira (o null). p_anfitrion: añade los
-- pedidos que esperan aprobación (solo para quien tiene la clave). null si el código no existe.
create or replace function public.fiesta_estado(p_codigo text, p_huella text, p_anfitrion boolean)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    f public.fiestas;
    h text := p_huella;
begin
    select * into f from public.fiestas where codigo = public.fiesta_normalizar(p_codigo);
    if not found then return null; end if;
    return jsonb_build_object(
        'codigo', f.codigo,
        'nombre', f.nombre,
        'abierta', public.fiesta_viva(f),
        'caducada', f.abierta and not public.fiesta_viva(f),
        'limite', f.limite,
        'aprobar', f.aprobar,
        'orden_dj', f.orden_dj,
        'caduca', case when f.caduca is null then null else (extract(epoch from f.caduca) * 1000)::bigint end,
        'minutos_pedido', public.fiesta_minutos_pedido(),
        'version', f.version,
        'sonando', f.sonando,
        'ahora', (extract(epoch from clock_timestamp()) * 1000)::bigint,
        'invitados', (select count(*) from public.fiesta_invitados i where i.codigo = f.codigo),
        'mias', case when h is null then 0 else
            (select count(*) from public.fiesta_canciones c
              where c.codigo = f.codigo and c.invitado = h
                and (c.estado in ('cola', 'sonando', 'sonada') or public.fiesta_espera(c))) end,
        'rechazos', case when h is null then 0 else
            (select count(*) from public.fiesta_canciones c
              where c.codigo = f.codigo and c.invitado = h and c.estado = 'rechazada' and c.motivo = 'rechazada') end,
        'esperando', (select count(*) from public.fiesta_canciones c where c.codigo = f.codigo and public.fiesta_espera(c)),
        -- en el orden en que sonarán: con orden de DJ, por su puesto; si no (o sin puesto), más votos primero
        'cola', coalesce((select jsonb_agg(public.fiesta_cancion_json(c, h)
                                           order by case when f.orden_dj then coalesce(c.puesto, 1000000) else 0 end,
                                                    c.votos desc, c.anadida, c.id)
                            from public.fiesta_canciones c where c.codigo = f.codigo and c.estado = 'cola'), '[]'::jsonb),
        -- lo último primero (la que suena, si hay, va la primera)
        'sonadas', coalesce((select jsonb_agg(x.j order by x.ahora desc, x.cambio desc, x.id desc) from (
                                select public.fiesta_cancion_json(c, h) as j, c.cambio, c.id, c.estado = 'sonando' as ahora
                                  from public.fiesta_canciones c
                                 where c.codigo = f.codigo and c.estado in ('sonando', 'sonada')
                                 order by c.estado = 'sonando' desc, c.cambio desc, c.id desc limit 15) x), '[]'::jsonb),
        -- lo que pidió quien mira y aún no está en la cola (esperando o rechazado), lo último primero
        'mis_pedidos', case when h is null then '[]'::jsonb else coalesce((
                            select jsonb_agg(x.j order by x.anadida desc, x.id desc) from (
                                select public.fiesta_cancion_json(c, h) as j, c.anadida, c.id
                                  from public.fiesta_canciones c
                                 where c.codigo = f.codigo and c.invitado = h and c.estado in ('pendiente', 'rechazada')
                                 order by c.anadida desc, c.id desc limit 10) x), '[]'::jsonb) end,
        'pendientes', case when not coalesce(p_anfitrion, false) then null else coalesce((
                            select jsonb_agg(public.fiesta_cancion_json(c, null) order by c.anadida, c.id)
                              from public.fiesta_canciones c
                             where c.codigo = f.codigo and public.fiesta_espera(c)), '[]'::jsonb) end
    );
end $$;

-- ---------------------------------------------------------------- leer
-- Lo que ve un invitado (o cualquiera con el código). null si el código no existe.
create or replace function public.fiesta_ver(p_codigo text, p_invitado text default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
    return public.fiesta_estado(p_codigo,
        case when p_invitado is not null and p_invitado ~ '^[A-Za-z0-9_-]{16,64}$'
             then md5('fiesta:' || p_invitado) end,
        false);
end $$;

-- Lo que ve el anfitrión: lo mismo más los pedidos que esperan su aprobación.
create or replace function public.fiesta_ver_anfitrion(p_codigo text, p_clave text)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare f public.fiestas;
begin
    f := public.fiesta_de_anfitrion(p_codigo, p_clave);
    if public.fiesta_caducar(f.codigo) > 0 then perform public.fiesta_tocar(f.codigo); end if;
    return public.fiesta_estado(f.codigo, null, true);
end $$;

-- ---------------------------------------------------------------- anfitrión
-- Crear: igual que en fiesta.sql, con el nombre filtrado y las 12 horas de vida.
create or replace function public.fiesta_crear(p_nombre text default null, p_limite int default 5)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    cod text;
    clave text := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
    nombre text := public.fiesta_filtrar(p_nombre, 60);
    intentos int := 0;
begin
    delete from public.fiestas where actividad < now() - interval '24 hours';
    if (select count(*) from public.fiestas where creada > now() - interval '1 hour') >= 300 then
        raise exception 'Ahora mismo hay demasiadas fiestas nuevas. Prueba de nuevo en unos minutos.';
    end if;
    if p_limite is null or p_limite < 0 or p_limite > 50 then
        raise exception 'El límite por invitado va de 0 (sin límite) a 50 canciones.';
    end if;
    loop
        cod := public.fiesta_nuevo_codigo();
        exit when not exists (select 1 from public.fiestas where codigo = cod);
        intentos := intentos + 1;
        if intentos > 20 then raise exception 'No se pudo crear la fiesta. Vuelve a intentarlo.'; end if;
    end loop;
    insert into public.fiestas (codigo, clave_md5, anfitrion, nombre, limite, caduca)
    values (cod, md5(clave), auth.uid(), case when nombre = '' then 'Fiesta' else nombre end, p_limite,
            now() + interval '12 hours');
    return jsonb_build_object('codigo', cod, 'clave', clave);
end $$;

-- Las que ya había, devolviendo ahora lo que ve el anfitrión.
create or replace function public.fiesta_quitar(p_codigo text, p_clave text, p_cancion bigint)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare f public.fiestas;
begin
    f := public.fiesta_de_anfitrion(p_codigo, p_clave);
    update public.fiesta_canciones set estado = 'quitada', puesto = null, cambio = clock_timestamp()
     where id = p_cancion and codigo = f.codigo and estado = 'cola';
    if not found then raise exception 'Esa canción ya no está en la cola.'; end if;
    perform public.fiesta_tocar(f.codigo);
    return public.fiesta_estado(f.codigo, null, true);
end $$;

create or replace function public.fiesta_limite(p_codigo text, p_clave text, p_limite int)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare f public.fiestas;
begin
    f := public.fiesta_de_anfitrion(p_codigo, p_clave);
    if p_limite is null or p_limite < 0 or p_limite > 50 then
        raise exception 'El límite por invitado va de 0 (sin límite) a 50 canciones.';
    end if;
    update public.fiestas set limite = p_limite where codigo = f.codigo;
    perform public.fiesta_tocar(f.codigo);
    return public.fiesta_estado(f.codigo, null, true);
end $$;

create or replace function public.fiesta_renombrar(p_codigo text, p_clave text, p_nombre text)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare f public.fiestas; n text := public.fiesta_filtrar(p_nombre, 60);
begin
    f := public.fiesta_de_anfitrion(p_codigo, p_clave);
    update public.fiestas set nombre = case when n = '' then 'Fiesta' else n end where codigo = f.codigo;
    perform public.fiesta_tocar(f.codigo);
    return public.fiesta_estado(f.codigo, null, true);
end $$;

create or replace function public.fiesta_cerrar(p_codigo text, p_clave text)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare f public.fiestas;
begin
    f := public.fiesta_de_anfitrion(p_codigo, p_clave);
    if f.abierta then
        update public.fiestas set abierta = false, cerrada = now(), sonando = null where codigo = f.codigo;
        update public.fiesta_canciones set estado = 'sonada', cambio = clock_timestamp()
         where codigo = f.codigo and estado = 'sonando';
        update public.fiesta_canciones set estado = 'rechazada', motivo = 'caducada', cambio = clock_timestamp()
         where codigo = f.codigo and estado = 'pendiente';
        perform public.fiesta_tocar(f.codigo);
    end if;
    return public.fiesta_estado(f.codigo, null, true);
end $$;

-- Encender o apagar «aprobar pedidos» y el «orden de DJ» (null = no se toca).
-- Al apagar la aprobación, lo que esperaba entra a la cola. Al apagar el orden de DJ, se olvidan los puestos.
create or replace function public.fiesta_ajustes(p_codigo text, p_clave text,
                                                 p_aprobar boolean default null, p_orden_dj boolean default null)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare f public.fiestas;
begin
    f := public.fiesta_de_anfitrion(p_codigo, p_clave);
    perform public.fiesta_caducar(f.codigo);
    if p_aprobar is not null and p_aprobar <> f.aprobar then
        update public.fiestas set aprobar = p_aprobar where codigo = f.codigo;
        if not p_aprobar then
            update public.fiesta_canciones set estado = 'cola', cambio = clock_timestamp()
             where codigo = f.codigo and estado = 'pendiente';
        end if;
    end if;
    if p_orden_dj is not null and p_orden_dj <> f.orden_dj then
        update public.fiestas set orden_dj = p_orden_dj where codigo = f.codigo;
        if not p_orden_dj then
            update public.fiesta_canciones set puesto = null where codigo = f.codigo and puesto is not null;
        end if;
    end if;
    perform public.fiesta_tocar(f.codigo);
    return public.fiesta_estado(f.codigo, null, true);
end $$;

-- Aprobar (true) o rechazar (false) un pedido que espera.
create or replace function public.fiesta_decidir(p_codigo text, p_clave text, p_cancion bigint, p_aprobar boolean)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    f public.fiestas;
    c public.fiesta_canciones;
begin
    f := public.fiesta_de_anfitrion(p_codigo, p_clave);
    perform public.fiesta_caducar(f.codigo);
    select * into c from public.fiesta_canciones where id = p_cancion and codigo = f.codigo for update;
    if not found or c.estado not in ('pendiente', 'rechazada') then
        raise exception 'Ese pedido ya no está esperando.';
    end if;
    if c.estado = 'rechazada' then
        raise exception 'Ese pedido ya caducó o se rechazó: pasaron más de % minutos.', public.fiesta_minutos_pedido();
    end if;
    if coalesce(p_aprobar, false) then
        update public.fiesta_canciones set estado = 'cola', cambio = clock_timestamp() where id = c.id;
    else
        update public.fiesta_canciones set estado = 'rechazada', motivo = 'rechazada', cambio = clock_timestamp()
         where id = c.id;
    end if;
    perform public.fiesta_tocar(f.codigo);
    return public.fiesta_estado(f.codigo, null, true);
end $$;

-- Aprueba todos los pedidos que esperan.
create or replace function public.fiesta_aprobar_todos(p_codigo text, p_clave text)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare f public.fiestas;
begin
    f := public.fiesta_de_anfitrion(p_codigo, p_clave);
    perform public.fiesta_caducar(f.codigo);
    update public.fiesta_canciones set estado = 'cola', cambio = clock_timestamp()
     where codigo = f.codigo and estado = 'pendiente';
    perform public.fiesta_tocar(f.codigo);
    return public.fiesta_estado(f.codigo, null, true);
end $$;

-- El orden de DJ que calculó el aparato del anfitrión: p_ids en el orden en que deben sonar
-- (las de la cola que no estén van detrás, por votos). Enciende el orden de DJ si estaba apagado.
create or replace function public.fiesta_orden(p_codigo text, p_clave text, p_ids bigint[])
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare f public.fiestas;
begin
    f := public.fiesta_de_anfitrion(p_codigo, p_clave);
    if cardinality(coalesce(p_ids, '{}'::bigint[])) > 300 then
        raise exception 'Demasiadas canciones para ordenar.';
    end if;
    update public.fiestas set orden_dj = true where codigo = f.codigo and not orden_dj;
    update public.fiesta_canciones c set puesto = x.n
      from (select id, min(n)::int as n from unnest(coalesce(p_ids, '{}'::bigint[])) with ordinality as u(id, n)
             group by id) x
     where c.codigo = f.codigo and c.estado = 'cola' and c.id = x.id
       and c.puesto is distinct from x.n;
    update public.fiesta_canciones set puesto = null
     where codigo = f.codigo and estado = 'cola' and puesto is not null
       and not (id = any (coalesce(p_ids, '{}'::bigint[])));
    perform public.fiesta_tocar(f.codigo);
    return public.fiesta_estado(f.codigo, null, true);
end $$;

-- Alarga la fiesta 12 horas desde ahora.
create or replace function public.fiesta_alargar(p_codigo text, p_clave text)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare f public.fiestas;
begin
    f := public.fiesta_de_anfitrion(p_codigo, p_clave);
    if not f.abierta then raise exception 'Esta fiesta ya está cerrada.'; end if;
    update public.fiestas set caduca = now() + interval '12 hours' where codigo = f.codigo;
    perform public.fiesta_tocar(f.codigo);
    return public.fiesta_estado(f.codigo, null, true);
end $$;

-- La siguiente: la primera de la cola (por su puesto de DJ, o la más votada) pasa a «sonando».
create or replace function public.fiesta_tomar(p_codigo text, p_clave text)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    f public.fiestas;
    c public.fiesta_canciones;
begin
    f := public.fiesta_de_anfitrion(p_codigo, p_clave);
    if not public.fiesta_viva(f) then return null; end if;
    perform public.fiesta_caducar(f.codigo);
    select * into c from public.fiesta_canciones
     where codigo = f.codigo and estado = 'cola'
     order by case when f.orden_dj then coalesce(puesto, 1000000) else 0 end, votos desc, anadida, id
     limit 1 for update;
    if not found then return null; end if;
    update public.fiesta_canciones set estado = 'sonada', cambio = clock_timestamp()
     where codigo = f.codigo and estado = 'sonando';
    update public.fiesta_canciones set estado = 'sonando', puesto = null, cambio = clock_timestamp()
     where id = c.id returning * into c;
    perform public.fiesta_tocar(f.codigo);
    return public.fiesta_cancion_json(c, null);
end $$;

-- Lo que suena en el aparato del anfitrión (igual que en fiesta.sql; devuelve lo que ve el anfitrión).
create or replace function public.fiesta_sonando(p_codigo text, p_clave text, p_pista jsonb)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    f public.fiestas;
    s jsonb := null;
    vid text;
    fid bigint;
    ahora bigint := (extract(epoch from clock_timestamp()) * 1000)::bigint;
begin
    f := public.fiesta_de_anfitrion(p_codigo, p_clave);
    if not public.fiesta_viva(f) then return public.fiesta_estado(f.codigo, null, true); end if;
    if p_pista is not null and jsonb_typeof(p_pista) = 'object' then
        vid := p_pista ->> 'video_id';
        if vid is not null and vid !~ '^[A-Za-z0-9_-]{11}$' then vid := null; end if;
        begin fid := (p_pista ->> 'fiesta_id')::bigint; exception when others then fid := null; end;
        s := jsonb_build_object(
            'video_id', coalesce(vid, ''),
            'titulo', public.fiesta_filtrar(p_pista ->> 'titulo', 200),
            'artista', public.fiesta_filtrar(p_pista ->> 'artista', 200),
            'miniatura', case when (p_pista ->> 'miniatura') ~ '^https://[^[:space:]"''<>]+$' and length(p_pista ->> 'miniatura') <= 500
                              then p_pista ->> 'miniatura' else '' end,
            'duracion', least(86400, public.fiesta_numero(p_pista ->> 'duracion'))::int,
            'pos_ms', public.fiesta_numero(p_pista ->> 'pos_ms')::bigint,
            'pausa', (p_pista -> 'pausa') = 'true'::jsonb,
            't', ahora);
        if fid is not null and not exists (select 1 from public.fiesta_canciones
                                            where id = fid and codigo = f.codigo and estado in ('cola', 'sonando')) then
            fid := null;
        end if;
        if fid is null and vid is not null then
            select id into fid from public.fiesta_canciones
             where codigo = f.codigo and video_id = vid and estado in ('cola', 'sonando') limit 1;
        end if;
        if fid is not null then
            s := s || jsonb_build_object('fiesta_id', fid,
                'nombre', (select nombre from public.fiesta_canciones where id = fid));
        end if;
    end if;
    update public.fiesta_canciones set estado = 'sonada', cambio = clock_timestamp()
     where codigo = f.codigo and estado = 'sonando' and (fid is null or id <> fid);
    if fid is not null then
        update public.fiesta_canciones set estado = 'sonando', puesto = null, cambio = clock_timestamp()
         where id = fid and estado = 'cola';
    end if;
    update public.fiestas set sonando = s where codigo = f.codigo;
    perform public.fiesta_tocar(f.codigo);
    return public.fiesta_estado(f.codigo, null, true);
end $$;

-- ---------------------------------------------------------------- invitados
-- Entrar (o cambiar el nombre). El nombre se filtra.
create or replace function public.fiesta_entrar(p_codigo text, p_invitado text, p_nombre text default null)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    f public.fiestas;
    h text := public.fiesta_huella(p_invitado);
    n text := public.fiesta_filtrar(p_nombre, 30);
begin
    f := public.fiesta_abierta(p_codigo);
    if not exists (select 1 from public.fiesta_invitados where codigo = f.codigo and invitado = h) then
        if (select count(*) from public.fiesta_invitados where codigo = f.codigo) >= 300 then
            raise exception 'Esta fiesta ya está llena (300 invitados).';
        end if;
        insert into public.fiesta_invitados (codigo, invitado, nombre) values (f.codigo, h, n);
        perform public.fiesta_tocar(f.codigo);
    elsif n <> '' then
        update public.fiesta_invitados set nombre = n where codigo = f.codigo and invitado = h and nombre <> n;
        if found then perform public.fiesta_tocar(f.codigo); end if;
    end if;
    return public.fiesta_ver(f.codigo, p_invitado);
end $$;

-- Pedir una canción. p_pista: {video_id, titulo, artista, miniatura, duracion} y, si viene de la app,
-- {bpm, energia, camelot, tono_conf}. Con «aprobar pedidos» queda esperando al anfitrión.
create or replace function public.fiesta_anadir(p_codigo text, p_invitado text, p_pista jsonb, p_nombre text default null)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    f public.fiestas;
    h text := public.fiesta_huella(p_invitado);
    vid text := p_pista ->> 'video_id';
    n text := public.fiesta_filtrar(p_nombre, 30);
    mias int;
    cam text := upper(btrim(coalesce(p_pista ->> 'camelot', '')));
begin
    f := public.fiesta_abierta(p_codigo);
    if p_pista is null or jsonb_typeof(p_pista) <> 'object' or vid is null or vid !~ '^[A-Za-z0-9_-]{11}$' then
        raise exception 'Esa canción no se puede añadir. Elige otra de la búsqueda.';
    end if;
    -- de uno en uno por invitado (dos toques seguidos no saltan los topes)
    perform pg_advisory_xact_lock(hashtext('fiesta-pedir-' || f.codigo), hashtext(h));
    perform public.fiesta_caducar(f.codigo);
    if exists (select 1 from public.fiesta_canciones where codigo = f.codigo and video_id = vid and estado = 'cola') then
        raise exception 'Esa canción ya está en la cola: vótala para que suene antes.';
    end if;
    if exists (select 1 from public.fiesta_canciones where codigo = f.codigo and video_id = vid and estado = 'pendiente') then
        raise exception 'Alguien ya la pidió: está esperando que el anfitrión la apruebe.';
    end if;
    if exists (select 1 from public.fiesta_canciones where codigo = f.codigo and video_id = vid and estado = 'sonando') then
        raise exception 'Esa canción está sonando ahora mismo.';
    end if;
    if exists (select 1 from public.fiesta_canciones where codigo = f.codigo and video_id = vid and estado = 'sonada') then
        raise exception 'Esa canción ya sonó en esta fiesta. Pide otra.';
    end if;
    if (select count(*) from public.fiesta_canciones
         where codigo = f.codigo and invitado = h and estado = 'rechazada' and motivo = 'rechazada') >= 3 then
        raise exception 'El anfitrión no aprobó 3 de tus pedidos: ya no puedes pedir más en esta fiesta, pero sí votar.';
    end if;
    if (select count(*) from public.fiesta_canciones
         where codigo = f.codigo and invitado = h and anadida > clock_timestamp() - interval '1 minute') >= 3 then
        raise exception 'Vas muy rápido: espera un minuto para pedir otra.';
    end if;
    if f.limite > 0 then
        select count(*) into mias from public.fiesta_canciones
         where codigo = f.codigo and invitado = h and estado in ('pendiente', 'cola', 'sonando', 'sonada');
        if mias >= f.limite then
            raise exception 'Ya pediste % %, que es el máximo de esta fiesta.', f.limite,
                case when f.limite = 1 then 'canción' else 'canciones' end;
        end if;
    end if;
    if (select count(*) from public.fiesta_canciones where codigo = f.codigo and estado in ('cola', 'pendiente')) >= 300 then
        raise exception 'La cola de la fiesta está llena. Espera a que suenen algunas.';
    end if;
    if not exists (select 1 from public.fiesta_invitados where codigo = f.codigo and invitado = h) then
        if (select count(*) from public.fiesta_invitados where codigo = f.codigo) >= 300 then
            raise exception 'Esta fiesta ya está llena (300 invitados).';
        end if;
        insert into public.fiesta_invitados (codigo, invitado, nombre) values (f.codigo, h, n);
    elsif n = '' then
        select nombre into n from public.fiesta_invitados where codigo = f.codigo and invitado = h;
    end if;
    insert into public.fiesta_canciones (codigo, video_id, titulo, artista, miniatura, duracion, invitado, nombre,
                                         estado, bpm, energia, camelot, tono_conf)
    values (f.codigo, vid,
            coalesce(nullif(public.fiesta_filtrar(p_pista ->> 'titulo', 200), ''), 'Sin título'),
            public.fiesta_filtrar(p_pista ->> 'artista', 200),
            case when (p_pista ->> 'miniatura') ~ '^https://[^[:space:]"''<>]+$' and length(p_pista ->> 'miniatura') <= 500 then p_pista ->> 'miniatura' else '' end,
            least(86400, public.fiesta_numero(p_pista ->> 'duracion'))::int,
            h, coalesce(n, ''),
            case when f.aprobar then 'pendiente' else 'cola' end,
            public.fiesta_rango(p_pista -> 'bpm', 40, 240),
            public.fiesta_rango(p_pista -> 'energia', 0, 1),
            case when cam ~ '^(1[0-2]|[1-9])[AB]$' then cam end,
            public.fiesta_rango(p_pista -> 'tono_conf', 0, 1));
    perform public.fiesta_tocar(f.codigo);
    return public.fiesta_ver(f.codigo, p_invitado);
end $$;

-- ---------------------------------------------------------------- permisos
revoke all on function public.fiesta_minutos_pedido() from public, anon, authenticated;
revoke all on function public.fiesta_palabrotas() from public, anon, authenticated;
revoke all on function public.fiesta_filtrar(text, int) from public, anon, authenticated;
revoke all on function public.fiesta_rango(jsonb, numeric, numeric) from public, anon, authenticated;
revoke all on function public.fiesta_viva(public.fiestas) from public, anon, authenticated;
revoke all on function public.fiesta_espera(public.fiesta_canciones) from public, anon, authenticated;
revoke all on function public.fiesta_caducar(text) from public, anon, authenticated;
revoke all on function public.fiesta_estado(text, text, boolean) from public, anon, authenticated;
revoke all on function public.fiesta_abierta(text) from public, anon, authenticated;
revoke all on function public.fiesta_cancion_json(public.fiesta_canciones, text) from public, anon, authenticated;

grant execute on function public.fiesta_ver(text, text) to anon, authenticated;
grant execute on function public.fiesta_crear(text, int) to anon, authenticated;
grant execute on function public.fiesta_ver_anfitrion(text, text) to anon, authenticated;
grant execute on function public.fiesta_quitar(text, text, bigint) to anon, authenticated;
grant execute on function public.fiesta_limite(text, text, int) to anon, authenticated;
grant execute on function public.fiesta_renombrar(text, text, text) to anon, authenticated;
grant execute on function public.fiesta_cerrar(text, text) to anon, authenticated;
grant execute on function public.fiesta_ajustes(text, text, boolean, boolean) to anon, authenticated;
grant execute on function public.fiesta_decidir(text, text, bigint, boolean) to anon, authenticated;
grant execute on function public.fiesta_aprobar_todos(text, text) to anon, authenticated;
grant execute on function public.fiesta_orden(text, text, bigint[]) to anon, authenticated;
grant execute on function public.fiesta_alargar(text, text) to anon, authenticated;
grant execute on function public.fiesta_tomar(text, text) to anon, authenticated;
grant execute on function public.fiesta_sonando(text, text, jsonb) to anon, authenticated;
grant execute on function public.fiesta_entrar(text, text, text) to anon, authenticated;
grant execute on function public.fiesta_anadir(text, text, jsonb, text) to anon, authenticated;
