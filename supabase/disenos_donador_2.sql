-- ================================================================ Caudal: más diseños de historia para donadores
-- Seis diseños exclusivos más, sobrios y con poca o ninguna animación:
--
--   duotono (Duotono), papel (Papel), marmol (Mármol), grano (Grano de película), seda (Seda),
--   crepusculo (Crepúsculo).
--
-- Reglas (las mismas que disenos_donador.sql):
--   · historia_estilos() e historia_estilos_donador() ganan las claves nuevas AL FINAL; las de antes siguen
--     igual y en su orden. Misma firma: las apps instaladas no notan nada.
--   · Si alguien sin beneficios pide uno de estos, se publica con su pariente de siempre (el papel cae a
--     «minimal», el crepúsculo a «atardecer»…). Eso lo hace historia_donador_respaldo(), que conoce las
--     claves nuevas y deja el resto a diseno_donador_respaldo() (que no se toca: también sirve a las notas).
--   · publicar_historia NO cambia de firma ni de comportamiento: es la de disenos_donador.sql con el
--     respaldo nuevo. El emoji se sigue aceptando (las apps nuevas mandan null; las viejas, su emoji).
--   · Las funciones de NOTAS (nota_estilos, nota_estilos_donador, publicar_nota) NO se tocan aquí.
--   · Las apps viejas no conocen las claves nuevas: dibujan la carátula. Nada se rompe.
--
-- Va DESPUÉS de disenos_donador.sql. Si alguna vez se vuelve a pegar disenos_donador.sql (o historias.sql,
-- disenos_historias_notas.sql), hay que pegar este otra vez. Se puede ejecutar de nuevo sin romper nada.
-- Pruebas: supabase/pruebas/disenos_donador_2.prueba.mjs.

-- ---------------------------------------------------------------- 1. las listas
create or replace function public.historia_estilos_donador()
returns text[] language sql immutable as $$
    select array['aurora_boreal', 'cosmos', 'fuego_liquido', 'disco_oro', 'lluvia_neon', 'prisma',
                 'duotono', 'papel', 'marmol', 'grano', 'seda', 'crepusculo']
$$;

-- Las de siempre (en su orden) y, al final, las exclusivas.
create or replace function public.historia_estilos()
returns text[] language sql immutable as $$
    select array['portada', 'aurora', 'atardecer', 'sakura', 'oceano', 'bosque', 'medianoche',
                 'vinilo', 'neon', 'cristal', 'polaroid', 'ecualizador', 'cassette', 'minimal', 'holograma',
                 'revista', 'ondas']
           || public.historia_estilos_donador()
$$;

-- El diseño de siempre más parecido a uno exclusivo de historia (para quien no tiene beneficios).
create or replace function public.historia_donador_respaldo(p_estilo text)
returns text language sql immutable as $$
    select case p_estilo
        when 'duotono' then 'portada'
        when 'papel' then 'minimal'
        when 'marmol' then 'medianoche'
        when 'grano' then 'vinilo'
        when 'seda' then 'sakura'
        when 'crepusculo' then 'atardecer'
        else public.diseno_donador_respaldo(p_estilo, false)
    end
$$;

-- (La restricción de historias.estilo llama a historia_estilos() al insertar: con la lista ampliada ya
-- acepta las claves nuevas, sin tocar la tabla.)

-- ---------------------------------------------------------------- 2. publicar una historia
-- Copia de disenos_donador.sql; solo cambia la línea del respaldo.
create or replace function public.publicar_historia(p_cancion jsonb, p_inicio integer default 0,
    p_texto text default '', p_emoji text default null, p_estilo text default 'portada',
    p_letra jsonb default '[]'::jsonb, p_etiquetas text[] default null)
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
    insert into public.historias (user_id, cancion, inicio, texto, emoji, estilo, letra)
    values (yo, c, least(greatest(coalesce(p_inicio, 0), 0), 600), t, e, est, public.historia_letra_limpia(p_letra))
    returning * into h;
    insert into public.historias_dia (user_id, dia, publicadas) values (yo, hoy, 1)
    on conflict (user_id, dia) do update set publicadas = public.historias_dia.publicadas + 1;
    delete from public.historias_dia where user_id = yo and dia < hoy - 2;
    perform public.etiquetar(h.id, null, p_etiquetas, 10);
    return public.historia_json(h);
end $$;

-- ---------------------------------------------------------------- 3. permisos
revoke execute on function public.publicar_historia(jsonb, integer, text, text, text, jsonb, text[]) from public, anon;
grant execute on function public.publicar_historia(jsonb, integer, text, text, text, jsonb, text[]) to authenticated;
grant execute on function public.historia_estilos_donador(), public.historia_estilos() to anon, authenticated;
revoke execute on function public.historia_donador_respaldo(text) from public, anon, authenticated;
