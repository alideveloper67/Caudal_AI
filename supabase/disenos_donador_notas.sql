-- ================================================================ Caudal: más diseños de nota para donadores
-- Seis diseños de nota exclusivos, sobrios y de color entero, además de los cuatro animados de
-- disenos_donador.sql:
--
--   duotono (Duotono), papel (Papel), atardecer (Atardecer), marmol (Mármol), seda (Seda), tinta (Tinta).
--
-- Reglas (las mismas de disenos_donador.sql):
--   · nota_estilos() gana las claves nuevas al final (las de siempre y las 4 exclusivas siguen en su
--     orden); nota_estilos_donador() dice cuáles son exclusivas.
--   · publicar_nota NO cambia de firma. Si alguien sin beneficios pide un diseño exclusivo, se publica con
--     su pariente de siempre (nota_diseno_respaldo): nunca falla.
--   · Lo ya publicado no se toca; las apps viejas dibujan las claves nuevas como la nota clásica.
--
-- Solo toca lo de las NOTAS: historia_estilos* y diseno_donador_respaldo (compartida con las historias)
-- se quedan como estén. Por eso el respaldo de las notas vive en su propia función, nota_diseno_respaldo.
--
-- Va DESPUÉS de disenos_donador.sql. Si se vuelve a pegar disenos_donador.sql (o disenos_historias_notas.sql),
-- hay que pegar este otra vez. Se puede ejecutar de nuevo sin romper nada.
-- Pruebas: supabase/pruebas/disenos_donador_notas.prueba.mjs.

-- ---------------------------------------------------------------- 1. las listas
create or replace function public.nota_estilos_donador()
returns text[] language sql immutable as $$
    select array['aurora_boreal', 'cosmos', 'oro', 'prisma',
                 'duotono', 'papel', 'atardecer', 'marmol', 'seda', 'tinta']
$$;

-- Las de siempre (en su orden) y, al final, las exclusivas.
create or replace function public.nota_estilos()
returns text[] language sql immutable as $$
    select array['clasica', 'degradado', 'neon', 'cristal', 'vinilo', 'pastel', 'noche', 'fuego', 'holograma', 'minimal']
           || public.nota_estilos_donador()
$$;

-- (La restricción notas_perfil_estilo_valido llama a nota_estilos() al insertar: con la lista ampliada ya
-- acepta las claves nuevas, sin tocar la tabla.)

-- El diseño de nota de siempre más parecido a uno exclusivo (lo que sale si quien publica no tiene
-- beneficios). Igual que DisenosNota.respaldo de la app.
create or replace function public.nota_diseno_respaldo(p_estilo text)
returns text language sql immutable as $$
    select case p_estilo
        when 'aurora_boreal' then 'noche' when 'cosmos' then 'noche' when 'tinta' then 'noche'
        when 'oro' then 'vinilo' when 'seda' then 'vinilo'
        when 'prisma' then 'holograma'
        when 'duotono' then 'degradado' when 'atardecer' then 'degradado'
        when 'papel' then 'minimal' when 'marmol' then 'minimal'
        else 'clasica' end
$$;

-- ---------------------------------------------------------------- 2. publicar una nota
-- La misma firma y lo mismo que disenos_donador.sql; solo cambia de qué función sale el respaldo.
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
        est := public.nota_diseno_respaldo(est);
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

-- ---------------------------------------------------------------- 3. permisos
revoke execute on function public.publicar_nota(jsonb, text, text[], text) from public, anon;
grant execute on function public.publicar_nota(jsonb, text, text[], text) to authenticated;
grant execute on function public.nota_estilos_donador(), public.nota_estilos() to anon, authenticated;
revoke execute on function public.nota_diseno_respaldo(text) from public, anon, authenticated;
