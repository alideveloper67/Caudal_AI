-- Historias: duración elegible, como en Instagram (5, 10, 15, 30 o 60 segundos).
--   · historias.largo y destacadas_historias.largo (5..60, por defecto 15: las de antes siguen igual).
--   · publicar_historia acepta p_largo (opcional, al final). Las apps viejas no lo mandan → 15.
--   · historia_json y destacada_item_json devuelven el largo de verdad (antes, siempre 15). Las apps
--     viejas lo recortan a 15, así que no se rompen.
--   · historia_letra_limpia admite líneas hasta los 60 s (antes 15) y hasta 30 líneas (antes 12).
-- Se pega en el SQL Editor DESPUÉS de historias.sql, etiquetas_y_respuestas.sql, historias_destacadas.sql,
-- disenos_donador.sql y disenos_donador_2.sql. Se puede ejecutar de nuevo sin romper nada.

begin;

alter table public.historias add column if not exists largo smallint not null default 15;
alter table public.destacadas_historias add column if not exists largo smallint not null default 15;
do $$
begin
    if not exists (select 1 from pg_constraint where conname = 'historias_largo_rango') then
        alter table public.historias add constraint historias_largo_rango check (largo between 5 and 60);
    end if;
    if not exists (select 1 from pg_constraint where conname = 'destacadas_historias_largo_rango') then
        alter table public.destacadas_historias add constraint destacadas_historias_largo_rango check (largo between 5 and 60);
    end if;
end $$;

-- la letra de 60 s ocupa más: hasta 30 líneas (antes 12) y 8 KB (antes 3 KB)
alter table public.historias drop constraint if exists historias_letra_check;
alter table public.historias add constraint historias_letra_check
    check (jsonb_typeof(letra) = 'array' and jsonb_array_length(letra) <= 30 and pg_column_size(letra) < 8000);
alter table public.destacadas_historias drop constraint if exists destacadas_historias_letra_check;
alter table public.destacadas_historias add constraint destacadas_historias_letra_check
    check (jsonb_typeof(letra) = 'array' and pg_column_size(letra) < 8000);

-- el largo que se guarda: uno de los que ofrece la app (si llega otro, el más cercano)
create or replace function public.historia_largo_limpio(p integer)
returns smallint language sql immutable as $$
    select (array[5, 10, 15, 30, 60])[
        (select i from unnest(array[5, 10, 15, 30, 60]) with ordinality u(v, i)
          order by abs(v - coalesce(p, 15)), v limit 1)]::smallint;
$$;

create or replace function public.historia_letra_limpia(l jsonb)
returns jsonb language plpgsql immutable as $$
declare
    x jsonb;
    ms int;
    t text;
    res jsonb := '[]'::jsonb;
begin
    if l is null or jsonb_typeof(l) <> 'array' then return '[]'::jsonb; end if;
    for x in select value from jsonb_array_elements(l) limit 80 loop
        exit when jsonb_array_length(res) >= 30;
        continue when jsonb_typeof(x) <> 'array' or jsonb_array_length(x) < 2;
        continue when jsonb_typeof(x -> 0) <> 'number' or jsonb_typeof(x -> 1) <> 'string';
        ms := least(greatest(floor((x ->> 0)::numeric), 0), 60000)::int;
        t := left(btrim(regexp_replace(x ->> 1, '\s+', ' ', 'g')), 120);
        continue when t = '';
        res := res || jsonb_build_array(jsonb_build_array(ms, t));
    end loop;
    return coalesce((select jsonb_agg(e order by (e ->> 0)::int, o)
                       from jsonb_array_elements(res) with ordinality as q(e, o)), '[]'::jsonb);
end $$;

create or replace function public.historia_json(h historias)
returns jsonb language sql stable security definer set search_path = public as $$
    select jsonb_build_object(
        'id', h.id, 'cancion', h.cancion, 'inicio', h.inicio, 'largo', h.largo, 'texto', h.texto,
        'emoji', h.emoji, 'estilo', h.estilo, 'letra', h.letra, 'creado', h.creado, 'vence', h.vence,
        'es_mia', h.user_id = auth.uid(),
        'vista', h.user_id = auth.uid()
                 or exists (select 1 from public.historias_vistas v where v.historia = h.id and v.quien = auth.uid()),
        'etiquetas', public.etiquetas_json(h.id, null))
    || case when h.user_id = auth.uid() then jsonb_build_object(
        'vistas', (select count(*)::int from public.historias_vistas v
                    where v.historia = h.id and not public.bloqueo_entre(v.quien, h.user_id)))
       else '{}'::jsonb end;
$$;

create or replace function public.destacada_item_json(x destacadas_historias)
returns jsonb language sql stable security definer set search_path = public as $$
    select jsonb_build_object(
        'id', x.id, 'historia', x.historia, 'cancion', x.cancion, 'inicio', x.inicio, 'largo', x.largo,
        'texto', x.texto, 'emoji', x.emoji, 'estilo', x.estilo, 'letra', x.letra,
        'creado', x.publicada, 'vence', null, 'destacada', true,
        'es_mia', x.user_id = auth.uid(), 'vista', true, 'etiquetas', '[]'::jsonb)
$$;

create or replace function public.destacada_copiar(p_destacada bigint, p_historia bigint)
returns void language plpgsql security definer set search_path = public as $$
declare h public.historias;
begin
    select * into h from public.historias where id = p_historia and user_id = auth.uid();
    if h.id is null then raise exception 'Esa historia ya no está (o no es tuya).'; end if;
    if exists (select 1 from public.destacadas_historias where destacada = p_destacada and historia = h.id) then
        return;
    end if;
    if (select count(*) from public.destacadas_historias where destacada = p_destacada)
       >= public.destacadas_maximo_historias() then
        raise exception 'Esta destacada ya tiene % historias. Quita alguna o crea otra.', public.destacadas_maximo_historias();
    end if;
    insert into public.destacadas_historias (destacada, user_id, historia, cancion, inicio, largo, texto, emoji, estilo, letra, publicada)
    values (p_destacada, h.user_id, h.id, h.cancion, h.inicio, h.largo, h.texto, h.emoji, h.estilo, h.letra, h.creado)
    on conflict (destacada, historia) do nothing;
    update public.destacadas set cambiado = now() where id = p_destacada;
end $$;

-- la de 7 parámetros se cambia por la de 8 (con p_largo opcional): si quedaran las dos, la API no
-- sabría cuál usar cuando una app vieja no manda p_largo
drop function if exists public.publicar_historia(jsonb, integer, text, text, text, jsonb, text[]);

create or replace function public.publicar_historia(p_cancion jsonb, p_inicio integer default 0, p_texto text default '',
    p_emoji text default null, p_estilo text default 'portada', p_letra jsonb default '[]'::jsonb,
    p_etiquetas text[] default null, p_largo integer default 15)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    c jsonb := public.perfil_cancion_limpia(p_cancion);
    t text := left(btrim(regexp_replace(coalesce(p_texto, ''), '\s+', ' ', 'g')), 80);
    e text := nullif(btrim(coalesce(p_emoji, '')), '');
    est text := lower(btrim(coalesce(p_estilo, '')));
    hoy date := (now() at time zone 'America/Lima')::date;
    hechas int;
    h public.historias;
begin
    if yo is null then raise exception 'Inicia sesión para publicar una historia.'; end if;
    if c is null then raise exception 'Elige una canción para tu historia.'; end if;
    -- lo caducado se va (lo mío ya, lo de todos pasado un día)
    delete from public.historias where user_id = yo and vence <= now();
    delete from public.historias where vence < now() - interval '1 day';
    if (select count(*) from public.historias where user_id = yo and vence > now()) >= 10 then
        raise exception 'Ya tienes 10 historias activas. Borra una o espera a que alguna caduque.';
    end if;
    select publicadas into hechas from public.historias_dia where user_id = yo and dia = hoy for update;
    if coalesce(hechas, 0) >= 20 then
        raise exception 'Hoy ya publicaste muchas historias. Prueba mañana.';
    end if;
    if e is not null and not (e = any(public.historia_emojis())) then e := null; end if;
    if not (est = any(public.historia_estilos())) then est := 'portada'; end if;
    -- un diseño exclusivo solo con beneficios de donador; si no, su pariente de siempre
    if est = any(public.historia_estilos_donador()) and not public.es_premium(yo) then
        est := public.historia_donador_respaldo(est);
    end if;
    insert into public.historias (user_id, cancion, inicio, largo, texto, emoji, estilo, letra)
    values (yo, c, least(greatest(coalesce(p_inicio, 0), 0), 600), public.historia_largo_limpio(p_largo), t, e, est,
            public.historia_letra_limpia(p_letra))
    returning * into h;
    insert into public.historias_dia (user_id, dia, publicadas) values (yo, hoy, 1)
    on conflict (user_id, dia) do update set publicadas = public.historias_dia.publicadas + 1;
    delete from public.historias_dia where user_id = yo and dia < hoy - 2;
    perform public.etiquetar(h.id, null, p_etiquetas, 10);
    return public.historia_json(h);
end $$;

revoke all on function public.publicar_historia(jsonb, integer, text, text, text, jsonb, text[], integer) from public, anon;
grant execute on function public.publicar_historia(jsonb, integer, text, text, text, jsonb, text[], integer) to authenticated;
revoke all on function public.historia_largo_limpio(integer) from public, anon;

commit;
