// Pruebas de supabase/visto_mensajes.sql sobre PGlite.
//
//   node supabase/pruebas/visto_mensajes.prueba.mjs
//
// Carga todo lo que va antes y ejecuta el archivo nuevo DOS veces (se puede repetir sin romper).
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { randomUUID } from 'node:crypto';
import path from 'node:path';
import { createRequire } from 'node:module';

const aqui = path.dirname(fileURLToPath(import.meta.url));
const sql = (n) => readFileSync(path.join(aqui, '..', n), 'utf8');
const ruta = process.env.PGLITE_RUTA
  || 'C:\\Users\\USER\\agenty-ai\\node_modules\\@electric-sql\\pglite';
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
grant usage on schema realtime to anon, authenticated;
`);
const base = ['esquema.sql', 'social.sql', 'listas.sql', 'listas_perfil.sql', 'premium.sql', 'perfil_portada.sql',
  'logros.sql', 'cumpleanos.sql', 'perfil_publico_defecto.sql', 'perfil_social.sql', 'grupos.sql',
  'notificaciones_dispositivo.sql', 'notificaciones_v2.sql', 'historias.sql', 'likes_respuestas.sql',
  'mascotas_propias.sql', 'retos_dj.sql', 'etiquetas_y_respuestas.sql'];
for (const f of base) {
  try { await db.exec(sql(f)); } catch (e) { console.log('Al cargar ' + f + ': ' + e.message); process.exit(2); }
}

let ok = 0, mal = 0;
function comprobar(nombre, cond, detalle = '') {
  if (cond) ok++; else { mal++; console.log('  FALLA: ' + nombre + (detalle ? '  -> ' + detalle : '')); }
}
const personas = {};
async function nuevaPersona(usuario) {
  const r = await db.query(
    `insert into auth.users (id, email, raw_user_meta_data)
     values (gen_random_uuid(), $1, jsonb_build_object('usuario', $2::text, 'nombre', $3::text)) returning id`,
    [usuario + '@prueba.test', usuario, usuario.charAt(0).toUpperCase() + usuario.slice(1)]);
  personas[usuario] = r.rows[0].id;
  await db.query(`update public.perfiles set fecha_nacimiento = '1990-05-05' where id = $1`, [r.rows[0].id]);
}
let quienSoy = null;
async function como(u) {
  quienSoy = u;
  await db.exec('reset role');
  await db.query(`select set_config('request.jwt.claim.sub', $1, false)`, [personas[u]]);
  await db.exec('set role authenticated');
}
async function anonimo() {
  quienSoy = '__anon';
  await db.exec('reset role');
  await db.query(`select set_config('request.jwt.claim.sub', '', false)`);
  await db.exec('set role anon');
}
async function admin() { quienSoy = '__admin'; await db.exec('reset role'); }
async function q(t, p = []) { return (await db.query(t, p)).rows; }
async function uno(t, p = []) { const r = await q(t, p); return Object.values(r[0])[0]; }
async function volver() { if (quienSoy === '__admin') await admin(); else if (quienSoy === '__anon') await anonimo(); else await como(quienSoy); }
async function falla(nombre, fn, patron) {
  try { await fn(); comprobar(nombre, false, 'no falló'); }
  catch (e) { comprobar(nombre, patron ? patron.test(String(e.message)) : true, String(e.message)); }
  await volver();
}
const amistad = (a, b) => q(`insert into amistades (de, para, estado, respondido) values ($1, $2, 'aceptada', now())`,
  [personas[a], personas[b]]);
const escribir = (chat, t) => q(`insert into mensajes (chat, autor, texto) values ($1, auth.uid(), $2)`, [chat, t]);
const visto = (chat) => uno(`select chat_visto($1::uuid)`, [chat]);
const espera = () => new Promise((r) => setTimeout(r, 15));

for (const u of ['ana', 'beto', 'caro', 'dani', 'eva', 'fan']) await nuevaPersona(u);
await admin();
await amistad('ana', 'beto');
await amistad('ana', 'caro');
await amistad('ana', 'dani');

// ---- el archivo se aplica dos veces (también con datos de antes) y no rompe
await como('ana');
const chatViejo = await uno(`select abrir_chat($1::uuid)`, [personas.dani]);
await escribir(chatViejo, 'mensaje de antes');
await admin();
for (const vez of [1, 2]) {
  try { await db.exec(sql('visto_mensajes.sql')); comprobar('se aplica la vez ' + vez, true); }
  catch (e) { comprobar('se aplica la vez ' + vez, false, e.message); process.exit(2); }
}
comprobar('el ajuste nace encendido', (await uno(`select confirmaciones_lectura from perfiles where id = $1`, [personas.ana])) === true);

// ================================================================ chat privado
console.log('Chat privado');
await como('ana');
const chat = await uno(`select abrir_chat($1::uuid)`, [personas.beto]);
await escribir(chat, 'hola beto');
let v = await visto(chat);
comprobar('recién enviado: activo y sin ver', v.activo === true && v.mias === true && v.ultimo_mio_visto === false && v.ultimo_mio,
  JSON.stringify(v));
await espera();
await como('beto');
await q(`select marcar_leido($1::uuid)`, [chat]);
await como('ana');
v = await visto(chat);
comprobar('beto abre el chat → visto', v.ultimo_mio_visto === true && v.visto, JSON.stringify(v));
const primeraVez = v.visto;
await espera();
await como('beto');
await q(`select marcar_leido($1::uuid)`, [chat]);
await como('ana');
v = await visto(chat);
comprobar('volver a abrir sin nada nuevo no cambia la hora (es la primera lectura)',
  new Date(v.visto).getTime() === new Date(primeraVez).getTime(), `${v.visto} vs ${primeraVez}`);
await escribir(chat, 'otro más');
v = await visto(chat);
comprobar('un mensaje nuevo vuelve a «Enviado»', v.ultimo_mio_visto === false, JSON.stringify(v));
comprobar('beto no ve mis vistos como suyos', (await (async () => { await como('beto'); const r = await visto(chat); await como('ana'); return r.ultimo_mio; })()) == null);

// la lista de chats trae el check
let lista = await q(`select x from mis_chats_v2() x`);
let fila = lista.map((r) => r.x).find((x) => x.id === chat);
comprobar('mis_chats_v2 trae lo de mis_chats y el visto', fila && fila.usuario === 'beto' && fila.ultimo_visto === false
  && fila.confirmaciones === true && 'sin_leer' in fila && 'marco' in fila, JSON.stringify(fila));
comprobar('mis_chats_v2 tiene los mismos chats que mis_chats',
  lista.length === Number(await uno(`select count(*) from mis_chats()`)));

// leer desde la notificación cuenta como visto
const tokenBeto = randomUUID();
await como('beto');
await q(`select registrar_dispositivo_aviso($1::uuid)`, [tokenBeto]);
await espera();
await anonimo();
await uno(`select leer_desde_aviso($1::uuid, 'chat', $2)`, [tokenBeto, chat]);
await como('ana');
v = await visto(chat);
comprobar('«Marcar como leído» desde la notificación cuenta como visto', v.ultimo_mio_visto === true, JSON.stringify(v));
lista = await q(`select x from mis_chats_v2() x`);
fila = lista.map((r) => r.x).find((x) => x.id === chat);
comprobar('la lista muestra el doble check', fila.ultimo_visto === true, JSON.stringify(fila));

// responder desde la notificación también
await escribir(chat, 'y esto?');
await espera();
await anonimo();
await uno(`select responder_desde_aviso($1::uuid, 'chat', $2, 'sí!')`, [tokenBeto, chat]);
await como('ana');
v = await visto(chat);
comprobar('responder desde la notificación cuenta como visto', v.ultimo_mio_visto === true, JSON.stringify(v));

// ================================================================ privacidad recíproca
console.log('Privacidad');
await como('beto');
comprobar('beto lee su ajuste', (await uno(`select mi_ajuste_confirmaciones()`)) === true);
comprobar('beto lo apaga', (await uno(`select ajustar_confirmaciones(false)`)) === false);
comprobar('queda guardado', (await uno(`select mi_ajuste_confirmaciones()`)) === false);
await como('ana');
await escribir(chat, 'mensaje con beto en privado');
await espera();
await como('beto');
await q(`select marcar_leido($1::uuid)`, [chat]);
v = await visto(chat);
comprobar('con el ajuste apagado, beto tampoco ve los vistos de ana', v.activo === false && v.mias === false && v.visto === null,
  JSON.stringify(v));
await como('ana');
v = await visto(chat);
comprobar('ana no ve si beto leyó (beto lo apagó)', v.activo === false && v.visto === null && v.ultimo_mio_visto === false,
  JSON.stringify(v));
fila = (await q(`select x from mis_chats_v2() x`)).map((r) => r.x).find((x) => x.id === chat);
comprobar('en la lista tampoco', fila.ultimo_visto === false && fila.confirmaciones === false && fila.visto === null, JSON.stringify(fila));
await como('beto');
await q(`select ajustar_confirmaciones(true)`);
await como('ana');
v = await visto(chat);
comprobar('lo leído con el ajuste apagado no se destapa al encenderlo', v.activo === true && v.ultimo_mio_visto === false,
  JSON.stringify(v));
await espera();
await como('beto');
await q(`select marcar_leido($1::uuid)`, [chat]);
await como('ana');
v = await visto(chat);
comprobar('si vuelve a leer con el ajuste encendido sí cuenta', v.ultimo_mio_visto === true, JSON.stringify(v));
// si quien lo apaga es ana, ella deja de ver los de beto
await q(`select ajustar_confirmaciones(false)`);
v = await visto(chat);
comprobar('quien apaga el ajuste deja de ver los vistos de los demás', v.activo === false && v.visto === null, JSON.stringify(v));
await q(`select ajustar_confirmaciones(true)`);

// ================================================================ bloqueos
console.log('Bloqueos');
await admin();
await q(`insert into bloqueos (quien, a) values ($1, $2)`, [personas.beto, personas.ana]);
await como('ana');
v = await visto(chat);
comprobar('con bloqueo no se ve el visto', v.activo === false && v.visto === null, JSON.stringify(v));
await admin();
await q(`delete from bloqueos where quien = $1`, [personas.beto]);

// ================================================================ quien no es del chat
console.log('Ajenos');
await como('caro');
comprobar('caro no ve el visto de un chat ajeno', (await visto(chat)) === null);
await falla('caro no lee leido_* ni visto_* de chats directo', () => q(`select visto_a, visto_b from chats`), /permission denied/);
await falla('ni leido_*', () => q(`select leido_a from chats`), /permission denied/);
await como('ana');
comprobar('ana sigue leyendo sus chats (columnas de siempre)', (await q(`select id, a, b, creado, ultimo from chats`)).length >= 1);
comprobar('y sus mensajes', (await q(`select id from mensajes where chat = $1`, [chat])).length >= 3);
await escribir(chat, 'se sigue escribiendo');
comprobar('escribir sigue funcionando', true);
comprobar('mis_chats de siempre sigue igual', (await q(`select * from mis_chats()`)).length >= 1);

// ================================================================ anon sin permisos
console.log('Anónimo');
await anonimo();
for (const [n, f] of [['chat_visto', `select chat_visto('${chat}'::uuid)`], ['mis_chats_v2', `select * from mis_chats_v2()`],
  ['mi_ajuste_confirmaciones', `select mi_ajuste_confirmaciones()`], ['ajustar_confirmaciones', `select ajustar_confirmaciones(false)`],
  ['grupo_vistos', `select * from grupo_vistos(gen_random_uuid(), '{1}')`], ['grupo_visto_mensaje', `select grupo_visto_mensaje(1)`],
  ['confirma_lectura', `select confirma_lectura(gen_random_uuid())`]]) {
  await falla('anon no puede ' + n, () => q(f), /permission denied/);
}
await falla('anon no lee chats', () => q(`select id from chats`), /permission denied/);
await como('ana');
await falla('la ayuda interna no se llama desde la app', () => q(`select confirma_lectura($1::uuid)`, [personas.beto]), /permission denied/);

// ================================================================ grupos
console.log('Grupos');
await como('ana');
const g = await uno(`select grupo_crear('Los panas', 'nada', 'abierto')`);
for (const u of ['beto', 'caro', 'eva']) { await como(u); await q(`select grupo_unirse($1::uuid)`, [g.id]); }
await espera();
await como('ana');
const m1 = await uno(`select grupo_enviar($1::uuid, 'hola grupo')`, [g.id]);
const vistos = async (ids) => (await q(`select x from grupo_vistos($1::uuid, $2::bigint[]) x`, [g.id, ids])).map((r) => r.x);
let r = await vistos([m1.id]);
comprobar('recién enviado: visto por 0 de 3', r.length === 1 && r[0].vistos === 0 && r[0].total === 3, JSON.stringify(r));
await espera();
await como('beto'); await q(`select grupo_leido($1::uuid)`, [g.id]);
await espera();
await como('caro'); await q(`select grupo_leido($1::uuid)`, [g.id]);
await como('ana');
r = await vistos([m1.id]);
comprobar('visto por 2', r[0].vistos === 2 && r[0].total === 3, JSON.stringify(r));
let info = await uno(`select grupo_visto_mensaje($1)`, [m1.id]);
comprobar('la info lista a quién lo vio y a quién le falta',
  info.vistos.map((x) => x.usuario).sort().join() === 'beto,caro' && info.faltan.map((x) => x.usuario).join() === 'eva'
  && info.vistos.every((x) => x.cuando), JSON.stringify(info));
const cuandoBeto = info.vistos.find((x) => x.usuario === 'beto').cuando;
await espera();
await como('beto'); await q(`select grupo_leido($1::uuid)`, [g.id]);
await como('ana');
info = await uno(`select grupo_visto_mensaje($1)`, [m1.id]);
comprobar('la hora es la primera vez que lo vio', new Date(info.vistos.find((x) => x.usuario === 'beto').cuando).getTime()
  === new Date(cuandoBeto).getTime(), JSON.stringify(info.vistos));

// en grupos se cuenta aunque el ajuste esté apagado (como en WhatsApp)
await como('eva'); await q(`select ajustar_confirmaciones(false)`); await espera(); await q(`select grupo_leido($1::uuid)`, [g.id]);
await como('ana');
r = await vistos([m1.id]);
comprobar('en grupos cuenta aunque el ajuste esté apagado', r[0].vistos === 3, JSON.stringify(r));

// los mensajes ajenos no se cuentan ni se abren
await como('beto');
const mb = await uno(`select grupo_enviar($1::uuid, 'yo también')`, [g.id]);
await como('ana');
r = await vistos([m1.id, mb.id]);
comprobar('solo se cuentan mis mensajes', r.length === 1 && r[0].id === m1.id, JSON.stringify(r));
await falla('no se abre la info de un mensaje ajeno', () => q(`select grupo_visto_mensaje($1)`, [mb.id]), /tus propios mensajes/);

// bloqueos: quien tiene bloqueo conmigo no sale ni cuenta
await admin();
await q(`insert into bloqueos (quien, a) values ($1, $2)`, [personas.caro, personas.ana]);
await como('ana');
r = await vistos([m1.id]);
info = await uno(`select grupo_visto_mensaje($1)`, [m1.id]);
comprobar('con bloqueo no cuenta ni sale', r[0].total === 2 && r[0].vistos === 2
  && !info.vistos.some((x) => x.usuario === 'caro') && !info.faltan.some((x) => x.usuario === 'caro'), JSON.stringify([r, info]));
await admin();
await q(`delete from bloqueos where quien = $1`, [personas.caro]);

// quien entra después del mensaje no cuenta
await como('dani'); await q(`select grupo_unirse($1::uuid)`, [g.id]);
await como('ana');
r = await vistos([m1.id]);
comprobar('quien entró después no cuenta', r[0].total === 3, JSON.stringify(r));

// quien no es miembro no ve nada
await como('fan');
await falla('un no miembro no pide vistos', () => q(`select * from grupo_vistos($1::uuid, $2::bigint[])`, [g.id, [m1.id]]), /no estás en este grupo/);
await falla('un no miembro no abre la info', () => q(`select grupo_visto_mensaje($1)`, [m1.id]), /no existe/);
await falla('nadie lee grupo_lecturas directo', () => q(`select * from grupo_lecturas`), /permission denied/);
// quien sale deja de contar
await como('beto'); await q(`select grupo_salir($1::uuid)`, [g.id]);
await como('ana');
r = await vistos([m1.id]);
comprobar('quien sale del grupo deja de contar', r[0].total === 2, JSON.stringify(r));

// leer el grupo desde la notificación cuenta
const m2 = await uno(`select grupo_enviar($1::uuid, 'segundo')`, [g.id]);
const tokenCaro = randomUUID();
await como('caro'); await q(`select registrar_dispositivo_aviso($1::uuid)`, [tokenCaro]);
await espera();
await anonimo(); await uno(`select leer_desde_aviso($1::uuid, 'grupo', $2)`, [tokenCaro, g.id]);
await como('ana');
r = await vistos([m2.id]);
comprobar('leer el grupo desde la notificación cuenta', r[0].vistos >= 1, JSON.stringify(r));

// ================================================================ idempotencia
console.log('Repetir el archivo');
await admin();
const antesLect = Number(await uno(`select count(*) from grupo_lecturas`));
const antesVisto = await uno(`select visto_b::text from chats where id = $1`, [chat]);
await db.exec(sql('visto_mensajes.sql'));
comprobar('repetir no toca grupo_lecturas', Number(await uno(`select count(*) from grupo_lecturas`)) === antesLect);
comprobar('repetir no toca los vistos', (await uno(`select visto_b::text from chats where id = $1`, [chat])) === antesVisto);
comprobar('repetir respeta el ajuste', (await uno(`select confirmaciones_lectura from perfiles where id = $1`, [personas.eva])) === false);

console.log(`\n${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
