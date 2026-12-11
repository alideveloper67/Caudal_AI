// Pruebas de supabase/disenos_donador_notas.sql sobre PGlite.
//
//   node supabase/pruebas/disenos_donador_notas.prueba.mjs
//
// Carga todo lo que va antes y ejecuta el archivo nuevo DOS veces (se puede repetir sin romper).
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
  'disenos_donador_notas.sql', 'disenos_donador_notas.sql']) {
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

const NUEVAS = ['duotono', 'papel', 'atardecer', 'marmol', 'seda', 'tinta'];
const RESPALDO = { duotono: 'degradado', papel: 'minimal', atardecer: 'degradado', marmol: 'minimal', seda: 'vinilo', tinta: 'noche',
  aurora_boreal: 'noche', cosmos: 'noche', oro: 'vinilo', prisma: 'holograma' };

console.log('Listas');
await como('ana');
const ne = await uno(`select nota_estilos()`);
comprobar('las 10 de siempre, las 4 exclusivas de antes y las 6 nuevas, en su orden', ne.length === 20 && ne[0] === 'clasica'
  && ne[9] === 'minimal' && JSON.stringify(ne.slice(10)) === JSON.stringify(['aurora_boreal', 'cosmos', 'oro', 'prisma', ...NUEVAS]),
  JSON.stringify(ne));
comprobar('nota_estilos_donador tiene las 10 exclusivas', (await uno(`select nota_estilos_donador()`)).length === 10);
const he = await uno(`select historia_estilos()`);
comprobar('las historias no cambian', he.length === 23 && he[22] === 'prisma', JSON.stringify(he));
await falla('el respaldo de las notas es interno', () => q(`select nota_diseno_respaldo('seda')`), /permission denied/i);
await anonimo();
comprobar('sin sesión se leen las listas', (await uno(`select nota_estilos()`)).length === 20);

console.log('Sin beneficios: cae a su pariente');
await como('ana');
for (const [pide, cae] of Object.entries(RESPALDO)) {
  const n = await uno(`select publicar_nota($1::jsonb, 'hola', null, $2)`, [cancion('aaaaaaaaa01'), pide]);
  comprobar(`${pide} cae a ${cae}`, n.estilo === cae, n.estilo);
}
let n = await uno(`select publicar_nota($1::jsonb, 'x', null, 'MARMOL')`, [cancion('aaaaaaaaa01')]);
comprobar('en mayúsculas también', n.estilo === 'minimal', n.estilo);
n = await uno(`select publicar_nota($1::jsonb, 'como antes')`, [cancion('aaaaaaaaa01')]);
comprobar('la firma de siempre sigue funcionando', n.estilo === 'clasica');
n = await uno(`select publicar_nota($1::jsonb, 'x', array['beto'])`, [cancion('aaaaaaaaa01')]);
comprobar('la firma con etiquetas sigue funcionando', n.estilo === 'clasica' && n.etiquetas.length === 1, JSON.stringify(n));
n = await uno(`select publicar_nota($1::jsonb, 'x', null, 'inventado')`, [cancion('aaaaaaaaa01')]);
comprobar('uno desconocido cae a la clásica', n.estilo === 'clasica');
n = await uno(`select publicar_nota($1::jsonb, 'x', null, 'neon')`, [cancion('aaaaaaaaa01')]);
comprobar('los de siempre siguen para todos', n.estilo === 'neon');

console.log('Con beneficios');
await como('dona');
for (const e of NUEVAS) {
  const x = await uno(`select publicar_nota(p_cancion => $1::jsonb, p_texto => 'Mía', p_estilo => $2)`, [cancion('ddddddddd01'), e]);
  comprobar(`una donadora publica con ${e}`, x.estilo === e, x.estilo);
}
await admin();
await q(`delete from titulos_especiales where user_id = $1`, [personas.dona]);
await como('beto');
const deDona = await uno(`select nota_de('dona')`);
comprobar('si deja de donar, su nota sigue con su diseño', deDona && deDona.estilo === 'tinta', JSON.stringify(deDona));
await como('dona');
n = await uno(`select publicar_nota($1::jsonb, 'x', null, 'papel')`, [cancion('ddddddddd02')]);
comprobar('pero una nueva ya cae a su pariente', n.estilo === 'minimal', n.estilo);

console.log('Historias intactas');
await como('ana');
const h = await uno(`select publicar_historia($1::jsonb, 0, 'x', null, 'cosmos')`, [cancion('hhhhhhhhh01')]);
comprobar('publicar_historia sigue igual (galaxia sin beneficios cae a medianoche)', h.estilo === 'medianoche', h.estilo);

await anonimo();
await falla('sin sesión no se publica una nota', () => q(`select publicar_nota($1::jsonb, '', null, 'seda')`, [cancion('xxxxxxxxx01')]), /permission denied/i);

console.log('Volver a pegar');
await admin();
await db.exec(sql('disenos_donador_notas.sql'));
await como('beto');
comprobar('pegar otra vez no cambia lo publicado', (await uno(`select nota_de('ana')`)).estilo === 'neon');

console.log(`\n${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
