// Pruebas de supabase/fiesta_dj.sql (aprobar pedidos, orden de DJ, sin repetir, filtro y topes) sobre PGlite.
//
//   node supabase/pruebas/fiesta_dj.prueba.mjs
//
// Carga esquema.sql + fiesta.sql + fiesta_dj.sql (este dos veces: debe poder repetirse).
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import path from 'node:path';
import { createRequire } from 'node:module';

const aqui = path.dirname(fileURLToPath(import.meta.url));
const sql = (n) => readFileSync(path.join(aqui, '..', n), 'utf8');
const ruta = process.env.PGLITE_RUTA || 'C:\\Users\\USER\\agenty-ai\\node_modules\\@electric-sql\\pglite';
const require = createRequire(import.meta.url);
const { PGlite } = await import(pathToFileURL(require.resolve(ruta)).href);
const { SUPABASE_FALSO } = await import('./arnes.sql.mjs');

process.on('unhandledRejection', (e) => { console.log('ERROR: ' + (e && e.message || e)); process.exit(2); });
const db = new PGlite();
await db.exec(SUPABASE_FALSO);
await db.exec(`
create schema realtime;
create table realtime.enviados (n serial, payload jsonb, evento text, tema text, privado boolean);
create function realtime.send(payload jsonb, event text, topic text, private boolean default true)
returns void language sql as $$ insert into realtime.enviados (payload, evento, tema, privado) values ($1, $2, $3, $4) $$;
`);
await db.exec(sql('esquema.sql'));
await db.exec(sql('fiesta.sql'));
await db.exec(sql('fiesta_dj.sql'));
await db.exec(sql('fiesta_dj.sql')); // repetible

let ok = 0, mal = 0;
function comprobar(nombre, cond, detalle = '') {
  if (cond) ok++; else { mal++; console.log('  FALLA: ' + nombre + (detalle ? '  -> ' + detalle : '')); }
}
async function anonimo() {
  await db.exec('reset role');
  await db.query(`select set_config('request.jwt.claim.sub', '', false)`);
  await db.exec('set role anon');
}
async function admin() { await db.exec('reset role'); }
async function rpc(nombre, args) {
  const claves = Object.keys(args);
  const r = await db.query(`select public.${nombre}(${claves.map((k, i) => `${k} => $${i + 1}`).join(', ')}) as r`,
    claves.map((k) => (args[k] !== null && typeof args[k] === 'object' && !Array.isArray(args[k]) ? JSON.stringify(args[k]) : args[k])));
  return r.rows[0].r;
}
async function falla(nombre, fn, patron) {
  try { await fn(); comprobar(nombre, false, 'no falló'); }
  catch (e) { const m = String(e.message || e); comprobar(nombre, patron ? patron.test(m) : true, 'mensaje: ' + m); }
  await anonimo();
}
// mueve el reloj de lo añadido para no chocar con el tope por minuto
async function envejecer(cod, minutos = 2) {
  await admin();
  await db.query(`update public.fiesta_canciones set anadida = anadida - make_interval(mins => $2) where codigo = $1`, [cod, minutos]);
  await anonimo();
}
const pista = (vid, titulo = 'Canción ' + vid, extra = {}) => ({ video_id: vid, titulo, artista: 'Artista', miniatura: 'https://i.ytimg.com/vi/' + vid + '/hqdefault.jpg', duracion: 200, ...extra });
const V = (n) => ('vid' + String(n).padStart(8, '0')).slice(0, 11);
const ANA = 'tokenAna-0123456789', BETO = 'tokenBeto-0123456789', CARLA = 'tokenCarla-012345678';

await anonimo();

// ================================================================ 1. lo de siempre sigue igual
console.log('Lo de siempre');
const f1 = await rpc('fiesta_crear', { p_nombre: 'Cumple', p_limite: 0 });
const COD = f1.codigo, CLAVE = f1.clave;
let v = await rpc('fiesta_ver', { p_codigo: COD });
comprobar('nace sin aprobación ni orden de DJ', v.aprobar === false && v.orden_dj === false && v.abierta === true);
comprobar('caduca en unas 12 horas', Math.abs(v.caduca - v.ahora - 12 * 3600 * 1000) < 60000, String(v.caduca - v.ahora));
comprobar('fiesta_ver no da los pendientes', v.pendientes === null);
v = await rpc('fiesta_anadir', { p_codigo: COD, p_invitado: ANA, p_pista: pista(V(1), 'Primera'), p_nombre: 'Ana' });
comprobar('sin aprobación entra a la cola', v.cola.length === 1 && v.cola[0].estado === 'cola' && v.mias === 1);
await falla('anon no lee las tablas', () => db.query('select * from public.fiesta_canciones'), /permission denied/);
await falla('anon no llama fiesta_estado', () => db.query(`select public.fiesta_estado('ABCDEF', null, true)`), /permission denied/);
await falla('anon no llama fiesta_caducar', () => db.query(`select public.fiesta_caducar('ABCDEF')`), /permission denied/);
await falla('anon no llama el filtro', () => db.query(`select public.fiesta_filtrar('x', 3)`), /permission denied/);

// ================================================================ 2. datos de ritmo
console.log('Datos de ritmo');
v = await rpc('fiesta_anadir', { p_codigo: COD, p_invitado: BETO, p_pista: pista(V(2), 'Con ritmo', { bpm: 124.5, energia: 0.72, camelot: '8a', tono_conf: 0.6 }) });
let c2 = v.cola.find((c) => c.video_id === V(2));
comprobar('guarda tempo, energía y tonalidad', c2.bpm === 124.5 && c2.energia === 0.72 && c2.camelot === '8A' && c2.tono_conf === 0.6, JSON.stringify(c2));
v = await rpc('fiesta_anadir', { p_codigo: COD, p_invitado: BETO, p_pista: pista(V(3), 'Ritmo raro', { bpm: 900, energia: 'mucha', camelot: '13C', tono_conf: -1 }) });
let c3 = v.cola.find((c) => c.video_id === V(3));
comprobar('lo fuera de rango se descarta', c3.bpm === null && c3.energia === null && c3.camelot === null && c3.tono_conf === null, JSON.stringify(c3));

// ================================================================ 3. filtro de textos
console.log('Filtro');
v = await rpc('fiesta_entrar', { p_codigo: COD, p_invitado: CARLA, p_nombre: 'Carla puta www.spam.com' });
await admin();
const nombreCarla = (await db.query(`select nombre from public.fiesta_invitados where codigo = $1 and nombre like 'Carla%'`, [COD])).rows[0].nombre;
await anonimo();
comprobar('palabrota tapada y enlace fuera en el nombre', nombreCarla === 'Carla ***', nombreCarla);
v = await rpc('fiesta_anadir', { p_codigo: COD, p_invitado: CARLA, p_pista: pista(V(4), 'Mierda de canción https://x.y/z ve a spam.net') });
const c4 = v.cola.find((c) => c.video_id === V(4));
comprobar('título filtrado', c4.titulo === '*** de canción ve a', c4.titulo);
comprobar('el nombre del invitado sale filtrado en la cola', c4.nombre === 'Carla ***', c4.nombre);
comprobar('palabras que solo se parecen no se tocan', (await (async () => { await admin(); const r = (await db.query(`select public.fiesta_filtrar('Computadora disputa reputación', 60) t`)).rows[0].t; await anonimo(); return r; })()) === 'Computadora disputa reputación');
v = await rpc('fiesta_renombrar', { p_codigo: COD, p_clave: CLAVE, p_nombre: 'La fiesta de los idiotas' });
comprobar('el nombre de la fiesta también se filtra', v.nombre === 'La fiesta de los ***', v.nombre);

// ================================================================ 4. topes contra el abuso
console.log('Topes');
await falla('3 pedidos por minuto como mucho', async () => {
  await rpc('fiesta_anadir', { p_codigo: COD, p_invitado: ANA, p_pista: pista(V(5)) });
  await rpc('fiesta_anadir', { p_codigo: COD, p_invitado: ANA, p_pista: pista(V(6)) });
  await rpc('fiesta_anadir', { p_codigo: COD, p_invitado: ANA, p_pista: pista(V(7)) }); // Ana ya llevaba 1 hace nada
}, /muy rápido/);
await envejecer(COD);
v = await rpc('fiesta_anadir', { p_codigo: COD, p_invitado: ANA, p_pista: pista(V(7)) });
comprobar('pasado el minuto vuelve a poder', v.cola.some((c) => c.video_id === V(7)));

// ================================================================ 5. aprobar pedidos
console.log('Aprobar');
await falla('ajustes sin clave', () => rpc('fiesta_ajustes', { p_codigo: COD, p_clave: 'mala', p_aprobar: true }), /Solo el anfitrión/);
v = await rpc('fiesta_ajustes', { p_codigo: COD, p_clave: CLAVE, p_aprobar: true });
comprobar('aprobación encendida', v.aprobar === true && Array.isArray(v.pendientes) && v.pendientes.length === 0);
await envejecer(COD);
v = await rpc('fiesta_anadir', { p_codigo: COD, p_invitado: BETO, p_pista: pista(V(10), 'Espera') });
comprobar('el pedido queda esperando (no en la cola)', !v.cola.some((c) => c.video_id === V(10)));
comprobar('quien pidió ve su pedido esperando', v.mis_pedidos.length === 1 && v.mis_pedidos[0].estado === 'pendiente' && v.mis_pedidos[0].mia === true, JSON.stringify(v.mis_pedidos));
comprobar('los demás solo ven cuántos esperan', v.esperando === 1 && (await rpc('fiesta_ver', { p_codigo: COD, p_invitado: ANA })).mis_pedidos.length === 0);
comprobar('cuenta para su límite', v.mias === 3, String(v.mias));
await falla('no se puede pedir dos veces lo que espera', () => rpc('fiesta_anadir', { p_codigo: COD, p_invitado: ANA, p_pista: pista(V(10)) }), /esperando que el anfitrión/);
await falla('no se vota lo que espera', async () => {
  const id = (await rpc('fiesta_ver_anfitrion', { p_codigo: COD, p_clave: CLAVE })).pendientes[0].id;
  await rpc('fiesta_votar', { p_codigo: COD, p_invitado: ANA, p_cancion: id });
}, /ya no está en la cola/);
await falla('ver como anfitrión sin clave', () => rpc('fiesta_ver_anfitrion', { p_codigo: COD, p_clave: 'mala' }), /Solo el anfitrión/);
v = await rpc('fiesta_ver_anfitrion', { p_codigo: COD, p_clave: CLAVE });
comprobar('el anfitrión ve los pendientes', v.pendientes.length === 1 && v.pendientes[0].video_id === V(10) && v.pendientes[0].mia === false);
const idEspera = v.pendientes[0].id;
v = await rpc('fiesta_decidir', { p_codigo: COD, p_clave: CLAVE, p_cancion: idEspera, p_aprobar: true });
comprobar('aprobada entra a la cola', v.cola.some((c) => c.id === idEspera) && v.pendientes.length === 0);
await falla('decidir dos veces', () => rpc('fiesta_decidir', { p_codigo: COD, p_clave: CLAVE, p_cancion: idEspera, p_aprobar: false }), /ya no está esperando/);
// rechazos: a los 3, ese invitado ya no pide
await envejecer(COD);
for (let i = 0; i < 3; i++) {
  await envejecer(COD);
  const r = await rpc('fiesta_anadir', { p_codigo: COD, p_invitado: CARLA, p_pista: pista(V(20 + i), 'Mala ' + i) });
  const id = r.mis_pedidos.find((c) => c.video_id === V(20 + i)).id;
  v = await rpc('fiesta_decidir', { p_codigo: COD, p_clave: CLAVE, p_cancion: id, p_aprobar: false });
}
comprobar('las rechazadas no entran', !v.cola.some((c) => c.titulo.startsWith('Mala')));
let vc = await rpc('fiesta_ver', { p_codigo: COD, p_invitado: CARLA });
comprobar('Carla ve sus rechazos', vc.rechazos === 3 && vc.mis_pedidos.filter((c) => c.estado === 'rechazada' && c.motivo === 'rechazada').length === 3, JSON.stringify(vc.mis_pedidos.map((c) => c.estado + ':' + c.motivo)));
comprobar('las rechazadas no cuentan para el límite', vc.mias === 1, String(vc.mias));
await envejecer(COD);
await falla('con 3 rechazos ya no pide', () => rpc('fiesta_anadir', { p_codigo: COD, p_invitado: CARLA, p_pista: pista(V(30)) }), /no aprobó 3/);
const algunaCola = (await rpc('fiesta_ver', { p_codigo: COD })).cola[0].id;
vc = await rpc('fiesta_votar', { p_codigo: COD, p_invitado: CARLA, p_cancion: algunaCola });
comprobar('pero sí vota', vc.cola.find((c) => c.id === algunaCola).vote === true);
// caducidad de los pedidos
await envejecer(COD);
v = await rpc('fiesta_anadir', { p_codigo: COD, p_invitado: BETO, p_pista: pista(V(31), 'Olvidada') });
await envejecer(COD, 31);
v = await rpc('fiesta_ver', { p_codigo: COD, p_invitado: BETO });
const olvidada = v.mis_pedidos.find((c) => c.video_id === V(31));
comprobar('a los 30 min el pedido caduca (sin escribir nada)', olvidada.estado === 'rechazada' && olvidada.motivo === 'caducada' && v.esperando === 0, JSON.stringify(olvidada));
await falla('no se aprueba uno caducado', () => rpc('fiesta_decidir', { p_codigo: COD, p_clave: CLAVE, p_cancion: olvidada.id, p_aprobar: true }), /caducó/);
v = await rpc('fiesta_anadir', { p_codigo: COD, p_invitado: ANA, p_pista: pista(V(31), 'Otra vez') });
comprobar('lo caducado se puede volver a pedir', v.mis_pedidos.some((c) => c.video_id === V(31) && c.estado === 'pendiente'));
comprobar('una caducada no cuenta como rechazo', (await rpc('fiesta_ver', { p_codigo: COD, p_invitado: BETO })).rechazos === 0);
// aprobar todos y apagar la aprobación
await envejecer(COD);
await rpc('fiesta_anadir', { p_codigo: COD, p_invitado: BETO, p_pista: pista(V(32)) });
v = await rpc('fiesta_aprobar_todos', { p_codigo: COD, p_clave: CLAVE });
comprobar('aprobar todos', v.pendientes.length === 0 && v.cola.some((c) => c.video_id === V(31)) && v.cola.some((c) => c.video_id === V(32)));
await envejecer(COD);
await rpc('fiesta_anadir', { p_codigo: COD, p_invitado: BETO, p_pista: pista(V(33)) });
v = await rpc('fiesta_ajustes', { p_codigo: COD, p_clave: CLAVE, p_aprobar: false });
comprobar('al apagar la aprobación lo que esperaba entra', v.aprobar === false && v.cola.some((c) => c.video_id === V(33)) && v.pendientes.length === 0);

// ================================================================ 6. orden de DJ
console.log('Orden de DJ');
v = await rpc('fiesta_ver_anfitrion', { p_codigo: COD, p_clave: CLAVE });
const ids = v.cola.map((c) => c.id);
const alReves = [...ids].reverse();
await falla('orden sin clave', () => rpc('fiesta_orden', { p_codigo: COD, p_clave: 'x', p_ids: alReves }), /Solo el anfitrión/);
v = await rpc('fiesta_orden', { p_codigo: COD, p_clave: CLAVE, p_ids: [alReves[0], alReves[1], alReves[0], 999999] });
comprobar('el orden enciende el modo DJ', v.orden_dj === true);
comprobar('las ordenadas van primero, el resto por votos', v.cola[0].id === alReves[0] && v.cola[1].id === alReves[1] && v.cola[0].puesto === 1 && v.cola[2].puesto === null, v.cola.map((c) => c.id + ':' + c.puesto).join());
const vInv = await rpc('fiesta_ver', { p_codigo: COD, p_invitado: ANA });
comprobar('los invitados ven el mismo orden', vInv.cola.map((c) => c.id).join() === v.cola.map((c) => c.id).join());
v = await rpc('fiesta_orden', { p_codigo: COD, p_clave: CLAVE, p_ids: alReves });
comprobar('orden completo', v.cola.map((c) => c.id).join() === alReves.join());
let t = await rpc('fiesta_tomar', { p_codigo: COD, p_clave: CLAVE });
comprobar('tomar respeta el orden de DJ', t.id === alReves[0] && t.puesto === null, JSON.stringify(t));
v = await rpc('fiesta_ajustes', { p_codigo: COD, p_clave: CLAVE, p_orden_dj: false });
comprobar('al apagarlo se olvidan los puestos y manda el voto', v.orden_dj === false && v.cola.every((c) => c.puesto === null)
  && v.cola[0].votos >= v.cola[v.cola.length - 1].votos);

// ================================================================ 7. sin repetir
console.log('Sin repetir');
await envejecer(COD);
await falla('lo que ya sonó no se vuelve a pedir', async () => {
  await rpc('fiesta_sonando', { p_codigo: COD, p_clave: CLAVE, p_pista: pista('AAAAAAAAAAA', 'Otra cosa') }); // la tomada pasa a sonada
  await rpc('fiesta_anadir', { p_codigo: COD, p_invitado: BETO, p_pista: pista(t.video_id) });
}, /ya sonó en esta fiesta/);

// ================================================================ 8. caducidad de la fiesta
console.log('Caducidad');
const f2 = await rpc('fiesta_crear', { p_nombre: 'Corta' });
await admin();
await db.query(`update public.fiestas set caduca = now() - interval '1 minute' where codigo = $1`, [f2.codigo]);
await anonimo();
v = await rpc('fiesta_ver', { p_codigo: f2.codigo });
comprobar('pasadas sus horas se ve terminada', v.abierta === false && v.caducada === true);
await falla('no se pide en una fiesta caducada', () => rpc('fiesta_anadir', { p_codigo: f2.codigo, p_invitado: ANA, p_pista: pista(V(40)) }), /pasaron sus 12 horas/);
comprobar('tomar en caducada = null', (await rpc('fiesta_tomar', { p_codigo: f2.codigo, p_clave: f2.clave })) === null);
v = await rpc('fiesta_alargar', { p_codigo: f2.codigo, p_clave: f2.clave });
comprobar('el anfitrión la alarga 12 horas', v.abierta === true && v.caducada === false && v.caduca - v.ahora > 11 * 3600 * 1000);
await falla('alargar sin clave', () => rpc('fiesta_alargar', { p_codigo: f2.codigo, p_clave: 'x' }), /Solo el anfitrión/);
v = await rpc('fiesta_cerrar', { p_codigo: f2.codigo, p_clave: f2.clave });
await falla('una cerrada no se alarga', () => rpc('fiesta_alargar', { p_codigo: f2.codigo, p_clave: f2.clave }), /ya está cerrada/);
// cerrar rechaza lo que esperaba
const f3 = await rpc('fiesta_crear', { p_nombre: 'Con espera' });
await rpc('fiesta_ajustes', { p_codigo: f3.codigo, p_clave: f3.clave, p_aprobar: true });
await rpc('fiesta_anadir', { p_codigo: f3.codigo, p_invitado: ANA, p_pista: pista(V(41)) });
await rpc('fiesta_cerrar', { p_codigo: f3.codigo, p_clave: f3.clave });
v = await rpc('fiesta_ver', { p_codigo: f3.codigo, p_invitado: ANA });
comprobar('al cerrar lo que esperaba queda caducado', v.mis_pedidos[0].estado === 'rechazada' && v.mis_pedidos[0].motivo === 'caducada');

// ================================================================ 9. realtime
await admin();
const avisos = (await db.query(`select * from realtime.enviados where tema = $1 order by n`, ['fiesta-' + COD])).rows;
comprobar('los cambios nuevos también avisan', avisos.length >= 30 && avisos.every((a, i) => i === 0 || a.payload.version > avisos[i - 1].payload.version), String(avisos.length));

console.log(`\nfiesta_dj.sql: ${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
