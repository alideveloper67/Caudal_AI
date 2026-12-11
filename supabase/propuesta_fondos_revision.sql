-- ================================================================ Caudal: PROPUESTA (no aplicada)
-- Que los fondos de perfil reportados los revise también quien tiene el módulo «revision» de la moderación
-- (hoy solo los dueños de Caudal: fondos_reportados y revisar_fondo_perfil de donadores_beneficios.sql).
--
-- Basta con ampliar fondo_soy_dueno(): solo la usan esas dos funciones y el permiso del disparador
-- perfil_beneficios_validar para quitar el fondo al revisarlo. Nada más cambia (ni tablas ni firmas).
-- En la app, después, se enseña la tarjeta «Fondos de perfil reportados» con el módulo «revision»
-- (moderacion_pagina.dart: cambiar `if (m.dueno)` por `if (m.tiene(ModuloModeracion.revision))`).
--
-- Va DESPUÉS de donadores_beneficios.sql y moderadores_modulos.sql. Si se vuelve a pegar
-- donadores_beneficios.sql, hay que pegar este otra vez. Se puede ejecutar de nuevo sin romper nada.
-- Pruebas: supabase/pruebas/propuesta_fondos_revision.prueba.mjs.

create or replace function public.fondo_soy_dueno()
returns boolean language sql stable security definer set search_path = public as $$
    select auth.uid() is not null and (
        exists (select 1 from public.titulos_especiales where user_id = auth.uid() and titulo = 'fundador_caudal')
        or public.moderador_tiene('revision'))
$$;

revoke execute on function public.fondo_soy_dueno() from public, anon, authenticated;
