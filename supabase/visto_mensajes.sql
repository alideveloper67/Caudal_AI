-- ================================================================ Caudal: «Visto» en los mensajes
-- Confirmación de lectura como el doble check de WhatsApp:
--
--   1. CHAT PRIVADO: bajo tu último mensaje, «Enviado» o «Visto 14:32». La hora es la PRIMERA vez que
--      la otra persona abrió el chat después de ese mensaje (no la última). Se guarda aparte de
--      leido_a / leido_b (que siguen igual para contar los sin leer) en chats.visto_a / visto_b, que
--      solo avanzan cuando había algo nuevo que ver y quien lee tiene encendidas sus confirmaciones.
--      La lectura desde la notificación (leer_desde_aviso → marcar_leido) cuenta como visto, igual que
--      responder desde ella (al_mensaje marca leído a quien escribe).
--   2. PRIVACIDAD (perfiles.confirmaciones_lectura, encendida por defecto): como en WhatsApp es
--      recíproca. Si la apagas, nadie ve si leíste sus mensajes y tú tampoco ves si leyeron los tuyos.
--      Lo leído con el ajuste apagado no se destapa al volver a encenderlo. Con un bloqueo de por
--      medio no se ve nada.
--   3. GRUPOS: «Visto por 3» en tus mensajes y la hoja «Info del mensaje» con quién lo vio y cuándo.
--      Como en WhatsApp, en los grupos se cuenta siempre (el ajuste es solo para chats privados).
--      Solo cuentan los miembros de ahora que ya estaban cuando se mandó el mensaje; quien tiene un
--      bloqueo contigo no sale ni cuenta. Solo quien escribió el mensaje puede ver su lista. La hora
--      sale de grupo_lecturas (una fila cada vez que alguien abre el grupo con mensajes nuevos;
--      se guardan 90 días: lo más viejo sale «Visto» sin hora).
--   4. Las tablas no se leen directo: de chats solo quedan a la vista id, a, b, creado y ultimo
--      (las apps nunca leyeron más; así nadie mira a mano a qué hora leyó el otro).
--
-- Funciones NUEVAS (las de siempre no cambian de firma ni de salida):
--   chat_visto(p_chat)                 → {activo, mias, visto, ultimo_mio, ultimo_mio_visto}
--   mis_chats_v2()                     → lo mismo que mis_chats() + {visto, ultimo_visto, confirmaciones}
--   grupo_vistos(p_grupo, p_ids)       → [{id, vistos, total}] de MIS mensajes
--   grupo_visto_mensaje(p_mensaje)     → {id, creado, total, vistos:[...], faltan:[...]}
--   mi_ajuste_confirmaciones() / ajustar_confirmaciones(p_activar)
--
-- Se pega entero en el SQL Editor DESPUÉS de esquema.sql, social.sql, premium.sql y grupos.sql
-- (y de etiquetas_y_respuestas.sql si se usa la lectura desde la notificación). Se puede ejecutar de
-- nuevo sin romper nada. Pruebas: supabase/pruebas/visto_mensajes.prueba.mjs.

-- ---------------------------------------------------------------- 1. el ajuste de privacidad
alter table public.perfiles add column if not exists confirmaciones_lectura boolean not null default true;

-- ¿esta persona comparte sus confirmaciones? (interna: no se llama desde la app)
create or replace function public.confirma_lectura(p_user uuid)
returns boolean language sql stable security definer set search_path = public as $$
    select coalesce((select confirmaciones_lectura from public.perfiles where id = p_user), true);
$$;

drop function if exists public.mi_ajuste_confirmaciones();
create function public.mi_ajuste_confirmaciones()
returns boolean language sql stable security definer set search_path = public as $$
    select public.confirma_lectura(auth.uid());
$$;

drop function if exists public.ajustar_confirmaciones(boolean);
create function public.ajustar_confirmaciones(p_activar boolean)
returns boolean language plpgsql volatile security definer set search_path = public as $$
declare yo uuid := auth.uid();
begin
    if yo is null then raise exception 'Inicia sesión para cambiar este ajuste.'; end if;
    update public.perfiles set confirmaciones_lectura = coalesce(p_activar, true) where id = yo;
    return coalesce(p_activar, true);
end $$;

-- ---------------------------------------------------------------- 2. chats: cuándo se vio
-- La primera vez se rellena con lo que ya se había leído (todos venían con el ajuste encendido).
do $$
begin
    if not exists (select 1 from information_schema.columns
                    where table_schema = 'public' and table_name = 'chats' and column_name = 'visto_a') then
        alter table public.chats add column visto_a timestamptz;
        alter table public.chats add column visto_b timestamptz;
        update public.chats set visto_a = leido_a, visto_b = leido_b;
    end if;
end $$;

-- Cuando alguien lee, su «visto» avanza solo si tiene el ajuste encendido y había algo nuevo del otro
-- desde la última vez: así la hora es la de la primera lectura, no la de la última vez que abrió el chat.
create or replace function public.chat_visto_avanzar()
returns trigger language plpgsql security definer set search_path = public as $$
begin
    if new.leido_a is distinct from old.leido_a and public.confirma_lectura(new.a)
       and exists (select 1 from public.mensajes m
                    where m.chat = new.id and m.autor = new.b
                      and m.creado > coalesce(old.visto_a, '-infinity'::timestamptz)
                      and m.creado <= new.leido_a) then
        new.visto_a := greatest(new.leido_a, coalesce(old.visto_a, new.leido_a));
    end if;
    if new.leido_b is distinct from old.leido_b and public.confirma_lectura(new.b)
       and exists (select 1 from public.mensajes m
                    where m.chat = new.id and m.autor = new.a
                      and m.creado > coalesce(old.visto_b, '-infinity'::timestamptz)
                      and m.creado <= new.leido_b) then
        new.visto_b := greatest(new.leido_b, coalesce(old.visto_b, new.leido_b));
    end if;
    return new;
end $$;
drop trigger if exists chat_visto_avanzar on public.chats;
create trigger chat_visto_avanzar before update of leido_a, leido_b on public.chats
    for each row execute function public.chat_visto_avanzar();

-- de chats solo se puede leer directo lo que las apps ya usaban (nunca leido_* ni visto_*)
revoke select on public.chats from anon, authenticated;
grant select (id, a, b, creado, ultimo) on public.chats to authenticated;

-- El «visto» de un chat como lo ve quien pregunta (null si no es su chat).
--   activo: los dos tienen el ajuste encendido y no hay bloqueo; mias: mi propio ajuste;
--   visto: hasta cuándo vio la otra persona lo mío (solo con activo);
--   ultimo_mio / ultimo_mio_visto: mi último mensaje y si ya lo vio.
create or replace function public.chat_visto_de(c public.chats)
returns timestamptz language sql stable security definer set search_path = public as $$
    select case when auth.uid() is null or not (auth.uid() in (c.a, c.b)) then null
                when not public.confirma_lectura(c.a) or not public.confirma_lectura(c.b) then null
                when public.hay_bloqueo(c.a, c.b) then null
                when c.a = auth.uid() then c.visto_b
                else c.visto_a end;
$$;

drop function if exists public.chat_visto(uuid);
create function public.chat_visto(p_chat uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    c public.chats;
    v timestamptz;
    mio public.mensajes;
    activo boolean;
begin
    if yo is null then return null; end if;
    select * into c from public.chats where id = p_chat and yo in (a, b);
    if c.id is null then return null; end if;
    activo := public.confirma_lectura(c.a) and public.confirma_lectura(c.b) and not public.hay_bloqueo(c.a, c.b);
    v := public.chat_visto_de(c);
    select * into mio from public.mensajes where chat = c.id and autor = yo order by id desc limit 1;
    return jsonb_build_object(
        'activo', activo,
        'mias', public.confirma_lectura(yo),
        'visto', v,
        'ultimo_mio', mio.id,
        'ultimo_mio_visto', mio.id is not null and v is not null and v >= mio.creado);
end $$;

-- mis_chats() + el visto de cada uno (para el check de la lista). Envuelve a mis_chats: si esa cambia
-- (añadiendo campos), esta los trae sola.
drop function if exists public.mis_chats_v2();
create function public.mis_chats_v2()
returns setof jsonb language sql stable security definer set search_path = public as $$
    select to_jsonb(m) || jsonb_build_object(
               'visto', v.visto,
               'ultimo_visto', m.ultimo_autor = auth.uid() and v.visto is not null and v.visto >= c.ultimo,
               'confirmaciones', public.confirma_lectura(c.a) and public.confirma_lectura(c.b)
                                 and not public.hay_bloqueo(c.a, c.b))
    from public.mis_chats() m
    join public.chats c on c.id = m.id
    cross join lateral (select public.chat_visto_de(c) as visto) v
    order by m.ultimo desc;
$$;

-- ---------------------------------------------------------------- 3. grupos: quién vio y cuándo
create table if not exists public.grupo_lecturas (
    grupo    uuid not null references public.grupos (id) on delete cascade,
    user_id  uuid not null references auth.users (id) on delete cascade,
    cuando   timestamptz not null,
    primary key (grupo, user_id, cuando)
);
alter table public.grupo_lecturas enable row level security;
revoke all on public.grupo_lecturas from anon, authenticated;

-- la primera vez, lo ya leído cuenta desde la última lectura de cada miembro
do $$
begin
    if not exists (select 1 from public.grupo_lecturas limit 1) then
        insert into public.grupo_lecturas (grupo, user_id, cuando)
        select grupo, user_id, leido from public.grupo_miembros
        on conflict do nothing;
    end if;
end $$;

-- cada vez que alguien abre el grupo con mensajes nuevos de otros se anota la hora (y se poda lo viejo)
create or replace function public.grupo_lectura_anotar()
returns trigger language plpgsql security definer set search_path = public as $$
begin
    if new.leido > old.leido
       and exists (select 1 from public.grupo_mensajes x
                    where x.grupo = new.grupo and x.autor is distinct from new.user_id
                      and x.creado > old.leido and x.creado <= new.leido) then
        insert into public.grupo_lecturas (grupo, user_id, cuando) values (new.grupo, new.user_id, new.leido)
        on conflict do nothing;
        delete from public.grupo_lecturas
         where grupo = new.grupo and user_id = new.user_id and cuando < now() - interval '90 days';
    end if;
    return new;
end $$;
drop trigger if exists grupo_lectura_anotar on public.grupo_miembros;
create trigger grupo_lectura_anotar after update of leido on public.grupo_miembros
    for each row execute function public.grupo_lectura_anotar();

-- cuántos vieron MIS mensajes (los ids que pide la app; los ajenos se ignoran)
drop function if exists public.grupo_vistos(uuid, bigint[]);
create function public.grupo_vistos(p_grupo uuid, p_ids bigint[])
returns setof jsonb language plpgsql stable security definer set search_path = public as $$
declare yo uuid := auth.uid();
begin
    if yo is null or not public.grupo_es_miembro(p_grupo) then
        raise exception 'no estás en este grupo';
    end if;
    return query
        select jsonb_build_object(
                   'id', x.id,
                   'vistos', count(m.user_id) filter (where m.leido >= x.creado)::int,
                   'total', count(m.user_id)::int)
        from public.grupo_mensajes x
        left join public.grupo_miembros m
               on m.grupo = x.grupo and m.user_id <> yo and m.unido <= x.creado
              and not public.hay_bloqueo(yo, m.user_id)
        where x.grupo = p_grupo and x.autor = yo
          and x.id = any ((coalesce(p_ids, '{}'::bigint[]))[1:100])
        group by x.id
        order by x.id;
end $$;

-- «Info del mensaje»: quién lo vio (y cuándo) y a quién le falta. Solo para quien lo escribió.
drop function if exists public.grupo_visto_mensaje(bigint);
create function public.grupo_visto_mensaje(p_mensaje bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    x public.grupo_mensajes;
begin
    select * into x from public.grupo_mensajes where id = p_mensaje;
    if yo is null or not found or not public.grupo_es_miembro(x.grupo) then
        raise exception 'ese mensaje no existe';
    end if;
    if x.autor is distinct from yo then
        raise exception 'solo puedes ver quién leyó tus propios mensajes';
    end if;
    return (
        with gente as (
            select p.id, p.usuario, p.nombre, p.foto_url, m.leido >= x.creado as lo_vio,
                   case when m.leido >= x.creado then
                       coalesce((select min(l.cuando) from public.grupo_lecturas l
                                  where l.grupo = x.grupo and l.user_id = m.user_id and l.cuando >= x.creado),
                                m.leido)
                   end as cuando
            from public.grupo_miembros m join public.perfiles p on p.id = m.user_id
            where m.grupo = x.grupo and m.user_id <> yo and m.unido <= x.creado
              and not public.hay_bloqueo(yo, m.user_id)
        )
        select jsonb_build_object(
            'id', x.id,
            'creado', x.creado,
            'total', (select count(*)::int from gente),
            'vistos', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'usuario', g.usuario, 'nombre', g.nombre,
                                                                    'foto_url', g.foto_url, 'cuando', g.cuando)
                                                 order by g.cuando desc)
                                  from gente g where g.lo_vio), '[]'::jsonb),
            'faltan', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'usuario', g.usuario, 'nombre', g.nombre,
                                                                    'foto_url', g.foto_url)
                                                 order by coalesce(nullif(g.nombre, ''), g.usuario))
                                  from (select * from gente where not lo_vio limit 200) g), '[]'::jsonb)));
end $$;

-- ---------------------------------------------------------------- 4. permisos
do $$
declare f text;
begin
    -- ayudas internas: nadie las llama desde la app
    foreach f in array array['confirma_lectura(uuid)', 'chat_visto_de(public.chats)',
                             'chat_visto_avanzar()', 'grupo_lectura_anotar()']
    loop
        execute format('revoke execute on function public.%s from public, anon, authenticated', f);
    end loop;
    -- lo que usa la app (solo con cuenta)
    foreach f in array array['mi_ajuste_confirmaciones()', 'ajustar_confirmaciones(boolean)', 'chat_visto(uuid)',
                             'mis_chats_v2()', 'grupo_vistos(uuid, bigint[])', 'grupo_visto_mensaje(bigint)']
    loop
        execute format('revoke execute on function public.%s from public, anon', f);
        execute format('grant execute on function public.%s to authenticated', f);
    end loop;
end $$;
