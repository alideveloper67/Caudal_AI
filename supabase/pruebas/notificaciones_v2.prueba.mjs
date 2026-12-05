// Pruebas de supabase/notificaciones_v2.sql (novedades_dispositivo_v2 y los pings «al instante») sobre PGlite.
//
//   node supabase/pruebas/notificaciones_v2.prueba.mjs
//
// realtime.send se simula con una función falsa que anota cada envío en realtime.enviados.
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
  'notificaciones_dispositivo.sql', 'notificaciones_v2.sql', 'notificaciones_v2.sql']) {
  await db.exec(sql(f));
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
async function como(u) {
  await db.exec('reset role');
  await db.query(`select set_config('request.jwt.claim.sub', $1, false)`, [personas[u]]);
  await db.exec('set role authenticated');
}
async function anonimo() {
  await db.exec('reset role');
  await db.query(`select set_config('request.jwt.claim.sub', '', false)`);
  await db.exec('set role anon');
}
async function admin() { await db.exec('reset role'); }
async function q(t, p = []) { return (await db.query(t, p)).rows; }
async function uno(t, p = []) { const r = await q(t, p); return Object.values(r[0])[0]; }
const temaDe = (token) => 'av-' + createHash('sha256').update('caudal-aviso:' + token.toLowerCase()).digest('hex');
async function pings(token) {
  await admin();
  return Number(await uno(`select count(*) from realtime.enviados where tema = $1`, [temaDe(token)]));
}
async function v2(token, desde = {}) {
  await anonimo();
  const r = await uno(`select novedades_dispositivo_v2($1::uuid, $2::jsonb)`, [token, JSON.stringify(desde)]);
  await admin();
  return r;
}

for (const u of ['ana', 'beto', 'caro', 'dani', 'fan']) await nuevaPersona(u);
await admin();
for (const u of ['beto', 'dani']) {
  await q(`insert into amistades (de, para, estado, respondido) values ($1, $2, 'aceptada', now())`, [personas.ana, personas[u]]);
}
const tokenAna = randomUUID();
await como('ana');
await q(`select registrar_dispositivo_aviso($1::uuid)`, [tokenAna]);
await admin();

// ---------------------------------------------------------------- tema y token
comprobar('el tema es el mismo que calcula el teléfono', await uno(`select aviso_tema($1::uuid)`, [tokenAna]) === temaDe(tokenAna));
comprobar('token desconocido: null', (await v2(randomUUID())) === null);
await anonimo();
let negado = false;
try { await q(`select aviso_al_instante($1::uuid)`, [personas.ana]); } catch { negado = true; }
comprobar('anon no puede mandar pings', negado);
await admin();

// ---------------------------------------------------------------- primera vez: solo cursores
let r = await v2(tokenAna);
comprobar('primera vez: sin likes viejos', Array.isArray(r.likes) && r.likes.length === 0);
comprobar('primera vez: cursores', r.cursores && r.cursores.likes && r.cursores.mural === 0, JSON.stringify(r.cursores));
comprobar('trae mi usuario', r.usuario === 'ana');
let cur = r.cursores;

// ---------------------------------------------------------------- me gusta
let antes = await pings(tokenAna);
await como('beto'); await q(`select dar_like($1::uuid)`, [personas.ana]);
await como('fan'); await q(`select dar_like($1::uuid)`, [personas.ana]);
comprobar('cada me gusta manda un ping', (await pings(tokenAna)) === antes + 2);
const enviado = (await q(`select payload, evento, privado from realtime.enviados order by n desc limit 1`))[0];
comprobar('el ping va vacío y público', JSON.stringify(enviado.payload) === '{}' && enviado.evento === 'novedad' && enviado.privado === false);
r = await v2(tokenAna, cur);
comprobar('salen los dos me gusta', r.likes.length === 2 && r.likes_total === 2, JSON.stringify(r.likes));
comprobar('con nombre y usuario', r.likes.some((l) => l.usuario === 'beto' && l.nombre === 'Beto'));
cur = r.cursores;
r = await v2(tokenAna, cur);
comprobar('con el cursor nuevo no se repiten', r.likes.length === 0);

// bloqueo: caro da me gusta y ana la bloquea
await como('caro'); await q(`select dar_like($1::uuid)`, [personas.ana]);
await admin(); await q(`insert into bloqueos (quien, a) values ($1, $2)`, [personas.ana, personas.caro]);
await admin();
r = await v2(tokenAna, cur);
comprobar('con bloqueo no sale', r.likes.length === 0, JSON.stringify(r.likes));
antes = await pings(tokenAna);
await q(`delete from likes_perfil where quien = $1`, [personas.caro]);
await q(`insert into likes_perfil (quien, a) values ($1, $2)`, [personas.caro, personas.ana]);
comprobar('con bloqueo no hay ping', (await pings(tokenAna)) === antes);
cur = r.cursores;

// ---------------------------------------------------------------- nota y reacciones
await como('ana');
const nota = await uno(`select publicar_nota($1::jsonb, 'hola')`, [JSON.stringify({ video_id: 'abc123', titulo: 'Tema' })]);
antes = await pings(tokenAna);
await como('beto'); await q(`select reaccionar_nota($1, '🔥')`, [nota.id]);
await como('dani'); await q(`select reaccionar_nota($1, '💖')`, [nota.id]);
comprobar('reacciones mandan ping', (await pings(tokenAna)) === antes + 2);
r = await v2(tokenAna, cur);
comprobar('salen las reacciones', r.reacciones.length === 2 && r.reacciones.some((x) => x.emoji === '🔥' && x.usuario === 'beto'),
  JSON.stringify(r.reacciones));
cur = r.cursores;

// ---------------------------------------------------------------- mural
antes = await pings(tokenAna);
await como('beto');
await q(`select dejar_en_mural('ana', $1::jsonb, 'para ti')`, [JSON.stringify({ video_id: 'xyz789', titulo: 'Canción linda' })]);
comprobar('el mural manda ping', (await pings(tokenAna)) === antes + 1);
r = await v2(tokenAna, cur);
comprobar('sale la canción del mural', r.mural.length === 1 && r.mural[0].titulo === 'Canción linda' && r.mural[0].mensaje === 'para ti',
  JSON.stringify(r.mural));
comprobar('cursor del mural avanza', r.cursores.mural === r.mural[0].id);
cur = r.cursores;
r = await v2(tokenAna, cur);
comprobar('el mural no se repite', r.mural.length === 0);

// ---------------------------------------------------------------- chat
await admin();
const [x, y] = [personas.ana, personas.beto].sort();
const chat = await uno(`insert into chats (a, b) values ($1, $2) returning id`, [x, y]);
antes = await pings(tokenAna);
await q(`insert into mensajes (chat, autor, texto) values ($1, $2, 'yo mismo')`, [chat, personas.ana]);
comprobar('mi propio mensaje no me avisa', (await pings(tokenAna)) === antes);
await q(`insert into mensajes (chat, autor, texto) values ($1, $2, 'hola ana')`, [chat, personas.beto]);
comprobar('un mensaje manda ping', (await pings(tokenAna)) === antes + 1);
r = await v2(tokenAna, cur);
comprobar('sale el chat con usuario', r.mensajes.length === 1 && r.mensajes[0].usuario === 'beto' && r.mensajes[0].texto === 'hola ana',
  JSON.stringify(r.mensajes));

// ---------------------------------------------------------------- solicitud
antes = await pings(tokenAna);
await q(`insert into amistades (de, para) values ($1, $2)`, [personas.fan, personas.ana]);
comprobar('una solicitud manda ping', (await pings(tokenAna)) === antes + 1);
r = await v2(tokenAna, cur);
comprobar('sale la solicitud', r.solicitudes.length === 1 && r.solicitudes[0].usuario === 'fan');

// ---------------------------------------------------------------- grupos y menciones
comprobar('@ana menciona', await uno(`select texto_menciona('hola @ana!', 'ana')`) === true);
comprobar('@anaclara no menciona a ana', await uno(`select texto_menciona('hola @anaclara', 'ana')`) === false);
comprobar('punto final sí', await uno(`select texto_menciona('gracias @ana.', 'ana')`) === true);
comprobar('correo no', await uno(`select texto_menciona('x@ana', 'ana')`) === false);
comprobar('usuario con punto', await uno(`select texto_menciona('ey @ana.b', 'ana.b')`) === true
  && await uno(`select texto_menciona('ey @anaxb', 'ana.b')`) === false);
const grupo = await uno(`insert into grupos (nombre) values ('Rockeros') returning id`);
for (const u of ['ana', 'beto', 'dani']) {
  await q(`insert into grupo_miembros (grupo, user_id, leido) values ($1, $2, now() - interval '1 minute')`, [grupo, personas[u]]);
}
antes = await pings(tokenAna);
await q(`insert into grupo_mensajes (grupo, autor, texto) values ($1, $2, 'uno')`, [grupo, personas.beto]);
await q(`insert into grupo_mensajes (grupo, autor, texto) values ($1, $2, 'dos')`, [grupo, personas.beto]);
comprobar('grupo: solo el primero sin leer avisa', (await pings(tokenAna)) === antes + 1, String((await pings(tokenAna)) - antes));
await q(`insert into grupo_mensajes (grupo, autor, texto) values ($1, $2, 'mira @ana')`, [grupo, personas.dani]);
comprobar('grupo: la mención avisa', (await pings(tokenAna)) === antes + 2);
r = await v2(tokenAna, cur);
const g = r.grupos[0];
comprobar('grupo con cuántos y menciones', r.grupos.length === 1 && g.cuantos === 3 && g.menciones === 1 && g.nombre === 'Rockeros'
  && g.autor === 'Dani' && g.texto === 'mira @ana', JSON.stringify(r.grupos));
await q(`update grupo_miembros set leido = now() where grupo = $1 and user_id = $2`, [grupo, personas.ana]);
r = await v2(tokenAna, cur);
comprobar('grupo leído: ya no sale', r.grupos.length === 0);

// ---------------------------------------------------------------- resumen semanal
r = await v2(tokenAna, cur);
comprobar('resumen: nulo o con clave y números', r.resumen === null
  || (typeof r.resumen.clave === 'string' && Number.isInteger(r.resumen.visitas)), JSON.stringify(r.resumen));
if (r.resumen) {
  const r2 = await v2(tokenAna, { ...cur, resumen: r.resumen.clave });
  comprobar('resumen: una vez por semana', r2.resumen === null);
}

// ---------------------------------------------------------------- sin Realtime todo sigue
await admin();
await db.exec('drop function realtime.send(jsonb, text, text, boolean)');
await como('dani');
let funciono = true;
try { await q(`select quitar_like($1::uuid)`, [personas.ana]); await q(`select dar_like($1::uuid)`, [personas.ana]); }
catch (e) { funciono = false; console.log(e.message); }
comprobar('sin realtime.send el me gusta funciona', funciono);
r = await v2(tokenAna, cur);
comprobar('y se ve en las novedades', r.likes.some((l) => l.usuario === 'dani'));

// ---------------------------------------------------------------- la v1 no cambió
await anonimo();
const v1 = await uno(`select novedades_dispositivo($1::uuid)`, [tokenAna]);
comprobar('novedades_dispositivo sigue igual', v1 && Object.keys(v1).sort().join(',') === 'mensajes,solicitudes', JSON.stringify(v1));

console.log(`notificaciones_v2: ${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
