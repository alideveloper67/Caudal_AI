// Pruebas de supabase/likes_respuestas.sql (me gusta y respuestas a notas e historias) sobre PGlite.
//
//   node supabase/pruebas/likes_respuestas.prueba.mjs
//
// Carga todo lo que va antes (con notificaciones_v2.sql para los avisos) y ejecuta likes_respuestas.sql
// DOS veces (se puede repetir sin romper). realtime.send se simula y anota cada ping.
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { createHash, randomUUID } from 'node:crypto';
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
for (const f of ['esquema.sql', 'social.sql', 'listas.sql', 'listas_perfil.sql', 'premium.sql', 'perfil_portada.sql',
  'logros.sql', 'cumpleanos.sql', 'perfil_publico_defecto.sql', 'perfil_social.sql', 'grupos.sql',
  'notificaciones_dispositivo.sql', 'notificaciones_v2.sql', 'historias.sql',
  'likes_respuestas.sql', 'likes_respuestas.sql']) {
  await db.exec(sql(f));
}

let ok = 0, mal = 0;
function comprobar(nombre, cond, detalle = '') {
  if (cond) ok++; else { mal++; console.log('  FALLA: ' + nombre + (detalle ? '  -> ' + detalle : '')); }
}
const personas = {};
async function nuevaPersona(usuario, nacimiento = `'1990-05-05'::date`) {
  const r = await db.query(
    `insert into auth.users (id, email, raw_user_meta_data)
     values (gen_random_uuid(), $1, jsonb_build_object('usuario', $2::text, 'nombre', $3::text)) returning id`,
    [usuario + '@prueba.test', usuario, usuario.charAt(0).toUpperCase() + usuario.slice(1)]);
  personas[usuario] = r.rows[0].id;
  await db.query(`update public.perfiles set fecha_nacimiento = ${nacimiento} where id = $1`, [r.rows[0].id]);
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
const temaDe = (token) => 'av-' + createHash('sha256').update('caudal-aviso:' + token.toLowerCase()).digest('hex');
async function pings(token) {
  const yo = quienSoy;
  await admin();
  const n = Number(await uno(`select count(*) from realtime.enviados where tema = $1`, [temaDe(token)]));
  quienSoy = yo; await volver();
  return n;
}
const cancion = (id) => JSON.stringify({ video_id: id, titulo: 'Canción ' + id, artista: 'Artista', miniatura: 'https://i.ytimg.com/vi/' + id + '/hq.jpg' });
const amistad = (a, b) => q(`insert into amistades (de, para, estado, respondido) values ($1, $2, 'aceptada', now())`,
  [personas[a], personas[b]]);

// ana: pública, adulta · beto: amigo · fan: extraño adulto (ve lo público) · caro: privada, amiga de beto
// malo: amigo de ana que luego la bloquea
for (const u of ['ana', 'beto', 'fan', 'caro', 'malo']) await nuevaPersona(u);
await admin();
await amistad('ana', 'beto');
await amistad('ana', 'malo');
await amistad('caro', 'beto');
await como('caro');
await q(`update perfiles set perfil_publico = false where id = auth.uid()`);
const tokenAna = randomUUID();
await como('ana');
await q(`select registrar_dispositivo_aviso($1::uuid)`, [tokenAna]);

// ================================================================ notas
console.log('Notas');
await como('ana');
const nota = await uno(`select publicar_nota($1::jsonb, 'Hoy suena esto')`, [cancion('nnnnnnnnnnn')]);
await como('caro');
const notaCaro = await uno(`select publicar_nota($1::jsonb, 'La mía')`, [cancion('ccccccccccc')]);

await como('beto');
let n = await uno(`select me_gusta_nota($1, true)`, [nota.id]);
comprobar('me gusta a la nota de un amigo', n && n.mi_reaccion === '💖' && n.total_reacciones === 1, JSON.stringify(n));
n = await uno(`select me_gusta_nota($1, true)`, [nota.id]);
comprobar('dos veces no suma dos', n.total_reacciones === 1);
await como('fan');
n = await uno(`select me_gusta_nota($1)`, [nota.id]);
comprobar('un extraño puede dar me gusta a la nota de un perfil público', n.mi_reaccion === '💖' && n.total_reacciones === 2);
comprobar('quien no es el dueño no ve quién dio me gusta', Array.isArray(n.reacciones) && n.reacciones.length === 0);
await falla('a la nota de un perfil privado que no es amigo, no', () => q(`select me_gusta_nota($1, true)`, [notaCaro.id]), /ya no está/);
await como('ana');
n = await uno(`select nota_de('ana')`);
comprobar('la dueña ve el total y los nombres', n.total_reacciones === 2 && n.reacciones.length === 2
  && n.reacciones.every((r) => r.emoji === '💖'), JSON.stringify(n.reacciones));
await falla('nadie da me gusta a lo suyo', () => q(`select me_gusta_nota($1, true)`, [nota.id]), /propia/);
await como('fan');
n = await uno(`select me_gusta_nota($1, false)`, [nota.id]);
comprobar('quitar el me gusta', n.mi_reaccion === null && n.total_reacciones === 1, JSON.stringify(n));
// una reacción vieja con otro emoji cuenta como me gusta y no se pisa
await como('malo');
await q(`select reaccionar_nota($1, '🔥')`, [nota.id]);
n = await uno(`select me_gusta_nota($1, true)`, [nota.id]);
comprobar('una reacción vieja ya cuenta como me gusta', n.mi_reaccion === '🔥' && n.total_reacciones === 2, JSON.stringify(n));
// el aviso de reacciones de siempre recoge los me gusta
const antesNota = await pings(tokenAna);
await como('fan');
await q(`select me_gusta_nota($1, true)`, [nota.id]);
comprobar('un me gusta a la nota avisa al instante', (await pings(tokenAna)) === antesNota + 1);
await anonimo();
await falla('sin sesión no se da me gusta', () => q(`select me_gusta_nota($1, true)`, [nota.id]), /permission denied/i);
await como('beto');
await falla('las tablas nuevas no se leen directamente', () => q(`select * from historias_likes`), /permission denied/i);
await falla('ni las respuestas', () => q(`select * from notas_respuestas`), /permission denied/i);

// ---------------------------------------------------------------- responder a una nota
console.log('Responder a una nota');
await como('beto');
let r = await uno(`select responder_nota($1, '  Qué buena  ')`, [nota.id]);
comprobar('responder devuelve el chat y los dos mensajes', r && r.chat && r.mensaje > 0 && r.tarjeta > 0, JSON.stringify(r));
let msgs = await q(`select autor, texto, pista from mensajes where chat = $1 order by id`, [r.chat]);
comprobar('llegan la tarjeta de la nota y el texto', msgs.length === 2 && msgs[0].pista.nota.id === Number(nota.id)
  && msgs[0].pista.nota.texto === 'Hoy suena esto' && msgs[0].pista.video_id === 'nnnnnnnnnnn' && msgs[1].texto === 'Qué buena',
  JSON.stringify(msgs));
r = await uno(`select responder_nota($1, 'otra')`, [nota.id]);
comprobar('la tarjeta va una sola vez por nota', r.tarjeta === null);
await como('ana');
const chats = await q(`select * from mis_chats()`);
comprobar('a ana le llega como mensajes sin leer', chats.length === 1 && chats[0].sin_leer === 3, JSON.stringify(chats));
await falla('nadie responde a su propia nota', () => q(`select responder_nota($1, 'hola')`, [nota.id]), /propia/);
await como('fan');
await falla('quien no es amigo no responde', () => q(`select responder_nota($1, 'hola')`, [nota.id]), /amigos/);
await como('beto');
await falla('vacío no se manda', () => q(`select responder_nota($1, '   ')`, [nota.id]), /Escribe algo/);

// ================================================================ historias
console.log('Historias');
await como('ana');
const h = await uno(`select publicar_historia($1::jsonb, 30, 'Mi historia')`, [cancion('hhhhhhhhhhh')]);
await como('caro');
const hCaro = await uno(`select publicar_historia($1::jsonb, 30)`, [cancion('kkkkkkkkkkk')]);

await como('beto');
let l = await uno(`select likes_historia($1)`, [h.id]);
comprobar('el estado empieza sin me gusta', l && l.me_gusta === false && l.es_mia === false, JSON.stringify(l));
comprobar('quien no es el dueño no ve el total ni los nombres', !('total' in l) && !('personas' in l));
const antesHist = await pings(tokenAna);
l = await uno(`select me_gusta_historia($1, true)`, [h.id]);
comprobar('me gusta a una historia', l.me_gusta === true);
comprobar('un me gusta a una historia avisa al instante', (await pings(tokenAna)) === antesHist + 1);
await uno(`select me_gusta_historia($1, true)`, [h.id]);
comprobar('dos veces no avisa dos veces', (await pings(tokenAna)) === antesHist + 1);
await como('fan');
l = await uno(`select me_gusta_historia($1)`, [h.id]);
comprobar('un extraño puede dar me gusta a la historia de un perfil público', l.me_gusta === true);
comprobar('la historia de un perfil privado no se ve', (await uno(`select likes_historia($1)`, [hCaro.id])) === null);
await falla('ni se le da me gusta', () => q(`select me_gusta_historia($1, true)`, [hCaro.id]), /ya no está/);
await como('ana');
l = await uno(`select likes_historia($1)`, [h.id]);
comprobar('la dueña ve el total y quién', l.es_mia === true && l.total === 2 && l.personas.length === 2
  && l.personas.some((p) => p.usuario === 'beto' && p.nombre === 'Beto'), JSON.stringify(l));
await falla('nadie da me gusta a su propia historia', () => q(`select me_gusta_historia($1, true)`, [h.id]), /propia/);
await como('fan');
l = await uno(`select me_gusta_historia($1, false)`, [h.id]);
comprobar('quitar el me gusta de la historia', l.me_gusta === false);
await como('ana');
comprobar('el total baja', (await uno(`select likes_historia($1)`, [h.id])).total === 1);
comprobar('historia inexistente: null', (await uno(`select likes_historia(999999)`)) === null);

// ---------------------------------------------------------------- bloqueos
console.log('Bloqueos');
await como('malo');
await q(`select me_gusta_historia($1, true)`, [h.id]);
await como('ana');
comprobar('antes del bloqueo cuenta', (await uno(`select likes_historia($1)`, [h.id])).total === 2);
await como('malo');
await q(`select bloquear($1::uuid)`, [personas.ana]).catch(async () => {
  await admin(); await q(`insert into bloqueos (quien, a) values ($1, $2)`, [personas.malo, personas.ana]); await como('malo');
});
await como('ana');
l = await uno(`select likes_historia($1)`, [h.id]);
comprobar('con bloqueo no cuenta ni sale con nombre', l.total === 1 && !l.personas.some((p) => p.usuario === 'malo'), JSON.stringify(l));
await como('malo');
comprobar('con bloqueo la historia no se ve', (await uno(`select likes_historia($1)`, [h.id])) === null);
await falla('ni se le da me gusta', () => q(`select me_gusta_historia($1, true)`, [h.id]), /ya no está/);
await falla('ni a la nota', () => q(`select me_gusta_nota($1, true)`, [nota.id]), /ya no está/);
await falla('ni se responde', () => q(`select responder_nota($1, 'hola')`, [nota.id]), /amigos/);

// ================================================================ novedades v3
console.log('Novedades v3');
async function v3(desde = {}) {
  await anonimo();
  const x = await uno(`select novedades_dispositivo_v3($1::uuid, $2::jsonb)`, [tokenAna, JSON.stringify(desde)]);
  await admin();
  return x;
}
let v = await v3();
comprobar('primera vez: sin likes viejos y con cursor', Array.isArray(v.likes_historias) && v.likes_historias.length === 0
  && v.cursores.likes_historias && v.cursores.likes, JSON.stringify(v.cursores));
comprobar('trae todo lo de la v2', 'mensajes' in v && 'reacciones' in v && 'grupos' in v && v.usuario === 'ana');
let cur = v.cursores;
await new Promise((res) => setTimeout(res, 20));
await como('fan');
await q(`select me_gusta_historia($1, true)`, [h.id]);
v = await v3(cur);
comprobar('sale el me gusta nuevo a mi historia', v.likes_historias.length === 1 && v.likes_historias[0].usuario === 'fan'
  && v.likes_historias[0].nombre === 'Fan' && v.likes_historias[0].historia === Number(h.id), JSON.stringify(v.likes_historias));
v = await v3(v.cursores);
comprobar('con el cursor nuevo no se repite', v.likes_historias.length === 0);
comprobar('token desconocido: null', (await (async () => {
  await anonimo(); const x = await uno(`select novedades_dispositivo_v3($1::uuid)`, [randomUUID()]); await admin(); return x;
})()) === null);

console.log(`likes_respuestas: ${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
