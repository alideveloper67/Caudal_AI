// Pruebas de supabase/disenos_donador_2.sql (seis diseños de historia más para donadores) sobre PGlite.
//
//   node supabase/pruebas/disenos_donador_2.prueba.mjs
//
// Carga todo lo que va antes y ejecuta cada archivo nuevo DOS veces (se puede repetir sin romper).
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
  'disenos_historias_notas.sql', 'titulo_moderador.sql',
  'disenos_donador.sql', 'historias_destacadas.sql', 'disenos_donador_2.sql', 'disenos_donador_2.sql']) {
  try { await db.exec(sql(f)); } catch (e) { console.log('Al cargar ' + f + ': ' + e.message); process.exit(2); }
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
async function comoAdmin(fn) { const yo = quienSoy; await admin(); try { return await fn(); } finally { quienSoy = yo; await volver(); } }
const cancion = (id) => JSON.stringify({ video_id: id, titulo: 'Canción ' + id, artista: 'Artista', miniatura: 'https://i.ytimg.com/vi/' + id + '/hq.jpg' });
const amistad = (a, b) => q(`insert into amistades (de, para, estado, respondido) values ($1, $2, 'aceptada', now())`,
  [personas[a], personas[b]]);
const titulo = (u, clave, vence = null) => q(
  `insert into titulos_especiales (user_id, titulo, nombre, vence) values ($1, $2, 'Título', $3)
   on conflict (user_id, titulo) do update set vence = excluded.vence`, [personas[u], clave, vence]);
const quitarTitulo = (u, clave) => q(`delete from titulos_especiales where user_id = $1 and titulo = $2`, [personas[u], clave]);
const publico = (u, si) => q(`update perfiles set perfil_publico = $2 where id = $1`, [personas[u], si]);

// dona: donadora · ana: sin beneficios · mod: moderador de Caudal · prue: código de prueba vigente
// vieja: código vencido · beto: amigo de dona · fan: extraño mayor · nene: menor amigo de dona
// chico: menor extraño · malo: bloqueado · nina: donadora menor · r1..r3: quienes reportan · revi: moderador
for (const u of ['dona', 'ana', 'mod', 'prue', 'vieja', 'beto', 'fan', 'malo', 'r1', 'r2', 'r3', 'revi', 'aliceo']) await nuevaPersona(u);
await nuevaPersona('nene', `(current_date - interval '14 years')::date`);
await nuevaPersona('chico', `(current_date - interval '15 years')::date`);
await nuevaPersona('nina', `(current_date - interval '16 years')::date`);
await admin();
await titulo('dona', 'donador_caudal');
await titulo('mod', 'moderador_caudal');
await titulo('prue', 'invitado_caudal', new Date(Date.now() + 86400000).toISOString());
await titulo('vieja', 'invitado_caudal', new Date(Date.now() - 86400000).toISOString());
await titulo('nina', 'donador_caudal');
await titulo('aliceo', 'fundador_caudal');
for (const u of ['beto', 'nene', 'malo']) await amistad('dona', u);
await amistad('nina', 'beto');
await amistad('ana', 'beto');
for (const u of ['dona', 'ana', 'fan', 'beto', 'r1', 'r2', 'r3']) await publico(u, true);
await q(`insert into bloqueos (quien, a) values ($1, $2)`, [personas.malo, personas.dona]);

const nuevas = ['duotono', 'papel', 'marmol', 'grano', 'seda', 'crepusculo'];
const antes = ['aurora_boreal', 'cosmos', 'fuego_liquido', 'disco_oro', 'lluvia_neon', 'prisma'];

// ================================================================ listas
console.log('Listas');
await como('ana');
const he = await uno(`select historia_estilos()`);
comprobar('las 17 de siempre, las 6 exclusivas de antes y las 6 nuevas, en su orden', he.length === 29 && he[0] === 'portada'
  && he[16] === 'ondas' && JSON.stringify(he.slice(17)) === JSON.stringify([...antes, ...nuevas]), JSON.stringify(he));
const hx = await uno(`select historia_estilos_donador()`);
comprobar('las exclusivas: las de antes primero', JSON.stringify(hx) === JSON.stringify([...antes, ...nuevas]), JSON.stringify(hx));
const ne = await uno(`select nota_estilos()`);
comprobar('las notas no se tocan', ne.length === 14 && ne[0] === 'clasica'
  && JSON.stringify(ne.slice(10)) === JSON.stringify(['aurora_boreal', 'cosmos', 'oro', 'prisma']), JSON.stringify(ne));
await falla('el respaldo es interno', () => q(`select historia_donador_respaldo('papel')`), /permission denied/i);

// ================================================================ sin beneficios
console.log('Sin beneficios: su pariente de siempre');
const respaldo = { duotono: 'portada', papel: 'minimal', marmol: 'medianoche', grano: 'vinilo', seda: 'sakura', crepusculo: 'atardecer',
  aurora_boreal: 'aurora', cosmos: 'medianoche', fuego_liquido: 'atardecer', disco_oro: 'vinilo', lluvia_neon: 'neon', prisma: 'holograma' };
for (const [pide, cae] of Object.entries(respaldo)) {
  await admin(); await q(`delete from historias where user_id = $1`, [personas.ana]); await q(`delete from historias_dia`); await como('ana');
  const h = await uno(`select publicar_historia($1::jsonb, 0, '', null, $2)`, [cancion('aaaaaaaaaa3'), pide]);
  comprobar(`sin beneficios, ${pide} cae a ${cae}`, h.estilo === cae, h.estilo);
}
await como('vieja');
let h = await uno(`select publicar_historia($1::jsonb, 0, '', null, 'SEDA')`, [cancion('vvvvvvvvv01')]);
comprobar('con el código de prueba vencido tampoco', h.estilo === 'sakura', h.estilo);

// ================================================================ con beneficios
console.log('Con beneficios');
await admin(); await q(`delete from historias_dia`);
await como('dona');
for (const e of nuevas) {
  const x = await uno(`select publicar_historia(p_cancion => $1::jsonb, p_estilo => $2)`, [cancion('ddddddddd' + e.slice(0, 2)), e]);
  comprobar(`la donadora publica con ${e}`, x.estilo === e, x.estilo);
}
await admin(); await q(`delete from historias where user_id = $1`, [personas.dona]); await q(`delete from historias_dia`);
for (const [u, e] of [['mod', 'papel'], ['prue', 'marmol'], ['aliceo', 'crepusculo'], ['dona', 'cosmos']]) {
  await como(u);
  const x = await uno(`select publicar_historia(p_cancion => $1::jsonb, p_estilo => $2)`, [cancion('mmmmmmmmm01'), e]);
  comprobar(`${u} (con beneficios) usa ${e}`, x.estilo === e, x.estilo);
}

// ================================================================ lo de siempre
console.log('Lo de siempre sigue igual');
await admin(); await q(`delete from historias_dia`); await q(`delete from historias`);
await como('ana');
h = await uno(`select publicar_historia($1::jsonb, 5, 'como antes')`, [cancion('aaaaaaaaaa6')]);
comprobar('la firma de siempre (sin diseño ni etiquetas) sigue funcionando', h.estilo === 'portada' && h.inicio === 5);
h = await uno(`select publicar_historia($1::jsonb, 0, 'sin emoji', null, 'vinilo')`, [cancion('aaaaaaaaaa7')]);
comprobar('sin emoji (lo que mandan las apps nuevas)', h.emoji === null && h.estilo === 'vinilo', JSON.stringify(h).slice(0, 200));
h = await uno(`select publicar_historia($1::jsonb, 0, 'con emoji', '🔥', 'sakura')`, [cancion('aaaaaaaaaa8')]);
comprobar('las apps viejas aún mandan su emoji y se guarda', h.emoji === '🔥', h.emoji);
h = await uno(`select publicar_historia($1::jsonb, 0, 'Hola 🌙 desde el teclado', null, 'portada')`, [cancion('aaaaaaaaaa9')]);
comprobar('los emojis del teclado van dentro del texto', h.texto === 'Hola 🌙 desde el teclado', h.texto);
h = await uno(`select publicar_historia($1::jsonb, 0, '', null, 'inventado')`, [cancion('aaaaaaaab01')]);
comprobar('uno desconocido sigue cayendo a la carátula', h.estilo === 'portada');
await anonimo();
await falla('sin sesión no se publica', () => q(`select publicar_historia($1::jsonb, 0, '', null, 'papel')`, [cancion('xxxxxxxxx01')]), /permission denied/i);

console.log(`\n${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
