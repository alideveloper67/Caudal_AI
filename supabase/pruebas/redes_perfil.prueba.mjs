// Pruebas de supabase/redes_perfil.sql (redes sociales en el perfil) sobre PGlite.
//
//   node supabase/pruebas/redes_perfil.prueba.mjs
//
// Carga lo que va antes y ejecuta redes_perfil.sql DOS veces (se puede repetir sin romper).
// Los casos de normalización son los mismos que usa la app (redes_perfil_casos.json).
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
const { casos } = JSON.parse(readFileSync(path.join(aqui, 'redes_perfil_casos.json'), 'utf8'));

process.on('unhandledRejection', (e) => { console.log('ERROR: ' + (e && e.message || e)); process.exit(2); });
const db = new PGlite();
await db.exec(SUPABASE_FALSO);
for (const f of ['esquema.sql', 'social.sql', 'listas.sql', 'listas_perfil.sql', 'premium.sql', 'perfil_portada.sql',
  'logros.sql', 'cumpleanos.sql', 'perfil_publico_defecto.sql', 'perfil_social.sql',
  'redes_perfil.sql', 'redes_perfil.sql']) {
  await db.exec(sql(f));
}

let ok = 0, mal = 0;
function comprobar(nombre, cond, detalle = '') {
  if (cond) ok++; else { mal++; console.log('  FALLA: ' + nombre + (detalle ? '  -> ' + detalle : '')); }
}
const personas = {};
async function nuevaPersona(usuario, nacimiento) {
  const r = await db.query(
    `insert into auth.users (id, email, raw_user_meta_data)
     values (gen_random_uuid(), $1, jsonb_build_object('usuario', $2::text, 'nombre', $2::text)) returning id`,
    [usuario + '@prueba.test', usuario]);
  personas[usuario] = r.rows[0].id;
  if (nacimiento) await db.query(`update public.perfiles set fecha_nacimiento = ${nacimiento} where id = $1`, [r.rows[0].id]);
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
const redes = (u) => uno(`select redes_perfil($1)`, [u]);
const guardar = (o) => uno(`select guardar_redes_perfil($1::jsonb)`, [JSON.stringify(o)]);

// ================================================================ 1. normalización (casos compartidos con la app)
console.log('Normalización');
await admin();
for (const [red, entrada, esperado] of casos) {
  let r, error = null;
  try { r = await uno(`select red_normalizar($1, $2)`, [red, entrada]); } catch (e) { error = String(e.message); }
  if (esperado === 'ERROR') {
    comprobar(`${red} rechaza «${entrada}»`, error !== null, 'dio ' + r);
    if (error) comprobar(`${red}: el mensaje es para personas («${entrada}»)`, /[a-záéíóúñ]/i.test(error) && !/syntax|function|null value/i.test(error), error);
  } else {
    comprobar(`${red} «${entrada}» → ${esperado}`, error === null && r === esperado, error ?? r);
    // lo normalizado se vuelve a normalizar igual (el disparador lo repasa en cada guardado)
    if (esperado) {
      let r2 = null;
      try { r2 = await uno(`select red_normalizar($1, $2)`, [red, esperado]); } catch (e) { r2 = 'ERROR ' + e.message; }
      comprobar(`${red}: normalizar dos veces da lo mismo (${esperado})`, r2 === esperado, r2);
    }
  }
}
await falla('una red que no existe', () => q(`select red_normalizar('myspace', 'dj')`), /no está en la lista/);
await falla('el mensaje dice de qué red es el enlace ajeno',
  () => q(`select red_normalizar('instagram', 'https://www.tiktok.com/@dj')`), /no es de Instagram/);
await falla('YouTube: un video no es un canal', () => q(`select red_normalizar('youtube', 'https://youtu.be/dQw4w9WgXcQ')`), /canal/);
await falla('web con javascript:', () => q(`select red_normalizar('web', 'javascript:alert(1)')`), /https:\/\//);

// ================================================================ 2. guardar las mías
console.log('Guardar');
const adulto = `'1990-05-05'::date`;
for (const [u, n] of [['ana', adulto], ['beto', adulto], ['caro', adulto], ['dani', adulto],
  ['menor', `((now() at time zone 'America/Lima')::date - interval '15 years')::date`]]) await nuevaPersona(u, n);
await admin();
await amistad('ana', 'beto');
await amistad('menor', 'beto');
await como('caro');
await q(`update perfiles set perfil_publico = false where id = auth.uid()`);
await admin();
comprobar('ana es pública (perfil por defecto)', (await uno(`select perfil_publico from perfiles where usuario = 'ana'`)) === true);
comprobar('la columna empieza vacía', JSON.stringify(await uno(`select redes from perfiles where usuario = 'ana'`)) === '[]');

await como('ana');
let r = await guardar({
  web: 'tumusica.com', instagram: '@DJ.Ana', tiktok: 'https://www.tiktok.com/@djana?_t=1', x: 'https://twitter.com/djana',
  facebook: '', youtube: null, spotify: 'https://open.spotify.com/intl-es/artist/4Z8W4fKeB5YxbusRsdQVPb?si=1',
  soundcloud: 'dj-ana',
});
comprobar('guarda solo enlaces normalizados, en el orden de la lista y sin las vacías',
  JSON.stringify(r) === JSON.stringify([
    { red: 'instagram', url: 'https://www.instagram.com/dj.ana' },
    { red: 'tiktok', url: 'https://www.tiktok.com/@djana' },
    { red: 'x', url: 'https://x.com/djana' },
    { red: 'spotify', url: 'https://open.spotify.com/artist/4Z8W4fKeB5YxbusRsdQVPb' },
    { red: 'soundcloud', url: 'https://soundcloud.com/dj-ana' },
    { red: 'web', url: 'https://tumusica.com' },
  ]), JSON.stringify(r));
comprobar('redes_perfil del mío devuelve lo mismo', JSON.stringify(await redes('@ana')) === JSON.stringify(r));

await falla('un enlace de otra red no se guarda (y nada cambia)',
  () => guardar({ instagram: 'https://www.tiktok.com/@djana', web: 'otra.com' }), /no es de Instagram/);
await como('ana');
comprobar('tras el rechazo siguen las redes de antes', (await redes('ana')).length === 6);
await falla('una red desconocida', () => guardar({ myspace: 'djana' }), /no está en la lista/);
await falla('un valor que no es texto', () => guardar({ instagram: 12 }), /Datos no válidos/);
await falla('algo que no es un objeto', () => q(`select guardar_redes_perfil('[1,2]'::jsonb)`), /Datos no válidos/);
await falla('datos enormes', () => guardar({ web: 'https://tumusica.com/' + 'a'.repeat(5000) }), /Datos no válidos/);
await falla('web con javascript:', () => guardar({ web: 'javascript:alert(document.cookie)' }), /https:\/\//);

r = await guardar({
  instagram: 'djana', tiktok: 'djana', x: 'djana', facebook: 'dj.ana.oficial', youtube: '@djana',
  spotify: '4Z8W4fKeB5YxbusRsdQVPb', soundcloud: 'djana', web: 'https://tumusica.com',
});
comprobar('caben las 8 redes', r.length === 8, JSON.stringify(r));
r = await guardar({ instagram: 'djana' });
comprobar('guardar reemplaza todo: lo que no llega se borra', r.length === 1 && r[0].red === 'instagram');
r = await guardar({});
comprobar('guardar vacío las borra todas', JSON.stringify(r) === '[]');
await guardar({ instagram: 'djana', web: 'tumusica.com' });
await falla('sin sesión no se guarda', async () => { await anonimo(); await guardar({ instagram: 'x' }); }, /permission denied/i);

// ================================================================ 3. el disparador limpia lo que se escriba a mano
console.log('Disparador');
await como('dani');
await q(`update perfiles set redes = $1::jsonb where id = auth.uid()`, [JSON.stringify([
  { red: 'web', url: 'javascript:alert(1)' },
  { red: 'instagram', url: 'https://evil.com/robar' },
  { red: 'x', url: 'https://twitter.com/DaniDJ' },
  { red: 'x', url: 'https://x.com/otro' },
  { red: 'myspace', url: 'https://myspace.com/dani' },
  { red: 'youtube', url: 'https://www.youtube.com/@dani?si=1' },
  'basura', { red: 'tiktok' },
])]);
let guardado = await uno(`select redes from perfiles where id = auth.uid()`);
comprobar('a mano: se descarta lo que no vale y se normaliza lo que sí',
  JSON.stringify(guardado) === JSON.stringify([
    { red: 'x', url: 'https://x.com/danidj' },
    { red: 'youtube', url: 'https://www.youtube.com/@dani' },
  ]), JSON.stringify(guardado));
await q(`update perfiles set redes = '"hola"'::jsonb where id = auth.uid()`);
comprobar('a mano: algo que no es una lista queda vacío', JSON.stringify(await uno(`select redes from perfiles where id = auth.uid()`)) === '[]');
await q(`update perfiles set redes = null where id = auth.uid()`);
comprobar('a mano: null queda como lista vacía', JSON.stringify(await uno(`select redes from perfiles where id = auth.uid()`)) === '[]');
const porBio = await q(`update perfiles set bio = 'sigue igual' where id = auth.uid() returning bio`);
comprobar('una app vieja sigue guardando su perfil', porBio[0]?.bio === 'sigue igual');

// ================================================================ 4. quién las ve
console.log('Privacidad');
await como('menor');
await guardar({ instagram: 'menor.dj' });
await como('caro');
await guardar({ tiktok: 'caro' });

await como('beto'); // amigo de ana y del menor
comprobar('un amigo ve las redes de ana', (await redes('ana'))?.length === 2);
comprobar('un amigo ve las del menor', (await redes('menor'))?.[0]?.url === 'https://www.instagram.com/menor.dj');
await como('dani'); // no es amigo de nadie
comprobar('un extraño ve las de un perfil público de adulto', (await redes('ana'))?.length === 2);
comprobar('un extraño NO ve las del menor', (await redes('menor')) === null);
comprobar('un extraño NO ve las de un perfil privado', (await redes('caro')) === null);
comprobar('un perfil que no existe da nulo', (await redes('nadie')) === null);
await como('caro');
comprobar('la dueña del perfil privado sí ve las suyas', (await redes('caro'))?.length === 1);
await admin();
await q(`insert into bloqueos (quien, a) values ($1, $2)`, [personas.ana, personas.dani]);
await como('dani');
comprobar('con bloqueo no se ven', (await redes('ana')) === null);
await falla('sin sesión no se leen', async () => { await anonimo(); await redes('ana'); }, /permission denied/i);

// lo viejo en la columna (de antes del disparador) tampoco sale sucio al leer
await admin();
await q(`alter table perfiles disable trigger perfil_redes_validar`);
await q(`update perfiles set redes = $1::jsonb where usuario = 'ana'`,
  [JSON.stringify([{ red: 'web', url: 'javascript:alert(1)' }, { red: 'instagram', url: 'https://instagram.com/Ana' }])]);
await q(`alter table perfiles enable trigger perfil_redes_validar`);
await como('beto');
comprobar('al leer se vuelve a limpiar', JSON.stringify(await redes('ana')) === JSON.stringify([{ red: 'instagram', url: 'https://www.instagram.com/ana' }]),
  JSON.stringify(await redes('ana')));

// ================================================================ 5. permisos
console.log('Permisos');
await admin();
for (const [f, rol, debe] of [
  ['guardar_redes_perfil(jsonb)', 'authenticated', true], ['redes_perfil(text)', 'authenticated', true],
  ['guardar_redes_perfil(jsonb)', 'anon', false], ['redes_perfil(text)', 'anon', false],
  ['perfil_redes_validar()', 'authenticated', false]]) {
  comprobar(`${f} para ${rol}: ${debe ? 'sí' : 'no'}`,
    (await uno(`select has_function_privilege($1, $2, 'execute')`, [rol, 'public.' + f])) === debe);
}
comprobar('ver_perfil sigue sin tocarse (una sola)', (await uno(`select count(*)::int from pg_proc where proname = 'ver_perfil'`)) === 1);

console.log(`\n${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
