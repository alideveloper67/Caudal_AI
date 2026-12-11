// Pruebas de supabase/propuesta_fondos_revision.sql (NO aplicada) sobre PGlite.
//
//   node supabase/pruebas/propuesta_fondos_revision.prueba.mjs
//
// Primero comprueba cómo está hoy (solo dueños) y luego pega la propuesta dos veces.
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
await db.exec(`
create schema realtime;
create table realtime.enviados (n serial, payload jsonb, evento text, tema text, privado boolean);
create function realtime.send(payload jsonb, event text, topic text, private boolean default true)
returns void language sql as $$ insert into realtime.enviados (payload, evento, tema, privado) values ($1, $2, $3, $4) $$;
grant usage on schema realtime to anon, authenticated;
`);
for (const f of ['esquema.sql', 'social.sql', 'listas.sql', 'listas_perfil.sql', 'premium.sql', 'perfil_portada.sql',
  'donadores_extra.sql', 'donadores_beneficios.sql',
  'logros.sql', 'cumpleanos.sql', 'perfil_publico_defecto.sql', 'perfil_social.sql', 'grupos.sql',
  'notificaciones_dispositivo.sql', 'notificaciones_v2.sql', 'historias.sql', 'likes_respuestas.sql',
  'mascotas_propias.sql', 'retos_dj.sql', 'etiquetas_y_respuestas.sql', 'moderadores_modulos.sql',
  'disenos_historias_notas.sql', 'titulo_moderador.sql', 'disenos_donador.sql',
  ]) {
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
    [usuario + '@prueba.test', usuario, usuario]);
  personas[usuario] = r.rows[0].id;
  await db.query(`update public.perfiles set fecha_nacimiento = '1990-05-05'::date where id = $1`, [r.rows[0].id]);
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
const cancion = (id) => JSON.stringify({ video_id: id, titulo: 'Canción ' + id, artista: 'Artista', miniatura: 'https://i.ytimg.com/vi/' + id + '/hq.jpg' });
const titulo = (u, clave) => q(`insert into titulos_especiales (user_id, titulo, nombre) values ($1, $2, 'Título')
   on conflict (user_id, titulo) do nothing`, [personas[u], clave]);

for (const u of ['dona', 'ana', 'beto']) await nuevaPersona(u);
await admin();
await titulo('dona', 'donador_caudal');
for (const u of ['ana', 'dona']) {
  await q(`insert into amistades (de, para, estado, respondido) values ($1, $2, 'aceptada', now())`, [personas[u], personas.beto]);
}

for (const u of ['r1', 'r2', 'r3', 'revi', 'grupi', 'jefe']) await nuevaPersona(u);
await admin();
await titulo('jefe', 'fundador_caudal');
await q(`update perfiles set perfil_publico = true where id = $1`, [personas.dona]);
await q(`update perfiles set fondo_animado = 'propio', fondo_animado_url = id::text || '/fondo_animado.gif',
         fondo_animado_cambio = now() where id = $1`, [personas.dona]);
await q(`insert into moderadores (user_id, modulos) values ($1, array['revision']), ($2, array['grupos'])`,
  [personas.revi, personas.grupi]);
for (const u of ['r1', 'r2', 'r3']) {
  await como(u);
  try { await uno(`select reportar_fondo_perfil('dona', 'no me gusta')`); } catch (e) { console.log('REPORTE: ' + e.message); process.exit(2); }
}

console.log('Hoy: solo los dueños');
await como('revi');
await falla('el módulo revisión todavía no ve los fondos', () => q(`select fondos_reportados()`), /equipo de Caudal/);
await como('jefe');
comprobar('un dueño sí', (await uno(`select fondos_reportados()`)).length === 1);

console.log('Con la propuesta');
await admin();
await db.exec(sql('propuesta_fondos_revision.sql'));
await db.exec(sql('propuesta_fondos_revision.sql'));
await como('revi');
const l = await uno(`select fondos_reportados()`);
comprobar('el módulo revisión ve los fondos reportados', l.length === 1 && l[0].reportes === 3, JSON.stringify(l));
await como('grupi');
await falla('otro módulo no', () => q(`select fondos_reportados()`), /equipo de Caudal/);
await falla('ni revisa', () => q(`select revisar_fondo_perfil('dona', false)`), /equipo de Caudal/);
await como('jefe');
comprobar('los dueños siguen pudiendo', (await uno(`select fondos_reportados()`)).length === 1);
await como('revi');
comprobar('quitar el fondo', (await uno(`select revisar_fondo_perfil('dona', false)`)) === true);
await admin();
const p = (await q(`select fondo_animado, fondo_animado_url from perfiles where id = $1`, [personas.dona]))[0];
comprobar('el fondo se quitó y los reportes se borraron', p.fondo_animado === 'ninguno' && p.fondo_animado_url === null
  && (await uno(`select count(*)::int from fondo_reportes`)) === 0, JSON.stringify(p));
await como('revi');
await falla('la ayuda sigue siendo interna', () => q(`select fondo_soy_dueno()`), /permission denied/i);
await como('dona');
await falla('una donadora no se cuela', () => q(`select fondos_reportados()`), /equipo de Caudal/);

console.log(`\n${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);