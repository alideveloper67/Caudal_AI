// Pruebas de supabase/resumen_comunidad.sql («El año de Caudal») sobre PGlite.
//
//   node supabase/pruebas/resumen_comunidad.prueba.mjs
//
// Solo necesita auth.users (el arnés). Ejecuta el archivo DOS veces (tiene que poder repetirse).
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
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
for (const f of ['resumen_comunidad.sql', 'resumen_comunidad.sql']) await db.exec(sql(f));

let ok = 0, mal = 0;
function comprobar(nombre, cond, detalle = '') {
  if (cond) ok++; else { mal++; console.log('  FALLA: ' + nombre + (detalle ? '  -> ' + detalle : '')); }
}
const personas = {};
async function nuevaPersona(usuario) {
  const r = await db.query(
    `insert into auth.users (id, email, raw_user_meta_data)
     values (gen_random_uuid(), $1, jsonb_build_object('usuario', $2::text)) returning id`,
    [usuario + '@prueba.test', usuario]);
  personas[usuario] = r.rows[0].id;
}
let quienSoy = null;
async function como(u) {
  quienSoy = u;
  await db.exec('reset role');
  await db.query(`select set_config('request.jwt.claim.sub', $1, false)`, [personas[u]]);
  await db.exec('set role authenticated');
}
async function sinSesion() {
  quienSoy = '__nadie';
  await db.exec('reset role');
  await db.query(`select set_config('request.jwt.claim.sub', '', false)`);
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
async function volver() {
  if (quienSoy === '__admin') await admin();
  else if (quienSoy === '__anon') await anonimo();
  else if (quienSoy === '__nadie') await sinSesion();
  else await como(quienSoy);
}
async function falla(nombre, fn, patron) {
  try { await fn(); comprobar(nombre, false, 'no falló'); }
  catch (e) { comprobar(nombre, patron ? patron.test(String(e.message)) : true, String(e.message)); }
  await volver();
}
const aportar = (anio, minutos, artistas, canciones) => uno(
  `select resumen_comunidad_aportar($1::int, $2::int, $3::jsonb, $4::jsonb)`,
  [anio, minutos, JSON.stringify(artistas), JSON.stringify(canciones)]);
const top = (anio) => uno(`select resumen_comunidad_top($1::int)`, [anio]);
const puestos = (anio) => uno(`select resumen_comunidad_mis_puestos($1::int)`, [anio]);
const percentil = (anio, a) => uno(`select resumen_comunidad_percentil($1::int, $2::text)`, [anio, a]);
const fila = async (u, anio) => {
  const antes = quienSoy;
  await admin();
  const r = await q(`select * from resumen_comunidad where user_id = $1 and anio = $2`, [personas[u], anio]);
  quienSoy = antes; await volver();
  return r[0];
};
async function atrasar(u) {
  const antes = quienSoy;
  await admin();
  await q(`update resumen_comunidad set actualizado = now() - interval '11 minutes' where user_id = $1`, [personas[u]]);
  quienSoy = antes; await volver();
}

await admin();
const Y = await uno(`select extract(year from now())::int`);
for (const u of ['ana', 'beto']) await nuevaPersona(u);
const N = 120;
for (let i = 0; i < N; i++) await nuevaPersona('u' + i);

console.log('Mínimo');
await como('ana');
comprobar('el mínimo es 20', (await uno(`select resumen_comunidad_minimo()`)) === 20);

console.log('Validar lo que se manda');
await falla('un año futuro no vale', () => aportar(Y + 1, 10, [], []), /Año no válido/);
await falla('un año viejo no vale', () => aportar(Y - 2, 10, [], []), /Año no válido/);
await falla('artistas que no son lista no valen', () => aportar(Y, 10, { a: 1 }, []), /no válidos/);
await falla('canciones que no son lista no valen', () => aportar(Y, 10, [], 'x'), /no válidos/);
await falla('más de 50 artistas no entran',
  () => aportar(Y, 10, Array.from({ length: 51 }, (_, i) => ({ nombre: 'A' + i, minutos: 1 })), []), /demasiado grandes/);
await falla('más de 25 canciones no entran',
  () => aportar(Y, 10, [], Array.from({ length: 26 }, (_, i) => ({ clave: 'yt:c' + i, titulo: 't', escuchas: 1 }))), /demasiado grandes/);
await falla('textos enormes no entran',
  () => aportar(Y, 10, Array.from({ length: 40 }, (_, i) => ({ nombre: 'x'.repeat(400) + i, minutos: 1 })), []), /demasiado grandes/);
let r = await aportar(Y, 1000, [
  { nombre: '  Bad   Bunny ', minutos: 50.7 },
  { nombre: 'bad bunny', minutos: 80 },
  { nombre: '   ', minutos: 5 },
  { nombre: 'X'.repeat(121), minutos: 5 },
  { nombre: 'Sin minutos' },
  { nombre: 'Cero', minutos: 0 },
  { nombre: 5, minutos: 5 },
  'texto suelto',
  { nombre: 'Gigante', minutos: 999999999 },
], [
  { clave: 'yt:abc123', titulo: 'Uno', artista: 'A', escuchas: 3 },
  { clave: 'yt:abc123', titulo: 'Uno', artista: 'A', escuchas: 7 },
  { clave: 'local:C:\\Users\\ana\\musica\\x.mp3', titulo: 'Mía', artista: '', escuchas: 9 },
  { clave: 'local:abcdef', titulo: 'Mía', artista: '', escuchas: 9 },
  { clave: 'yt:a', titulo: 'Id corto', escuchas: 2 },
  { clave: 'yt:ok_1', titulo: '   ', escuchas: 2 },
  { clave: 'sc:tema-2', titulo: 'Dos', escuchas: 0 },
  { clave: 'yt:abc/../x', titulo: 'Raro', escuchas: 2 },
  { clave: 'sc:tema-3', titulo: 'Tres', escuchas: 5.9 },
  { clave: 'sp:mucho', titulo: 'Muchas', escuchas: 9999999 },
]);
comprobar('cuenta lo que se guardó', r.ok === true && r.limitado === false && r.artistas === 2 && r.canciones === 3, JSON.stringify(r));
let f = await fila('ana', Y);
const bb = f.artistas.find((a) => a.k === 'bad bunny');
comprobar('«  Bad   Bunny » y «bad bunny» son el mismo artista (se queda el mayor)', bb && bb.minutos === 80
  && f.artistas.filter((a) => a.k === 'bad bunny').length === 1, JSON.stringify(f.artistas));
comprobar('los minutos de un artista no pasan los del año', f.artistas.find((a) => a.k === 'gigante').minutos === 1000);
comprobar('artistas vacíos, largos, sin minutos o en cero se saltan', f.artistas.length === 2);
comprobar('las canciones repetidas se juntan con el mayor', f.canciones.find((c) => c.k === 'yt:abc123').escuchas === 7);
comprobar('nunca se guardan archivos propios (local:)', !JSON.stringify(f.canciones).includes('local'));
comprobar('claves raras, títulos vacíos y escuchas en cero se saltan',
  f.canciones.map((c) => c.k).sort().join(',') === 'sc:tema-3,sp:mucho,yt:abc123', JSON.stringify(f.canciones));
comprobar('las escuchas se redondean y se recortan', f.canciones.find((c) => c.k === 'sc:tema-3').escuchas === 5
  && f.canciones.find((c) => c.k === 'sp:mucho').escuchas === 100000);

console.log('Una vez cada 10 minutos');
r = await aportar(Y, 5, [{ nombre: 'Otro', minutos: 5 }], []);
comprobar('enseguida otra vez: limitado y sin cambios', r.limitado === true && (await fila('ana', Y)).minutos === 1000, JSON.stringify(r));
await atrasar('ana');
r = await aportar(Y, 99999999, [{ nombre: 'Otro', minutos: 5 }], []);
f = await fila('ana', Y);
comprobar('pasados 10 minutos se reemplaza', r.limitado === false && f.artistas.length === 1 && f.artistas[0].k === 'otro', JSON.stringify(f));
comprobar('los minutos del año tienen tope', f.minutos === 527040, String(f.minutos));
await atrasar('ana');
await aportar(Y, -50, [], []);
comprobar('minutos negativos quedan en 0', (await fila('ana', Y)).minutos === 0);
r = await aportar(Y - 1, 10, [], []);
comprobar('el año pasado también vale', r.ok === true && (await fila('ana', Y - 1)) !== undefined);

console.log('Permisos');
await falla('nadie lee la tabla directamente', () => q(`select * from resumen_comunidad`), /permission|denied/);
await falla('nadie escribe la tabla directamente',
  () => q(`insert into resumen_comunidad (user_id, anio) values ($1, $2)`, [personas.ana, Y]), /permission|denied/);
await sinSesion();
await falla('sin sesión no se aporta', () => aportar(Y, 1, [], []), /Inicia sesión/);
await falla('sin sesión no se ve el top', () => top(Y), /Inicia sesión/);
await anonimo();
await falla('anon no lee la tabla', () => q(`select * from resumen_comunidad`), /permission|denied/);
for (const [n, fn] of [
  ['aportar', () => aportar(Y, 1, [], [])], ['top', () => top(Y)], ['mis_puestos', () => puestos(Y)],
  ['percentil', () => percentil(Y, 'x')], ['borrar', () => uno(`select resumen_comunidad_borrar(null)`)],
  ['minimo', () => uno(`select resumen_comunidad_minimo()`)],
]) await falla(`anon no llama a ${n}`, fn, /permission|denied/);

console.log('Borrar');
await como('ana');
comprobar('borrar un año', (await uno(`select resumen_comunidad_borrar($1::int)`, [Y - 1])) === true
  && (await fila('ana', Y - 1)) === undefined && (await fila('ana', Y)) !== undefined);
await uno(`select resumen_comunidad_borrar()`);
comprobar('borrar todo lo mío', (await fila('ana', Y)) === undefined);

console.log('Mínimo de 20 personas');
// u0..u18 (19): Estrella (minutos 1000-i), Diecinueve (19 en total), Grupo1-4 (u0..u19), Mitad (u0..u39)
async function aporteDe(i) {
  await como('u' + i);
  const arts = [{ nombre: i % 12 === 0 ? 'ESTRELLA ' : 'Estrella', minutos: 1000 - i }];
  if (i < 19) arts.push({ nombre: 'Diecinueve', minutos: 50 + i });
  if (i < 20) for (let g = 1; g <= 4; g++) arts.push({ nombre: 'Grupo' + g, minutos: 500 - i });
  if (i < 40) arts.push({ nombre: 'Mitad', minutos: 100 + i });
  const cans = [{ clave: 'yt:estrella01', titulo: 'Brilla', artista: 'Estrella', escuchas: 2 }];
  if (i < 19) cans.push({ clave: 'yt:rara0001', titulo: 'Rara', artista: 'Diecinueve', escuchas: 50 });
  return aportar(Y, 2000, arts, cans);
}
for (let i = 0; i < 19; i++) await aporteDe(i);
await como('ana');
let t = await top(Y);
comprobar('con 19 personas no se muestra nada', t.suficiente === false && t.oyentes === null
  && t.artistas.length === 0 && t.canciones.length === 0, JSON.stringify(t));
await como('u0');
comprobar('con 19 oyentes no hay percentil', (await percentil(Y, 'Estrella')) === null);
comprobar('con 19 oyentes no hay puestos', JSON.stringify(await puestos(Y)) === '[]');
await aporteDe(19);
await como('ana');
t = await top(Y);
const nombres = (lista) => lista.map((a) => a.nombre);
comprobar('con 20 ya se muestra', t.suficiente === true && t.oyentes === 20, JSON.stringify(t));
comprobar('un artista de 19 oyentes nunca aparece', !nombres(t.artistas).includes('Diecinueve')
  && nombres(t.artistas).includes('Grupo1') && nombres(t.artistas).includes('Estrella'), JSON.stringify(nombres(t.artistas)));
comprobar('una canción de 19 oyentes nunca aparece', t.canciones.length === 1 && t.canciones[0].titulo === 'Brilla');
for (let i = 20; i < N; i++) await aporteDe(i);

console.log('Lo más escuchado');
await como('beto');
t = await top(Y);
comprobar('cuenta a todos', t.oyentes === N && t.anio === Y);
comprobar('Estrella primero, con su nombre más usado', t.artistas[0].nombre === 'Estrella' && t.artistas[0].oyentes === N,
  JSON.stringify(t.artistas[0]));
const sumaEstrella = Array.from({ length: N }, (_, i) => 1000 - i).reduce((a, b) => a + b, 0);
comprobar('suma los minutos de todos', t.artistas[0].minutos === sumaEstrella, String(t.artistas[0].minutos));
comprobar('solo artistas con 20+ oyentes', JSON.stringify(nombres(t.artistas).sort())
  === JSON.stringify(['Estrella', 'Grupo1', 'Grupo2', 'Grupo3', 'Grupo4', 'Mitad']), JSON.stringify(nombres(t.artistas)));
comprobar('la canción de todos suma escuchas', t.canciones[0].escuchas === 2 * N && t.canciones[0].oyentes === N);
comprobar('quien no aportó no tiene puestos', JSON.stringify(await puestos(Y)) === '[]');
comprobar('ni percentil', (await percentil(Y, 'Estrella')) === null);

console.log('Mis puestos');
await como('u0');
let p = await puestos(Y);
comprobar('el que más escucha es top 1 %', p[0].artista === 'Estrella' && p[0].top === 1 && p[0].oyentes === N, JSON.stringify(p));
comprobar('como mucho 3 puestos', p.length === 3 && p.slice(1).every((x) => x.top === 5 && x.oyentes === 20), JSON.stringify(p));
comprobar('el último de Mitad (100 %) no se dice', !p.some((x) => x.artista === 'Mitad'));
await como('u1');
comprobar('segundo de 120 → top 2 %', (await percentil(Y, 'estrella')).top === 2);
await como('u5');
comprobar('sexto de 120 → top 5 %', (await percentil(Y, 'Estrella')).top === 5);
await como('u39');
p = await puestos(Y);
comprobar('ordenados de mejor a peor (Mitad 1/40 → 5 %, Estrella 40/120 → 50 %)',
  JSON.stringify(p.map((x) => [x.artista, x.top])) === '[["Mitad",5],["Estrella",50]]', JSON.stringify(p));
await como('u100');
comprobar('pasado el 50 % no se dice nada', JSON.stringify(await puestos(Y)) === '[]');
comprobar('percentil por encima del 50 %: null', (await percentil(Y, 'Estrella')) === null);
comprobar('percentil de un artista que no escucho: null', (await percentil(Y, 'Mitad')) === null);
await como('u0');
const pc = await percentil(Y, '  ESTRELLA  ');
comprobar('el nombre se normaliza para el percentil', pc && pc.top === 1 && pc.artista === 'Estrella', JSON.stringify(pc));
comprobar('artista con 19 oyentes: sin percentil aunque lo escuche', (await percentil(Y, 'Diecinueve')) === null);

console.log('Privacidad');
const salidas = [];
await como('beto'); salidas.push(JSON.stringify(await top(Y)));
for (const u of ['u0', 'u1', 'u39', 'u119']) {
  await como(u);
  salidas.push(JSON.stringify(await puestos(Y)), JSON.stringify(await percentil(Y, 'Estrella')));
}
const ids = Object.values(personas);
comprobar('ninguna respuesta lleva ids de personas', salidas.every((s) => !ids.some((id) => s.includes(id))));
comprobar('ni campos por persona', salidas.every((s) => !/user_id|usuario|email/.test(s)));
await como('u3');
await falla('ni siquiera lo mío se lee de la tabla', () => q(`select artistas from resumen_comunidad`), /permission|denied/);

console.log('Borrar y cascada');
await como('u0');
await uno(`select resumen_comunidad_borrar($1::int)`, [Y]);
await como('beto');
comprobar('al borrar deja de contar', (await top(Y)).oyentes === N - 1);
await admin();
await q(`delete from auth.users where id = $1`, [personas.u2]);
comprobar('al borrar la cuenta se borra su aporte', (await uno(
  `select count(*)::int from resumen_comunidad where user_id = $1`, [personas.u2])) === 0);
comprobar('quedan los demás', (await uno(`select count(*)::int from resumen_comunidad where anio = $1`, [Y])) === N - 2);

console.log(`\n${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
