-- «Perfiles de Caudal» (explorar_perfiles), versión 3.1.3. Igual que la de premium.sql con columnas
-- nuevas AL FINAL (las apps viejas leen por nombre de clave, así que no les afectan):
--   · presentacion   su canción de presentación ({video_id, titulo, artista, miniatura, inicio} o null)
--   · compatibilidad 0..100 o null: lo que se parecen tus gustos y los suyos. Artistas escuchados en 120
--                    días (como afinidad_entre) pesan 70 % y géneros (como generos_de) 30 %; cada parte
--                    cuenta solo si los dos tienen datos. Null si ocultó sus estadísticas (mostrar_top).
--                    Solo el porcentaje: nunca la lista del otro.
--   · te_sigue, lo_sigo, seguidores, puedo_seguir   lo de seguir, en la misma consulta (antes la app
--                    pedía perfil_seguimiento tarjeta por tarjeta)
--   · amigos_comun   cuántos amigos tienen en común
-- Sin búsqueda, los más afines salen primero.
-- Se puede ejecutar de nuevo sin romper nada.

begin;

drop function if exists public.explorar_perfiles(text, integer, integer);

create function public.explorar_perfiles(p_busqueda text default '', p_limite integer default 30, p_desde integer default 0)
returns table(id uuid, usuario text, nombre text, foto_url text, bio text, cancion_fav jsonb, color_perfil text,
              relacion text, likes integer, di_like boolean, num_subidas integer, es_artista boolean, fundador boolean,
              fundador_caudal boolean, titulos jsonb, banner_url text, marco text, efecto_nombre text,
              presentacion jsonb, compatibilidad integer, te_sigue boolean, lo_sigo boolean, seguidores integer,
              puedo_seguir boolean, amigos_comun integer)
language sql
stable security definer
set search_path = public
as $$
    with busca as (
        select replace(replace(coalesce(trim(p_busqueda), ''), '%', ''), '_', '') as t
    ), cand as materialized (
        select p.*
        from public.perfiles p
        where auth.uid() is not null
          and p.id <> auth.uid()
          and p.perfil_publico
          and public.es_mayor(p.id)
          and not public.hay_bloqueo(auth.uid(), p.id)
          and (coalesce(trim(p_busqueda), '') = ''
               or p.usuario ilike '%' || (select t from busca) || '%'
               or p.nombre  ilike '%' || (select t from busca) || '%')
    ), mios as (
        select lower(coalesce(e.datos -> 'artistas' -> 0 ->> 'nombre', e.datos ->> 'artista', '')) as a, count(*)::float as n
        from public.escuchas e
        where e.user_id = auth.uid() and e.fecha > now() - interval '120 days'
        group by 1
    ), total_mio as (
        select coalesce(sum(n), 0) as t from mios
    ), suyos as materialized (
        select e.user_id, lower(coalesce(e.datos -> 'artistas' -> 0 ->> 'nombre', e.datos ->> 'artista', '')) as a,
               count(*)::float as n
        from public.escuchas e
        join cand c on c.id = e.user_id
        where e.fecha > now() - interval '120 days'
        group by 1, 2
    ), afin as (
        select s.user_id, sum(s.n) as total,
               coalesce(sum(least(s.n, m.n)) filter (where s.a <> '' and m.a is not null), 0) as comun
        from suyos s left join mios m on m.a = s.a
        group by 1
    ), mis_generos as materialized (
        select public.generos_de(auth.uid()) as g
    ), sus_generos as materialized (
        select c.id, public.generos_de(c.id) as g from cand c
    ), mis_amigos as materialized (
        select case when a.de = auth.uid() then a.para else a.de end as amigo
        from public.amistades a
        where a.estado = 'aceptada' and auth.uid() in (a.de, a.para)
    ), calc as materialized (
        select c.id,
               case when tm.t > 0 and af.total > 0
                    then round(least(1.0, af.comun / greatest(tm.t, af.total) * 1.6) * 100)::int end as v_art,
               case when cardinality(mg.g) > 0 and cardinality(sg.g) > 0
                    then round(100.0 * cardinality(array(select x from unnest(mg.g) x intersect select y from unnest(sg.g) y))
                               / least(cardinality(mg.g), cardinality(sg.g)))::int end as v_gen,
               c.mostrar_top
        from cand c
        cross join total_mio tm
        cross join mis_generos mg
        join sus_generos sg on sg.id = c.id
        left join afin af on af.user_id = c.id
    ), compat as materialized (
        select k.id,
               case when not coalesce(k.mostrar_top, true) then null
                    when k.v_art is not null and k.v_gen is not null then round(0.7 * k.v_art + 0.3 * k.v_gen)::int
                    else coalesce(k.v_art, k.v_gen) end as pct
        from calc k
    )
    select p.id, p.usuario, p.nombre, p.foto_url, p.bio, p.cancion_fav, p.color_perfil,
           public.relacion_con(p.id),
           (select count(*)::int from public.likes_perfil l where l.a = p.id),
           exists (select 1 from public.likes_perfil l where l.a = p.id and l.quien = auth.uid()),
           (select count(*)::int from public.canciones_subidas s where s.user_id = p.id and s.estado = 'publicada'),
           (select count(*) from public.likes_perfil l where l.a = p.id) >= 200,
           coalesce(p.numero <= 100, false),
           exists (select 1 from public.titulos_especiales te where te.user_id = p.id and te.titulo = 'fundador_caudal'),
           public.titulos_vigentes(p.id),
           p.banner_url,
           public.marco_de(p.id), public.efecto_de(p.id),
           p.presentacion,
           cp.pct,
           exists (select 1 from public.seguidores s where s.quien = p.id and s.a = auth.uid()),
           exists (select 1 from public.seguidores s where s.quien = auth.uid() and s.a = p.id),
           public.contar_seguidores(p.id),
           public.puedo_seguir(p.id),
           (select count(*)::int from mis_amigos ma
             where exists (select 1 from public.amistades a2
                            where least(a2.de, a2.para) = least(p.id, ma.amigo)       -- usa el índice amistades_par
                              and greatest(a2.de, a2.para) = greatest(p.id, ma.amigo)
                              and a2.estado = 'aceptada'))
    from cand p
    join compat cp on cp.id = p.id
    order by case when coalesce(trim(p_busqueda), '') = '' then coalesce(cp.pct, -1) else 0 end desc,
             (p.foto_url is not null) desc, (p.cancion_fav is not null or p.presentacion is not null) desc,
             p.creado desc, p.id
    limit least(greatest(p_limite, 1), 60) offset greatest(p_desde, 0);
$$;

revoke all on function public.explorar_perfiles(text, integer, integer) from public, anon;
grant execute on function public.explorar_perfiles(text, integer, integer) to authenticated;  -- service_role lo recibe por los permisos por defecto de Supabase

commit;
