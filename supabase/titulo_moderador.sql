-- Título «Moderador de Caudal» (moderador_caudal), 11/12.
-- Da los mismos beneficios que ser donador (marco, temas, fondo animado, fuentes, tono...), sin número de donador
-- ni salir en la pared de agradecimiento: su perfil enseña el título «Moderador de Caudal» en vez de la insignia.
-- Para que las apps ya instaladas lo desbloqueen todo sin actualizar, tipo_premium lo cuenta como 'donador'.
-- Va después de premium.sql, donadores_extra.sql y donadores_beneficios.sql. Se puede ejecutar de nuevo.

create or replace function public.es_premium(p_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
    select exists (select 1 from public.titulos_especiales te
                    where te.user_id = p_id
                      and ((te.titulo in ('donador_caudal', 'fundador_caudal', 'moderador_caudal')
                            and (te.vence is null or te.vence > now()))
                           or (te.titulo = 'invitado_caudal' and te.vence > now())));
$$;

create or replace function public.tipo_premium(p_id uuid)
returns text language sql stable security definer set search_path = public as $$
    select case
        when exists (select 1 from public.titulos_especiales te where te.user_id = p_id
                      and te.titulo = 'fundador_caudal' and (te.vence is null or te.vence > now())) then 'fundador'
        when exists (select 1 from public.titulos_especiales te where te.user_id = p_id
                      and te.titulo in ('donador_caudal', 'moderador_caudal')
                      and (te.vence is null or te.vence > now())) then 'donador'
        when exists (select 1 from public.titulos_especiales te where te.user_id = p_id
                      and te.titulo = 'invitado_caudal' and te.vence > now()) then 'prueba'
        else null end;
$$;

-- La insignia de donador solo para quien dona de verdad: un moderador que no dona enseña su título.
create or replace function public.insignia_donador_de(p_id uuid)
returns jsonb language sql stable security definer set search_path = public as $$
    select case public.tipo_premium(p_id)
        when 'fundador' then jsonb_build_object('tipo', 'fundador', 'numero', null)
        when 'donador' then
            case when exists (select 1 from public.titulos_especiales te where te.user_id = p_id
                               and te.titulo = 'donador_caudal' and (te.vence is null or te.vence > now()))
                 then jsonb_build_object('tipo', 'donador',
                          'numero', (select numero from public.numeros_donador where user_id = p_id))
            end
        else null end;
$$;

insert into public.titulos_especiales (user_id, titulo, nombre)
select id, 'moderador_caudal', 'Moderador de Caudal' from public.perfiles where usuario = 'mxtxo'
on conflict do nothing;
