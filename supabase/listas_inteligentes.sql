-- Listas inteligentes que viajan con la cuenta (02/12/2026).
-- Las apps guardan cada lista inteligente (sus reglas, no sus canciones) en «guardados» con
-- tipo = 'lista_inteligente', y la sincronización de siempre las sube y las baja. Solo hace falta
-- aceptar ese tipo nuevo. Es seguro repetirlo y no toca ninguna fila existente.
alter table public.guardados drop constraint if exists guardados_tipo_check;
alter table public.guardados add constraint guardados_tipo_check
    check (tipo in ('album', 'lista', 'artista', 'lista_inteligente'));
