-- ================================================================ Caudal: diseños exclusivos de donadores
-- Seis diseños de historia y cuatro de nota, animados y más vistosos que los de siempre, solo para quien
-- tiene beneficios de donador (es_premium: donador, fundador, moderador de Caudal o código de prueba).
--
--   Historias: aurora_boreal (Aurora boreal), cosmos (Galaxia), fuego_liquido (Fuego líquido),
--              disco_oro (Disco de oro), lluvia_neon (Lluvia de neón), prisma (Cristal prisma).
--   Notas:     aurora_boreal (Aurora boreal), cosmos (Galaxia), oro (Oro), prisma (Prisma).
--
-- Reglas:
--   · historia_estilos() y nota_estilos() ganan las claves nuevas (las de siempre siguen igual y en el
--     mismo orden). historia_estilos_donador() / nota_estilos_donador() dicen cuáles son exclusivas.
--   · publicar_historia y publicar_nota NO cambian de firma (las apps instaladas las llaman igual). Si
--     alguien sin beneficios pide un diseño exclusivo, se publica con su pariente de siempre (la aurora
--     boreal cae a «aurora», la galaxia a «medianoche»…), nunca falla.
--   · Lo ya publicado no se toca: si el autor deja de donar, su historia o su nota siguen con el diseño
--     con el que salieron (la comprobación es solo al publicar).
--   · Las apps viejas no conocen las claves nuevas: dibujan su diseño por defecto (la carátula, la nota
--     clásica). Nada se rompe.
--
-- Va DESPUÉS de etiquetas_y_respuestas.sql, disenos_historias_notas.sql y titulo_moderador.sql. Si
-- alguna vez se vuelve a pegar historias.sql o disenos_historias_notas.sql, hay que pegar este otra vez
-- (esos archivos dejan las listas como estaban). Se puede ejecutar de nuevo sin romper nada.
-- Pruebas: supabase/pruebas/disenos_donador.prueba.mjs.

-- ---------------------------------------------------------------- 1. las listas
create or replace function public.historia_estilos_donador()
returns text[] language sql immutable as $$
    select array['aurora_boreal', 'cosmos', 'fuego_liquido', 'disco_oro', 'lluvia_neon', 'prisma']
$$;

create or replace function public.nota_estilos_donador()
returns text[] language sql immutable as $$
    select array['aurora_boreal', 'cosmos', 'oro', 'prisma']
$$;

-- Las de siempre (en su orden) y, al final, las exclusivas.
create or replace function public.historia_estilos()
returns text[] language sql immutable as $$
    select array['portada', 'aurora', 'atardecer', 'sakura', 'oceano', 'bosque', 'medianoche',
                 'vinilo', 'neon', 'cristal', 'polaroid', 'ecualizador', 'cassette', 'minimal', 'holograma',
                 'revista', 'ondas']
           || public.historia_estilos_donador()
$$;

create or replace function public.nota_estilos()
returns text[] language sql immutable as $$
    select array['clasica', 'degradado', 'neon', 'cristal', 'vinilo', 'pastel', 'noche', 'fuego', 'holograma', 'minimal']
           || public.nota_estilos_donador()
$$;

-- El diseño de siempre más parecido a uno exclusivo (lo que sale si quien publica no tiene beneficios).
create or replace function public.diseno_donador_respaldo(p_estilo text, p_nota boolean)
returns text language sql immutable as $$
    select case when p_nota then
        case p_estilo when 'aurora_boreal' then 'noche' when 'cosmos' then 'noche' when 'oro' then 'vinilo'
                      when 'prisma' then 'holograma' else 'clasica' end
    else
        case p_estilo when 'aurora_boreal' then 'aurora' when 'cosmos' then 'medianoche'
                      when 'fuego_liquido' then 'atardecer' when 'disco_oro' then 'vinilo'
                      when 'lluvia_neon' then 'neon' when 'prisma' then 'holograma' else 'portada' end
    end
$$;

-- (Las restricciones de historias.estilo y notas_perfil.estilo llaman a estas funciones al insertar:
-- con las listas ampliadas ya aceptan las claves nuevas, sin tocar las tablas.)

-- ---------------------------------------------------------------- 2. publicar una historia
-- La misma firma y lo mismo que etiquetas_y_respuestas.sql + la comprobación del diseño exclusivo.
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
        est := public.diseno_donador_respaldo(est, false);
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

-- ---------------------------------------------------------------- 3. publicar una nota
-- La misma firma y lo mismo que disenos_historias_notas.sql + la comprobación del diseño exclusivo.
create or replace function public.publicar_nota(p_cancion jsonb, p_texto text default '', p_etiquetas text[] default null,
    p_estilo text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    c jsonb := public.perfil_cancion_limpia(p_cancion);
    t text := left(btrim(regexp_replace(coalesce(p_texto, ''), '\s+', ' ', 'g')), 60);
    est text := lower(btrim(coalesce(p_estilo, '')));
    hoy date := (now() at time zone 'America/Lima')::date;
    vieja public.notas_perfil;
    n public.notas_perfil;
    cambios int := 1;
begin
    if yo is null then raise exception 'Inicia sesión para publicar una nota.'; end if;
    if c is null then raise exception 'Elige una canción para tu nota.'; end if;
    if not (est = any(public.nota_estilos())) then est := 'clasica'; end if;
    if est = any(public.nota_estilos_donador()) and not public.es_premium(yo) then
        est := public.diseno_donador_respaldo(est, true);
    end if;
    select * into vieja from public.notas_perfil where user_id = yo for update;
    if vieja.id is not null and vieja.dia = hoy then
        cambios := vieja.cambios_dia + 1;
        if cambios > 20 then raise exception 'Hoy ya cambiaste tu nota muchas veces. Prueba mañana.'; end if;
    end if;
    delete from public.notas_perfil where user_id = yo;   -- sus reacciones y etiquetas se van con ella
    insert into public.notas_perfil (user_id, cancion, texto, cambios_dia, dia, estilo)
    values (yo, c, btrim(t), cambios, hoy, est) returning * into n;
    perform set_config('caudal.perfil_social_interno', '1', true);
    update public.perfiles set nota_alguna_vez = true where id = yo and not nota_alguna_vez;
    perform set_config('caudal.perfil_social_interno', '', true);
    perform public.revisar_perfil_completo_de(yo);
    perform public.etiquetar(null, n.id, p_etiquetas, 5);
    return public.nota_json(n);
end $$;

-- ---------------------------------------------------------------- 4. permisos
revoke execute on function public.publicar_historia(jsonb, integer, text, text, text, jsonb, text[]) from public, anon;
grant execute on function public.publicar_historia(jsonb, integer, text, text, text, jsonb, text[]) to authenticated;
revoke execute on function public.publicar_nota(jsonb, text, text[], text) from public, anon;
grant execute on function public.publicar_nota(jsonb, text, text[], text) to authenticated;
grant execute on function public.historia_estilos_donador(), public.nota_estilos_donador(),
    public.historia_estilos(), public.nota_estilos() to anon, authenticated;
revoke execute on function public.diseno_donador_respaldo(text, boolean) from public, anon, authenticated;
