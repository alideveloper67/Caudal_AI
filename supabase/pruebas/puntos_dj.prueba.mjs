// Pruebas de supabase/puntos_dj.sql sobre PGlite (Postgres en WebAssembly, sin servidor ni Docker).
//
//   node supabase/pruebas/puntos_dj.prueba.mjs
//
// Usa el PGlite que ya está instalado en agenty-ai (no se instala nada aquí). Otra ruta:
//   PGLITE_RUTA=C:\ruta\a\@electric-sql\pglite node supabase/pruebas/puntos_dj.prueba.mjs
//
// Carga esquema.sql y luego puntos_dj.sql DOS veces (debe ser repetible). Comprueba que:
// - antes del SQL la nube rechaza el tipo 'puntos_dj' (por eso hace falta aplicarlo);
// - después lo acepta, con el formato de las apps ({"puntos": [s0..s7]}), y sigue aceptando los tipos de antes;
// - cada persona solo ve y toca sus propios puntos (las reglas de fila de «guardados» siguen igual);
// - un tipo inventado sigue rechazado.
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
await db.exec(sql('esquema.sql'));

let ok = 0, mal = 0;
function comprobar(nombre, cond, detalle = '') {
  if (cond) { ok++; } else { mal++; console.log('  FALLA: ' + nombre + (detalle ? '  -> ' + detalle : '')); }
}
async function falla(fn) {
  try { await fn(); return false; } catch (_e) { return true; }
}

const personas = {};
async function nuevaPersona(usuario) {
  const r = await db.query(
    `insert into auth.users (id, email, raw_user_meta_data)
     values (gen_random_uuid(), $1, jsonb_build_object('usuario', $2::text, 'nombre', $2::text))
     returning id`, [usuario + '@prueba.test', usuario]);
  personas[usuario] = r.rows[0].id;
}
async function como(usuario) {
  await db.exec('reset role');
  await db.query(`select set_config('request.jwt.claim.sub', $1, false)`, [personas[usuario]]);
  await db.exec('set role authenticated');
}
async function admin() {
  await db.exec('reset role');
}

await nuevaPersona('aligeri');
await nuevaPersona('otra');
const puntos = { tipo: 'puntos_dj', id: 'yt:abc123', puntos: [12.5, null, 64.0, null, null, null, null, 201.25] };

// ---------------------------------------------------------------- antes del SQL
await como('aligeri');
comprobar('sin el SQL la nube rechaza los puntos', await falla(() => db.query(
  `insert into public.guardados (tipo, id, datos) values ('puntos_dj', 'yt:abc123', $1)`, [puntos])));

// ---------------------------------------------------------------- con el SQL (dos veces)
await admin();
await db.exec(sql('puntos_dj.sql'));
await db.exec(sql('puntos_dj.sql'));

await como('aligeri');
await db.query(`insert into public.guardados (tipo, id, datos) values ('puntos_dj', 'yt:abc123', $1)`, [puntos]);
// lo que hace la app al cambiar un punto: upsert por (user_id, tipo, id)
const nuevos = { ...puntos, puntos: [12.5, 30.0, 64.0, null, null, null, null, 201.25] };
await db.query(`insert into public.guardados (tipo, id, datos) values ('puntos_dj', 'yt:abc123', $1)
                on conflict (user_id, tipo, id) do update set datos = excluded.datos`, [nuevos]);
let r = await db.query(`select datos from public.guardados where tipo = 'puntos_dj'`);
comprobar('se guarda una sola fila por canción', r.rows.length === 1, r.rows.length);
comprobar('con los 8 puntos tal cual', JSON.stringify(r.rows[0].datos.puntos) === JSON.stringify(nuevos.puntos),
  JSON.stringify(r.rows[0].datos));

for (const tipo of ['album', 'lista', 'artista', 'lista_inteligente']) {
  comprobar(`sigue aceptando ${tipo}`, !(await falla(() => db.query(
    `insert into public.guardados (tipo, id, datos) values ($1, 'x1', '{}')`, [tipo]))));
}
comprobar('un tipo inventado sigue rechazado', await falla(() => db.query(
  `insert into public.guardados (tipo, id, datos) values ('cualquiera', 'x1', '{}')`)));

// ---------------------------------------------------------------- cada uno lo suyo
await como('otra');
r = await db.query(`select * from public.guardados where tipo = 'puntos_dj'`);
comprobar('otra persona no ve mis puntos', r.rows.length === 0, r.rows.length);
await db.query(`update public.guardados set datos = '{}' where tipo = 'puntos_dj'`);
await db.query(`delete from public.guardados where tipo = 'puntos_dj'`);
await como('aligeri');
r = await db.query(`select datos from public.guardados where tipo = 'puntos_dj'`);
comprobar('y no los puede cambiar ni borrar', r.rows.length === 1 && r.rows[0].datos.puntos[1] === 30.0);

// borrar los míos (la app lo hace cuando quitas los 8)
await db.query(`delete from public.guardados where tipo = 'puntos_dj' and id = 'yt:abc123'`);
r = await db.query(`select 1 from public.guardados where tipo = 'puntos_dj'`);
comprobar('puedo borrar los míos', r.rows.length === 0);

console.log(`puntos_dj.sql: ${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
