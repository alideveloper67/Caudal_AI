-- ================================================================ Caudal: logros sociales
-- Logros que salen de lo que pasa en el servidor (no del equipo): amigos, historias vistas, días
-- seguidos compartiendo música, reacciones a la nota, la primera encuesta, dedicatorias en el mural.
--
--   «Primer amigo» · «Círculo musical» (10 amigos) · «En el aire» (primera historia)
--   «Primer público» (una historia vista por 10) · «Escenario lleno» (una historia vista por 50)
--   «Compartir es vivir» (3 días seguidos compartiendo) · «Semana compartida» (7 días seguidos)
--   «Nota aplaudida» (20 reacciones a una nota) · «Primera encuesta» · «Mural con cariño»
--   (5 amigos distintos te dedicaron canciones)
--
-- Por qué nadie se los puede inventar:
--   · Los cuentan DISPARADORES en las tablas de siempre (amistades, historias, historias_vistas,
--     notas_perfil, notas_reacciones, grupo_encuestas, mensajes, grupo_mensajes, mural_perfil). Esas
--     filas solo las crean las funciones que ya validan (amistad aceptada, visibilidad, bloqueos...).
--   · Lo conseguido vive en logros_sociales, que nadie lee ni escribe desde la app.
--   · Las claves «soc_...» de la tabla logros (la que sincronizan el teléfono y la PC) las pone SIEMPRE
--     el servidor: un disparador en logros quita las que mande una app y vuelve a poner las de verdad
--     (con su fecha), y saca de la vitrina las que no se consiguieron. Así se ven en el perfil
--     (logros_de: vitrina y total) con las mismas reglas de privacidad de siempre.
--   · Con un bloqueo de por medio no cuenta nada: ni vistas, ni reacciones, ni amistad, ni mural.
--   · Si un disparador fallara, la acción de la persona sigue igual (los logros nunca rompen nada).
--
--   logros_sociales_revisar()  repasa lo de quien llama (amigos, historias vigentes, nota, mural y, la
--                              primera vez, los días que ya compartió) y devuelve
--                              {contadores, racha_compartir_actual, desbloqueados}
--
-- Se pega en el SQL Editor de Supabase DESPUÉS de logros.sql, perfil_social.sql, historias.sql,
-- grupos.sql y grupos_encuestas.sql. Se puede repetir sin romper nada. Solo AÑADE: no cambia ninguna
-- función ni tabla que ya exista.
-- Las pruebas están en supabase/pruebas/logros_sociales.prueba.mjs.

-- ---------------------------------------------------------------- catálogo
-- El mismo catálogo vive en la app (lib/nucleo/logros.dart) y en el escritorio (logros.py), con
-- categoría «social». Las métricas son las claves de contadores.
create or replace function public.logros_sociales_catalogo()
returns table (clave text, metrica text, meta int) language sql immutable as $$
    values ('soc_amigo_1', 'amigos', 1),
           ('soc_amigos_10', 'amigos', 10),
           ('soc_historia_1', 'historias', 1),
           ('soc_historia_10', 'historia_vistas', 10),
           ('soc_historia_50', 'historia_vistas', 50),
           ('soc_comparte_3', 'racha_compartir', 3),
           ('soc_comparte_7', 'racha_compartir', 7),
           ('soc_nota_20', 'nota_reacciones', 20),
           ('soc_encuesta_1', 'encuestas', 1),
           ('soc_mural_5', 'mural', 5)
$$;

-- ---------------------------------------------------------------- tabla
create table if not exists public.logros_sociales (
    user_id         uuid primary key references auth.users (id) on delete cascade,
    -- {"amigos": 12, "historias": 3, "historia_vistas": 41, "racha_compartir": 4, ...}: el MAYOR visto
    contadores      jsonb not null default '{}'::jsonb,
    -- días (aaaa-mm-dd, hora de Lima) en que compartió música; los 60 más recientes
    dias_compartir  text[] not null default '{}',
    -- {"soc_amigo_1": 1764600000, ...}: cuándo se consiguió cada uno (segundos desde 1970)
    desbloqueados   jsonb not null default '{}'::jsonb,
    -- ya se repasó lo de antes de existir estos logros (días compartidos)
    repasado        boolean not null default false,
    actualizado     timestamptz not null default now()
);
alter table public.logros_sociales enable row level security;
revoke all on public.logros_sociales from anon, authenticated;

-- ---------------------------------------------------------------- cuentas internas
-- Días seguidos más largos en una lista de fechas aaaa-mm-dd.
create or replace function public.logros_sociales_racha(p_dias text[])
returns int language sql immutable as $$
    select coalesce(max(n), 0)::int from (
        select count(*) as n from (
            select f, f - (row_number() over (order by f))::int as g
              from (select distinct d::date as f from unnest(coalesce(p_dias, '{}')) d
                     where d ~ '^\d{4}-\d{2}-\d{2}$') q) z
         group by g) w;
$$;

-- Días seguidos que terminan hoy o ayer (hora de Lima): la racha sigue viva hasta que acabe el día.
create or replace function public.logros_sociales_racha_actual(p_dias text[])
returns int language plpgsql stable as $$
declare
    hoy date := (now() at time zone 'America/Lima')::date;
    dia date;
    n int := 0;
    s text[] := coalesce(p_dias, '{}');
begin
    dia := case when to_char(hoy, 'YYYY-MM-DD') = any(s) then hoy else hoy - 1 end;
    while to_char(dia, 'YYYY-MM-DD') = any(s) loop
        n := n + 1;
        dia := dia - 1;
    end loop;
    return n;
end $$;

-- Pasa lo conseguido a la tabla de logros (la que ven el perfil y las apps). El disparador de abajo
-- hace el trabajo: aquí solo se toca la fila.
create or replace function public.logros_sociales_reflejar(p_user uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
    insert into public.logros (user_id) values (p_user) on conflict (user_id) do nothing;
    update public.logros set desbloqueados = desbloqueados where user_id = p_user;
end $$;

-- Desbloquea lo que ya se cumplió. Devuelve las claves nuevas.
create or replace function public.logros_sociales_otorgar(p_user uuid)
returns text[] language plpgsql security definer set search_path = public as $$
declare
    s public.logros_sociales;
    c record;
    nuevas text[] := '{}';
    desb jsonb;
    ahora bigint := floor(extract(epoch from now()))::bigint;
begin
    select * into s from public.logros_sociales where user_id = p_user for update;
    if s.user_id is null then return nuevas; end if;
    desb := coalesce(s.desbloqueados, '{}'::jsonb);
    for c in select * from public.logros_sociales_catalogo() loop
        if not desb ? c.clave and coalesce((s.contadores ->> c.metrica)::bigint, 0) >= c.meta then
            desb := desb || jsonb_build_object(c.clave, ahora);
            nuevas := nuevas || c.clave;
        end if;
    end loop;
    if cardinality(nuevas) > 0 then
        update public.logros_sociales set desbloqueados = desb, actualizado = now() where user_id = p_user;
        perform public.logros_sociales_reflejar(p_user);
    end if;
    return nuevas;
end $$;

-- Sube un contador a [p_valor] si es mayor (nunca baja: lo conseguido no se pierde) y revisa.
create or replace function public.logros_sociales_subir(p_user uuid, p_metrica text, p_valor bigint)
returns void language plpgsql security definer set search_path = public as $$
declare
    v bigint := least(greatest(coalesce(p_valor, 0), 0), 1000000000);
begin
    if p_user is null or p_metrica !~ '^[a-z_]{1,32}$' then return; end if;
    insert into public.logros_sociales (user_id) values (p_user) on conflict (user_id) do nothing;
    update public.logros_sociales
       set contadores = contadores || jsonb_build_object(p_metrica, v), actualizado = now()
     where user_id = p_user and coalesce((contadores ->> p_metrica)::bigint, 0) < v;
    if found then perform public.logros_sociales_otorgar(p_user); end if;
end $$;

-- Suma [p_n] a un contador (para lo que luego se borra: historias que caducan, encuestas...).
create or replace function public.logros_sociales_sumar(p_user uuid, p_metrica text, p_n int default 1)
returns void language plpgsql security definer set search_path = public as $$
declare actual bigint;
begin
    if p_user is null then return; end if;
    select coalesce((contadores ->> p_metrica)::bigint, 0) into actual from public.logros_sociales where user_id = p_user;
    perform public.logros_sociales_subir(p_user, p_metrica, coalesce(actual, 0) + greatest(coalesce(p_n, 0), 0));
end $$;

-- Hoy compartió música (historia, nota, encuesta, canción en un chat o un grupo, dedicatoria): anota el
-- día y la racha más larga.
create or replace function public.logros_sociales_compartio(p_user uuid, p_cuando timestamptz default now())
returns void language plpgsql security definer set search_path = public as $$
declare
    dia text := to_char((coalesce(p_cuando, now()) at time zone 'America/Lima')::date, 'YYYY-MM-DD');
    dias text[];
begin
    if p_user is null then return; end if;
    insert into public.logros_sociales (user_id) values (p_user) on conflict (user_id) do nothing;
    select dias_compartir into dias from public.logros_sociales where user_id = p_user for update;
    if dia = any(coalesce(dias, '{}')) then return; end if;
    select coalesce(array_agg(d order by d desc), '{}') into dias
      from (select distinct d from unnest(coalesce(dias, '{}') || dia) d order by d desc limit 60) q;
    update public.logros_sociales set dias_compartir = dias, actualizado = now() where user_id = p_user;
    perform public.logros_sociales_subir(p_user, 'racha_compartir', public.logros_sociales_racha(dias));
end $$;

-- Cuántos amigos tiene ahora (sin contar a nadie con un bloqueo de por medio).
create or replace function public.logros_sociales_amigos_de(p_user uuid)
returns int language sql stable security definer set search_path = public as $$
    select count(*)::int from public.amistades a
     where a.estado = 'aceptada' and p_user in (a.de, a.para)
       and not public.bloqueo_entre(a.de, a.para);
$$;

-- Personas que vieron esa historia (sin bloqueo con su dueño).
create or replace function public.logros_sociales_vistas_de(p_historia bigint, p_dueno uuid)
returns int language sql stable security definer set search_path = public as $$
    select count(*)::int from public.historias_vistas v
     where v.historia = p_historia and v.quien <> p_dueno and not public.bloqueo_entre(v.quien, p_dueno);
$$;

-- Reacciones a esa nota (sin bloqueo con su dueño).
create or replace function public.logros_sociales_reacciones_de(p_nota bigint, p_dueno uuid)
returns int language sql stable security definer set search_path = public as $$
    select count(*)::int from public.notas_reacciones r
     where r.nota = p_nota and r.quien <> p_dueno and not public.bloqueo_entre(r.quien, p_dueno);
$$;

-- Amigos distintos que le dedicaron algo en el mural (visible, sin bloqueo).
create or replace function public.logros_sociales_mural_de(p_user uuid)
returns int language sql stable security definer set search_path = public as $$
    select count(distinct m.autor)::int from public.mural_perfil m
     where m.perfil = p_user and not m.oculto and not public.bloqueo_entre(m.autor, p_user);
$$;

-- ---------------------------------------------------------------- el servidor manda en «soc_...»
-- En la tabla logros, las claves soc_ son SIEMPRE las de logros_sociales (con su fecha). Lo que mande
-- una app con ese prefijo se ignora, y la vitrina solo guarda logros conseguidos de verdad.
create or replace function public.logros_sociales_guardia()
returns trigger language plpgsql security definer set search_path = public as $$
declare
    s jsonb;
begin
    select desbloqueados into s from public.logros_sociales where user_id = new.user_id;
    new.desbloqueados := coalesce((select jsonb_object_agg(e.key, e.value)
                                     from jsonb_each(coalesce(new.desbloqueados, '{}'::jsonb)) e
                                    where left(e.key, 4) <> 'soc_'), '{}'::jsonb)
                         || coalesce(s, '{}'::jsonb);
    new.vitrina := coalesce((select array_agg(x order by o)
                               from unnest(coalesce(new.vitrina, '{}')) with ordinality as t(x, o)
                              where new.desbloqueados ? x), '{}');
    return new;
end $$;
drop trigger if exists logros_sociales_guardia on public.logros;
create trigger logros_sociales_guardia before insert or update on public.logros
    for each row execute function public.logros_sociales_guardia();

-- ---------------------------------------------------------------- disparadores (lo que pasa)
-- Todos tragan sus errores: un logro nunca debe impedir publicar, reaccionar o hacerse amigos.

create or replace function public.logros_sociales_al_amistad()
returns trigger language plpgsql security definer set search_path = public as $$
begin
    if new.estado = 'aceptada' then
        begin
            perform public.logros_sociales_subir(new.de, 'amigos', public.logros_sociales_amigos_de(new.de));
            perform public.logros_sociales_subir(new.para, 'amigos', public.logros_sociales_amigos_de(new.para));
        exception when others then null;
        end;
    end if;
    return null;
end $$;
drop trigger if exists logros_sociales_amistad on public.amistades;
create trigger logros_sociales_amistad after insert or update of estado on public.amistades
    for each row execute function public.logros_sociales_al_amistad();

create or replace function public.logros_sociales_al_historia()
returns trigger language plpgsql security definer set search_path = public as $$
begin
    begin
        perform public.logros_sociales_sumar(new.user_id, 'historias', 1);
        perform public.logros_sociales_compartio(new.user_id, new.creado);
    exception when others then null;
    end;
    return null;
end $$;
drop trigger if exists logros_sociales_historia on public.historias;
create trigger logros_sociales_historia after insert on public.historias
    for each row execute function public.logros_sociales_al_historia();

create or replace function public.logros_sociales_al_vista()
returns trigger language plpgsql security definer set search_path = public as $$
declare dueno uuid;
begin
    begin
        select user_id into dueno from public.historias where id = new.historia;
        if dueno is not null then
            perform public.logros_sociales_subir(dueno, 'historia_vistas',
                                                 public.logros_sociales_vistas_de(new.historia, dueno));
        end if;
    exception when others then null;
    end;
    return null;
end $$;
drop trigger if exists logros_sociales_vista on public.historias_vistas;
create trigger logros_sociales_vista after insert on public.historias_vistas
    for each row execute function public.logros_sociales_al_vista();

create or replace function public.logros_sociales_al_nota()
returns trigger language plpgsql security definer set search_path = public as $$
begin
    begin
        perform public.logros_sociales_compartio(new.user_id, new.creado);
    exception when others then null;
    end;
    return null;
end $$;
drop trigger if exists logros_sociales_nota on public.notas_perfil;
create trigger logros_sociales_nota after insert on public.notas_perfil
    for each row execute function public.logros_sociales_al_nota();

create or replace function public.logros_sociales_al_reaccion()
returns trigger language plpgsql security definer set search_path = public as $$
declare dueno uuid;
begin
    begin
        select user_id into dueno from public.notas_perfil where id = new.nota;
        if dueno is not null then
            perform public.logros_sociales_subir(dueno, 'nota_reacciones',
                                                 public.logros_sociales_reacciones_de(new.nota, dueno));
        end if;
    exception when others then null;
    end;
    return null;
end $$;
drop trigger if exists logros_sociales_reaccion on public.notas_reacciones;
create trigger logros_sociales_reaccion after insert on public.notas_reacciones
    for each row execute function public.logros_sociales_al_reaccion();

create or replace function public.logros_sociales_al_encuesta()
returns trigger language plpgsql security definer set search_path = public as $$
begin
    begin
        if new.autor is not null then
            perform public.logros_sociales_sumar(new.autor, 'encuestas', 1);
            perform public.logros_sociales_compartio(new.autor, new.creado);
        end if;
    exception when others then null;
    end;
    return null;
end $$;
drop trigger if exists logros_sociales_encuesta on public.grupo_encuestas;
create trigger logros_sociales_encuesta after insert on public.grupo_encuestas
    for each row execute function public.logros_sociales_al_encuesta();

-- una canción mandada en un chat o en un grupo
create or replace function public.logros_sociales_al_mensaje()
returns trigger language plpgsql security definer set search_path = public as $$
begin
    begin
        if new.pista is not null and new.autor is not null then
            perform public.logros_sociales_compartio(new.autor, new.creado);
        end if;
    exception when others then null;
    end;
    return null;
end $$;
drop trigger if exists logros_sociales_mensaje on public.mensajes;
create trigger logros_sociales_mensaje after insert on public.mensajes
    for each row execute function public.logros_sociales_al_mensaje();
drop trigger if exists logros_sociales_mensaje on public.grupo_mensajes;
create trigger logros_sociales_mensaje after insert on public.grupo_mensajes
    for each row execute function public.logros_sociales_al_mensaje();

create or replace function public.logros_sociales_al_mural()
returns trigger language plpgsql security definer set search_path = public as $$
begin
    begin
        perform public.logros_sociales_compartio(new.autor, new.creado);
        perform public.logros_sociales_subir(new.perfil, 'mural', public.logros_sociales_mural_de(new.perfil));
    exception when others then null;
    end;
    return null;
end $$;
drop trigger if exists logros_sociales_mural on public.mural_perfil;
create trigger logros_sociales_mural after insert on public.mural_perfil
    for each row execute function public.logros_sociales_al_mural();

-- ---------------------------------------------------------------- para la app
create or replace function public.logros_sociales_json(s public.logros_sociales)
returns jsonb language sql stable as $$
    select jsonb_build_object(
        'contadores', coalesce((select jsonb_object_agg(m.metrica, coalesce((s.contadores ->> m.metrica)::bigint, 0))
                                  from (select distinct metrica from public.logros_sociales_catalogo()) m), '{}'::jsonb),
        'racha_compartir_actual', public.logros_sociales_racha_actual(s.dias_compartir),
        'desbloqueados', coalesce(s.desbloqueados, '{}'::jsonb));
$$;

-- Repasa lo de quien llama con lo que hay ahora (sirve también para quien ya tenía amigos, historias o
-- reacciones antes de existir estos logros) y devuelve el estado. La primera vez, además, anota los
-- días en que ya compartió música (últimos 60 días).
create or replace function public.logros_sociales_revisar()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    s public.logros_sociales;
    d date;
    desde timestamptz := now() - interval '60 days';
begin
    if yo is null then raise exception 'Inicia sesión para ver tus logros.'; end if;
    insert into public.logros_sociales (user_id) values (yo) on conflict (user_id) do nothing;
    select * into s from public.logros_sociales where user_id = yo;

    perform public.logros_sociales_subir(yo, 'amigos', public.logros_sociales_amigos_de(yo));
    perform public.logros_sociales_subir(yo, 'historias',
        (select count(*) from public.historias h where h.user_id = yo));
    perform public.logros_sociales_subir(yo, 'historia_vistas', (
        select coalesce(max(public.logros_sociales_vistas_de(h.id, yo)), 0) from public.historias h where h.user_id = yo));
    perform public.logros_sociales_subir(yo, 'nota_reacciones', (
        select coalesce(max(public.logros_sociales_reacciones_de(n.id, yo)), 0) from public.notas_perfil n where n.user_id = yo));
    perform public.logros_sociales_subir(yo, 'encuestas',
        (select count(*) from public.grupo_encuestas e where e.autor = yo));
    perform public.logros_sociales_subir(yo, 'mural', public.logros_sociales_mural_de(yo));

    if not s.repasado then
        for d in
            select distinct (x at time zone 'America/Lima')::date from (
                select h.creado as x from public.historias h where h.user_id = yo and h.creado > desde
                union all select n.creado from public.notas_perfil n where n.user_id = yo and n.creado > desde
                union all select e.creado from public.grupo_encuestas e where e.autor = yo and e.creado > desde
                union all select m.creado from public.mural_perfil m where m.autor = yo and m.creado > desde
                union all select g.creado from public.grupo_mensajes g
                           where g.autor = yo and g.pista is not null and g.creado > desde
                union all select m.creado from public.mensajes m
                           join public.chats c on c.id = m.chat
                          where yo in (c.a, c.b) and m.autor = yo and m.pista is not null and m.creado > desde
            ) q order by 1
        loop
            perform public.logros_sociales_compartio(yo, (d::timestamp + interval '12 hours') at time zone 'America/Lima');
        end loop;
        update public.logros_sociales set repasado = true where user_id = yo;
    end if;

    perform public.logros_sociales_otorgar(yo);
    -- por si la fila de logros quedó vieja (o alguien mandó claves soc_ a mano)
    perform public.logros_sociales_reflejar(yo);
    select * into s from public.logros_sociales where user_id = yo;
    return public.logros_sociales_json(s);
end $$;

-- ---------------------------------------------------------------- permisos
-- lo interno no se llama desde la app
revoke execute on function public.logros_sociales_reflejar(uuid), public.logros_sociales_otorgar(uuid),
    public.logros_sociales_subir(uuid, text, bigint), public.logros_sociales_sumar(uuid, text, int),
    public.logros_sociales_compartio(uuid, timestamptz), public.logros_sociales_amigos_de(uuid),
    public.logros_sociales_vistas_de(bigint, uuid), public.logros_sociales_reacciones_de(bigint, uuid),
    public.logros_sociales_mural_de(uuid), public.logros_sociales_json(public.logros_sociales),
    public.logros_sociales_guardia(), public.logros_sociales_al_amistad(), public.logros_sociales_al_historia(),
    public.logros_sociales_al_vista(), public.logros_sociales_al_nota(), public.logros_sociales_al_reaccion(),
    public.logros_sociales_al_encuesta(), public.logros_sociales_al_mensaje(), public.logros_sociales_al_mural()
    from public, anon, authenticated;
revoke execute on function public.logros_sociales_revisar() from public, anon;
grant execute on function public.logros_sociales_revisar() to authenticated;

-- lo que alguna app pudiera haber mandado con el prefijo soc_ antes de existir esto se limpia ya
update public.logros set desbloqueados = desbloqueados
 where exists (select 1 from jsonb_object_keys(desbloqueados) k where left(k, 4) = 'soc_')
    or exists (select 1 from public.logros_sociales s where s.user_id = logros.user_id);
