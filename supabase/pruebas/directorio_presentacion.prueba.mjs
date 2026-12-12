// Pruebas de supabase/directorio_presentacion.sql («Perfiles de Caudal»: presentación, compatibilidad,
// te sigue, amigos en común y seguidores) sobre PGlite.
//
//   node supabase/pruebas/directorio_presentacion.prueba.mjs
//
// Carga todo lo que va antes y lo ejecuta DOS veces (se puede repetir sin romper).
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
  'logros.sql', 'cumpleanos.sql', 'perfil_publico_defecto.sql', 'perfil_social.sql',
  'grupos.sql', 'notificaciones_dispositivo.sql', 'notificaciones_v2.sql', 'historias.sql', 'likes_respuestas.sql',
  'mascotas_propias.sql', 'retos_dj.sql', 'etiquetas_y_respuestas.sql', 'moderadores_modulos.sql', 'disenos_historias_notas.sql',
  'seguidores.sql', 'chat_musical.sql', 'compatibilidad.sql',
  'directorio_presentacion.sql', 'directorio_presentacion.sql']) {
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
     values (gen_random_uuid(), $1, jsonb_build_object('usuario', $2::text, 'nombre', $2::text)) returning id`,
    [usuario + '@prueba.test', usuario]);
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
async function volver() { if (quienSoy === '__admin') await admin(); else if (quienSoy === '__anon') await anonimo(); else await como(quienSoy); }
async function q(t, p = []) { return (await db.query(t, p)).rows; }
async function uno(t, p = []) { const r = await q(t, p); return Object.values(r[0])[0]; }
async function falla(nombre, fn, patron) {
  try { await fn(); comprobar(nombre, false, 'no falló'); }
  catch (e) { comprobar(nombre, patron ? patron.test(String(e.message)) : true, String(e.message)); }
  await volver();
}
const amistad = (a, b) => q(`insert into amistades (de, para, estado, respondido) values ($1, $2, 'aceptada', now())`,
  [personas[a], personas[b]]);
const vid = (n) => ('v' + String(n).padStart(10, '0')).slice(0, 11);
const escuchar = (u, n, veces, artista = 'Grupo ' + (n % 4)) => q(
  `insert into escuchas (user_id, clave, datos, fecha)
   select $1, 'yt:' || $2::text, jsonb_build_object('titulo', 'Tema ' || $2::text, 'artista', $3::text, 'video_id', $2::text),
          now() - interval '1 day' from generate_series(1, $4::int)`,
  [personas[u], vid(n), artista, veces]);
const compat = (otro) => uno(`select compatibilidad_con($1)`, [personas[otro]]);


for (const u of ['ana', 'beto', 'caro', 'dani', 'eva', 'menor']) {
  await nuevaPersona(u, u === 'menor' ? `'2015-01-01'::date` : undefined);
}
await admin();
await q(`update perfiles set perfil_publico = true`);
await q(`update perfiles set presentacion = '{"video_id":"abc12345678","titulo":"Lamento","artista":"Enanitos","miniatura":"","inicio":30}'::jsonb where usuario = 'caro'`);
await q(`update perfiles set mostrar_top = false where usuario = 'dani'`);
// ana y beto escuchan a los mismos artistas; caro, otros; dani igual que ana pero lo oculta
for (let i = 0; i < 6; i++) {
  await escuchar('ana', i, 3, 'Soda Stereo');
  await escuchar('beto', 100 + i, 3, 'Soda Stereo');
  await escuchar('caro', 200 + i, 3, 'Otro Grupo');
  await escuchar('dani', 300 + i, 3, 'Soda Stereo');
}
// amistades: ana-eva, beto-eva (eva es amiga en común de ana y beto)
await amistad('ana', 'eva');
await amistad('beto', 'eva');
// beto sigue a ana; ana sigue a caro
await q(`insert into seguidores (quien, a) values ($1, $2), ($3, $4)`, [personas.beto, personas.ana, personas.ana, personas.caro]);

await como('ana');
const filas = await q(`select * from explorar_perfiles('', 30, 0)`);
const de = (u) => filas.find((f) => f.usuario === u);
comprobar('no salgo yo ni el menor', !de('ana') && !de('menor'), JSON.stringify(filas.map((f) => f.usuario)));
comprobar('salen beto, caro, dani y eva', ['beto', 'caro', 'dani', 'eva'].every((u) => de(u)));
comprobar('beto: compatibilidad alta (mismos artistas)', de('beto').compatibilidad >= 90, String(de('beto').compatibilidad));
comprobar('caro: compatibilidad baja (otros artistas)', de('caro').compatibilidad !== null && de('caro').compatibilidad < 30, String(de('caro').compatibilidad));
comprobar('dani: sin porcentaje porque oculta sus estadísticas', de('dani').compatibilidad === null);
comprobar('eva: sin datos, sin porcentaje', de('eva').compatibilidad === null);
comprobar('sin búsqueda, el más afín sale primero', filas[0].usuario === 'beto', filas.map((f) => f.usuario).join(','));
comprobar('beto me sigue', de('beto').te_sigue === true && de('caro').te_sigue === false);
comprobar('yo sigo a caro', de('caro').lo_sigo === true && de('beto').lo_sigo === false);
comprobar('caro tiene 1 seguidor', de('caro').seguidores === 1);
comprobar('puedo seguir a los adultos públicos', de('beto').puedo_seguir === true);
comprobar('beto: 1 amigo en común (eva)', de('beto').amigos_comun === 1, String(de('beto').amigos_comun));
comprobar('caro: 0 amigos en común', de('caro').amigos_comun === 0);
comprobar('caro trae su presentación', de('caro').presentacion?.titulo === 'Lamento');
comprobar('beto sin presentación', de('beto').presentacion === null);
const busca = await q(`select usuario from explorar_perfiles('car', 30, 0)`);
comprobar('la búsqueda filtra', busca.length === 1 && busca[0].usuario === 'caro', JSON.stringify(busca));
const pag = await q(`select usuario from explorar_perfiles('', 2, 2)`);
comprobar('la paginación sigue el mismo orden', pag.map((f) => f.usuario).join(',') === filas.slice(2, 4).map((f) => f.usuario).join(','));
await anonimo();
await falla('anon no puede llamarla', () => q(`select * from explorar_perfiles('', 30, 0)`), /permission|permiso/i);
await admin();
console.log(`${ok} OK, ${mal} fallan`);
process.exit(mal ? 1 : 0);
