-- Puntos rápidos de DJ (los 8 pads de cada canción) que viajan con la cuenta (05/12/2026).
-- Las apps (PC y teléfono) guardan los puntos de cada canción en «guardados» con
-- tipo = 'puntos_dj', id = la clave de la canción y datos = {"puntos": [s0..s7]} (segundos o null).
-- La sincronización de siempre los sube y los baja: solo hace falta aceptar ese tipo nuevo.
-- Es seguro repetirlo, no toca ninguna fila existente y conserva los tipos de antes.
alter table public.guardados drop constraint if exists guardados_tipo_check;
alter table public.guardados add constraint guardados_tipo_check
    check (tipo in ('album', 'lista', 'artista', 'lista_inteligente', 'puntos_dj'));
