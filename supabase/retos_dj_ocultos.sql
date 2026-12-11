-- ================================================================ Caudal: sets ocultos del reto DJ
-- reto_dj_json devuelve además «ocultos» (los sets ocultos de esa semana) SOLO a quien tiene el módulo
-- «retos» de moderación (moderadores_modulos.sql), para que pueda devolverlos con reto_dj_ocultar(id, false)
-- aunque haya salido de la pantalla. El ranking y lo que ve el resto no cambian.
-- Va DESPUÉS de retos_dj.sql y moderadores_modulos.sql. Se puede ejecutar de nuevo sin romper nada.

CREATE OR REPLACE FUNCTION public.reto_dj_json(p_semana date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    r public.retos_dj;
    yo uuid := auth.uid();
    abierto boolean := public.reto_dj_abierto(p_semana);
begin
    select * into r from public.retos_dj where semana = p_semana;
    if not found then
        return jsonb_build_object('semana', p_semana, 'existe', false, 'abierto', abierto,
            'desde', (extract(epoch from public.reto_dj_inicio(p_semana)) * 1000)::bigint,
            'hasta', (extract(epoch from public.reto_dj_fin(p_semana)) * 1000)::bigint);
    end if;
    return jsonb_build_object(
        'semana', r.semana, 'existe', true, 'abierto', abierto, 'cerrado', r.cerrado is not null,
        'desde', (extract(epoch from public.reto_dj_inicio(r.semana)) * 1000)::bigint,
        'hasta', (extract(epoch from public.reto_dj_fin(r.semana)) * 1000)::bigint,
        'ahora', (extract(epoch from clock_timestamp()) * 1000)::bigint,
        'canciones', r.canciones,
        'votos_max', 3,
        'mis_votos', (select count(*) from public.retos_dj_votos v where v.votante = yo and v.semana = r.semana),
        'participantes', (select count(*) from public.retos_dj_sets s where s.semana = r.semana and not s.oculto),
        'mi_set', (select public.reto_dj_set_json(s, null) from public.retos_dj_sets s
                    where s.semana = r.semana and s.autor = yo),
        -- ranking: más votos primero; a igualdad, quien se inscribió antes
        'sets', coalesce((select jsonb_agg(public.reto_dj_set_json(x.s, x.n) order by x.n)
                            from (select s, row_number() over (order by s.votos desc, s.creado, s.id)::int n
                                    from public.retos_dj_sets s
                                   where s.semana = r.semana and public.reto_dj_set_visible(s)
                                   order by s.votos desc, s.creado, s.id limit 100) x), '[]'::jsonb),
        'insignias', coalesce((select jsonb_agg(jsonb_build_object('puesto', i.puesto, 'votos', i.votos,
                                                                   'titulo', i.titulo, 'set_id', i.set_id,
                                                                   'autor', public.reto_dj_autor(i.user_id))
                                                order by i.puesto)
                                 from public.retos_dj_insignias i
                                where i.semana = r.semana and not public.hay_bloqueo(yo, i.user_id)), '[]'::jsonb))
    -- moderación (módulo «retos»): los sets ocultos de la semana, para poder devolverlos
    || case when public.moderador_tiene('retos') then jsonb_build_object(
        'ocultos', coalesce((select jsonb_agg(public.reto_dj_set_json(s, null) order by s.creado)
                               from public.retos_dj_sets s where s.semana = r.semana and s.oculto), '[]'::jsonb))
       else '{}'::jsonb end;
end $function$;
