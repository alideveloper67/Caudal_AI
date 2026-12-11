// Pruebas de supabase/perfil_v2.sql (música que suena sola solo de donadores, cifra de amigos y reportar
// un perfil) sobre PGlite.
//
//   node supabase/pruebas/perfil_v2.prueba.mjs
//
// Carga lo que va antes y ejecuta perfil_v2.sql DOS veces (se puede repetir sin romper).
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
for (const f of ['esquema.sql', 'social.sql', 'listas.sql', 'listas_perfil.sql', 'premium.sql', 'perfil_portada.sql',
  'logros.sql', 'cumpleanos.sql', 'perfil_publico_defecto.sql', 'perfil_social.sql', 'donadores_extra.sql',
  'donadores_beneficios.sql', 'titulo_moderador.sql', 'cancion_perfil_donador.sql',
  'perfil_v2.sql', 'perfil_v2.sql']) {
  try { await db.exec(sql(f)); } catch (e) { console.log('Al cargar ' + f + ': ' + e.message); process.exit(2); }
}

let ok = 0, mal = 0;
function comprobar(nombre, cond, detalle = '') {
  if (cond) ok++; else { mal++; console.log('  FALLA: ' + nombre + (detalle ? '  -> ' + detalle : '')); }
}
const personas = {};
const adulto = `'1990-05-05'::date`;
const menor = `((now() at time zone 'America/Lima')::date - interval '15 years')::date`;
async function nuevaPersona(usuario, nacimiento = adulto) {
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
async function amigos(x, y) {
  const yo = quienSoy;
  await admin();
  await q(`insert into amistades (de, para, estado, respondido) values ($1, $2, 'aceptada', now())`, [personas[x], personas[y]]);
  quienSoy = yo; await volver();
}
async function titulo(u, t, vence = null) {
  const yo = quienSoy;
  await admin();
  await q(`insert into titulos_especiales (user_id, titulo, nombre, vence) values ($1, $2, $2, $3)`, [personas[u], t, vence]);
  quienSoy = yo; await volver();
}
const social = async (u) => await uno(`select perfil_social($1)`, [u]);
const pres = { video_id: 'presentaci1', titulo: 'Intro', artista: 'Yo', miniatura: '', inicio: 10 };

// dona: donador; mode: moderador; prueba: pase vencido; comun: sin beneficios; priv: privado; nino: menor
for (const u of ['dona', 'mode', 'prueba', 'comun', 'ana', 'priv', 'bloq']) await nuevaPersona(u);
await nuevaPersona('nino', menor);
await admin();
await q(`update perfiles set perfil_publico = false where usuario = 'priv'`);
await titulo('dona', 'donador_caudal');
await titulo('mode', 'moderador_caudal');
await titulo('prueba', 'invitado_caudal', new Date(Date.now() - 86400e3).toISOString());
for (const u of ['dona', 'mode', 'prueba', 'comun', 'priv', 'nino']) {
  await como(u);
  await q(`select guardar_perfil_social($1::jsonb)`, [JSON.stringify({ presentacion: pres })]);
}

// ---------------------------------------------------------------- 1. suena sola solo con beneficios
await como('ana');
let s = await social('dona');
comprobar('donador: la presentación suena sola', s?.suena_sola === true && s?.dueno_premium === true, JSON.stringify(s));
comprobar('donador: la presentación sigue llegando', s?.presentacion?.video_id === 'presentaci1');
s = await social('mode');
comprobar('moderador (es_premium): suena sola', s?.suena_sola === true);
s = await social('prueba');
comprobar('pase de prueba vencido: no suena sola', s?.suena_sola === false && s?.dueno_premium === false, JSON.stringify(s));
s = await social('comun');
comprobar('sin beneficios: no suena sola', s?.suena_sola === false && s?.dueno_premium === false);
comprobar('sin beneficios: la presentación llega igual (para el botón)', s?.presentacion?.video_id === 'presentaci1');

await como('dona');
s = await social('dona');
comprobar('en el propio nunca suena sola', s?.suena_sola === false && s?.dueno_premium === true);
await q(`select guardar_perfil_social('{"presentacion": null}'::jsonb)`);
await como('ana');
s = await social('dona');
comprobar('donador sin presentación: nada suena solo', s?.suena_sola === false && s?.presentacion === null, JSON.stringify(s?.presentacion));
await como('dona');
await q(`select guardar_perfil_social($1::jsonb)`, [JSON.stringify({ presentacion: pres })]);

// beneficios que vencen: deja de sonar sola sin tocar nada más
await admin();
await q(`update titulos_especiales set vence = now() - interval '1 minute' where user_id = $1`, [personas.dona]);
await como('ana');
comprobar('al vencer los beneficios deja de sonar sola', (await social('dona'))?.suena_sola === false);
await admin();
await q(`update titulos_especiales set vence = null where user_id = $1`, [personas.dona]);
await como('ana');
comprobar('al volver a donar vuelve a sonar sola', (await social('dona'))?.suena_sola === true);

// ---------------------------------------------------------------- 2. quién lo ve (sin cambios)
comprobar('privado sin ser amigo: nada', (await social('priv')) === null);
comprobar('menor sin ser amigo: nada', (await social('nino')) === null);
await amigos('ana', 'priv');
comprobar('privado siendo amigo: sí', (await social('priv'))?.suena_sola === false);
await como('bloq');
await q(`select bloquear($1)`, [personas.dona]);
comprobar('con bloqueo: nada', (await social('dona')) === null);
await anonimo();
await falla('anon no llama perfil_social', () => social('dona'), /permission|permiso/i);

// ---------------------------------------------------------------- 3. cifra de amigos
await amigos('ana', 'dona');
await amigos('comun', 'dona');
await como('ana');
s = await social('dona');
comprobar('cuenta los amigos del dueño', s?.amigos === 2, JSON.stringify(s?.amigos));
comprobar('cuenta amigos de un privado al ser su amigo', (await social('priv'))?.amigos === 1);
await admin();
await q(`insert into amistades (de, para, estado) values ($1, $2, 'pendiente')`, [personas.mode, personas.dona]);
await como('ana');
comprobar('una solicitud pendiente no cuenta', (await social('dona'))?.amigos === 2);
s = await social('ana');
comprobar('el propio también trae sus pasos y sus amigos', s?.pasos && s?.amigos === 2 && s?.es_mio === true);
comprobar('las claves de siempre siguen ahí',
  ['es_mio', 'nota', 'presentacion', 'racha', 'animo', 'vitrina', 'mural_abierto', 'puedo_escribir_mural', 'cumple_hoy',
    'completo', 'aro'].every((k) => k in s), Object.keys(s).join(','));

// ---------------------------------------------------------------- 4. la canción de fondo de donador no cambió
await como('comun');
await q(`update perfiles set cancion_perfil = '{"video_id":"fondo123456","titulo":"x","artista":"y"}' where id = auth.uid()`);
await como('ana');
comprobar('sin beneficios no hay canción de fondo', (await uno(`select cancion_perfil_donador('comun')`)) === null);

// ---------------------------------------------------------------- 5. reportar un perfil
await como('ana');
let r = await uno(`select reportar_perfil('comun', 'Spam')`);
comprobar('reportar devuelve un mensaje amable', /Gracias/.test(r), r);
r = await uno(`select reportar_perfil('COMUN', 'Otro motivo')`);
await admin();
const filas = await q(`select motivo from perfil_reportes where perfil = $1`, [personas.comun]);
comprobar('repetir no duplica: actualiza el motivo', filas.length === 1 && filas[0].motivo === 'Otro motivo', JSON.stringify(filas));
await como('ana');
await falla('no se reporta el propio perfil', () => uno(`select reportar_perfil('ana')`), /propio/);
await falla('perfil que no existe', () => uno(`select reportar_perfil('nadie_x')`), /No encontramos/);
await como('nino');
comprobar('un menor también puede reportar', /Gracias/.test(await uno(`select reportar_perfil('comun', '')`)));
await como('ana');
await uno(`select reportar_perfil('dona', ${"'" + 'x'.repeat(500) + "'"})`);
await admin();
comprobar('el motivo se corta a 200 letras', (await uno(`select char_length(motivo) from perfil_reportes where perfil = $1 and quien = $2`,
  [personas.dona, personas.ana])) === 200);
// límite de 20 por hora
for (let i = 0; i < 20; i++) await nuevaPersona('rep' + i);
await como('ana');
let n = 0;
for (let i = 0; i < 20; i++) {
  try { await uno(`select reportar_perfil($1)`, ['rep' + i]); n++; } catch { await volver(); }
}
comprobar('como mucho 20 reportes por hora', n === 18, 'pasaron ' + n);
comprobar('repetir uno ya hecho no choca con el límite', /Gracias/.test(await uno(`select reportar_perfil('comun', 'otra vez')`)));
await anonimo();
await falla('anon no reporta', () => uno(`select reportar_perfil('comun')`), /permission|permiso/i);
await como('ana');
await falla('la tabla no se lee directo', () => q(`select * from perfil_reportes`), /permission|permiso/i);
await falla('una persona cualquiera no ve los reportados', () => uno(`select perfiles_reportados()`), /equipo/);
await como('mode');
const lista = await uno(`select perfiles_reportados()`);
comprobar('el moderador ve los reportados, los más reportados primero', lista?.[0]?.usuario === 'comun' && lista[0].reportes === 2,
  JSON.stringify(lista?.[0]));

// ---------------------------------------------------------------- 6. permisos
await admin();
for (const f of ['perfil_social(text)', 'reportar_perfil(text, text)', 'perfiles_reportados()']) {
  comprobar('anon no llama ' + f, (await uno(`select has_function_privilege('anon', 'public.${f}', 'execute')`)) === false);
  comprobar('authenticated llama ' + f, (await uno(`select has_function_privilege('authenticated', 'public.${f}', 'execute')`)) === true);
}
comprobar('una sola perfil_social (misma firma)', (await uno(`select count(*)::int from pg_proc where proname = 'perfil_social'`)) === 1);

console.log(`perfil_v2: ${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
