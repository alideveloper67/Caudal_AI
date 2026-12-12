// Pruebas de supabase/historias_duracion.sql (duración elegible de las historias) sobre PGlite.
//
//   node supabase/pruebas/historias_duracion.prueba.mjs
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
  'disenos_donador.sql', 'historias_destacadas.sql', 'disenos_donador_2.sql',
  'historias_duracion.sql', 'historias_duracion.sql']) {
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

await nuevaPersona('ana');
await nuevaPersona('beto');
await amistad('ana', 'beto');
await como('ana');

// una app vieja (sin p_largo, con los 7 de antes) sigue publicando y le toca 15
let h = await uno(`select publicar_historia($1::jsonb, 20, 'como antes', null, 'portada', '[]'::jsonb, null)`, [cancion('aaaaaaaaa01')]);
comprobar('sin p_largo: 15 s', h.largo === 15, JSON.stringify(h));
h = await uno(`select publicar_historia(p_cancion => $1::jsonb, p_inicio => 5)`, [cancion('aaaaaaaaa02')]);
comprobar('con nombres y sin p_largo: 15 s', h.largo === 15);
// eligiendo duración
for (const [pide, sale] of [[5, 5], [10, 10], [15, 15], [30, 30], [60, 60], [1, 5], [45, 30], [500, 60], [null, 15]]) {
  const x = await uno(`select publicar_historia(p_cancion => $1::jsonb, p_inicio => 40, p_largo => $2)`,
    [cancion('bbbbbbbbb' + String(sale).padStart(2, '0')), pide]);
  comprobar(`pide ${pide} → ${sale} s`, x.largo === sale, JSON.stringify(x.largo));
  await comoAdmin(() => q(`delete from historias where id = $1`, [x.id]));
}
// la letra puede llegar hasta los 60 s
h = await uno(`select publicar_historia(p_cancion => $1::jsonb, p_largo => 60, p_letra => $2::jsonb)`,
  [cancion('ccccccccc01'), JSON.stringify(Array.from({ length: 20 }, (_, i) => [i * 3000, 'línea ' + i]))]);
comprobar('60 s: guarda 20 líneas', h.letra.length === 20, String(h.letra.length));
comprobar('60 s: la última línea en el segundo 57', h.letra[19][0] === 57000, JSON.stringify(h.letra[19]));
// el amigo la ve con su largo
await como('beto');
const grupos = await uno(`select historias_amigos()`);
const deAna = JSON.stringify(grupos);
comprobar('beto ve la de 60 s con su largo', deAna.includes('"largo": 60') || deAna.includes('"largo":60'), deAna.slice(0, 300));
// a una destacada se copia con su largo
await como('ana');
const d = await comoAdmin(() => uno(`insert into destacadas (user_id, nombre) values ($1, 'Viaje') returning id`, [personas.ana]));
await comoAdmin(() => q(`select destacada_copiar($1, $2)`, [d, h.id]));  // interna: la llama destacadas_anadir
const item = await comoAdmin(() => uno(`select destacada_item_json(x) from destacadas_historias x where historia = $1`, [h.id]));
comprobar('la destacada guarda los 60 s', item.largo === 60, JSON.stringify(item));
// los permisos
await anonimo();
await falla('anon no publica', () => q(`select publicar_historia($1::jsonb)`, [cancion('ddddddddd01')]), /permission|permiso/i);
await admin();
const n = await uno(`select count(*)::int from pg_proc where proname = 'publicar_historia'`);
comprobar('queda una sola publicar_historia (sin ambigüedad)', n === 1, String(n));
await falla('la tabla no acepta 90 s', () => q(`update historias set largo = 90 where id = $1`, [h.id]), /largo_rango|check/i);
console.log(`${ok} OK, ${mal} fallan`);
process.exit(mal ? 1 : 0);
