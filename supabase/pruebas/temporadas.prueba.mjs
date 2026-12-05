// Pruebas de supabase/temporadas.sql (insignias y marcos de temporada) sobre PGlite.
//
//   node supabase/pruebas/temporadas.prueba.mjs
//
// Carga todo lo que va antes y ejecuta temporadas.sql DOS veces (se puede repetir sin romper).
// Las fechas se prueban con las funciones internas que llevan el día como parámetro.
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
  'logros.sql', 'cumpleanos.sql', 'perfil_publico_defecto.sql', 'perfil_social.sql', 'temporadas.sql', 'temporadas.sql']) {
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
// como esa persona pero con permisos de administrador (para las funciones con el día como parámetro)
async function comoAdmin(u) { await como(u); quienSoy = '*' + u; await db.exec('reset role'); }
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
  else if (quienSoy.startsWith('*')) await comoAdmin(quienSoy.slice(1));
  else await como(quienSoy);
}
async function falla(nombre, fn, patron) {
  try { await fn(); comprobar(nombre, false, 'no falló'); }
  catch (e) { comprobar(nombre, patron ? patron.test(String(e.message)) : true, String(e.message)); }
  await volver();
}
const amistad = (a, b) => q(`insert into amistades (de, para, estado, respondido) values ($1, $2, 'aceptada', now())`,
  [personas[a], personas[b]]);
const reclamar = (t, n, dia) => uno(`select temporada_reclamar_el($1, $2, $3::date)`, [t, n, dia]);
const elegir = (m, dia) => uno(`select temporada_elegir_marco_el($1, $2::date)`, [m, dia]);
const deEl = (u, dia) => uno(`select temporada_de_el($1, $2::date)`, [u, dia]);
const cancion = (id) => JSON.stringify({ video_id: id, titulo: 'Canción ' + id, artista: 'Artista', miniatura: '' });

const adulto = `'1990-05-05'::date`;
for (const [u, n] of [['ana', adulto], ['beto', adulto], ['caro', adulto], ['fan', adulto],
  ['menor', `((now() at time zone 'America/Lima')::date - interval '15 years')::date`]]) await nuevaPersona(u, n);
await admin();
for (const u of ['beto', 'menor']) await amistad('ana', u);
await como('caro');
await q(`update perfiles set perfil_publico = false where id = auth.uid()`);

// ================================================================ 1. el calendario
console.log('Calendario');
await admin();
const ed = (t, d) => uno(`select temporada_edicion($1, $2::date)`, [t, d]);
comprobar('Navidad: 1 de diciembre es la edición de ese año', (await ed('navidad', '2026-12-01')) === 2026);
comprobar('Navidad: 26 de diciembre todavía cuenta', (await ed('navidad', '2026-12-26')) === 2026);
comprobar('Navidad: 27 de diciembre ya no', (await ed('navidad', '2026-12-27')) === null);
comprobar('Navidad: 30 de noviembre todavía no', (await ed('navidad', '2026-11-30')) === null);
comprobar('Año Nuevo: 31 de diciembre es de ese año', (await ed('anio_nuevo', '2026-12-31')) === 2026);
comprobar('Año Nuevo: 1 de enero es de la edición del año anterior', (await ed('anio_nuevo', '2027-01-01')) === 2026);
comprobar('Año Nuevo: 2 de enero todavía cuenta', (await ed('anio_nuevo', '2027-01-02')) === 2026);
comprobar('Año Nuevo: 3 de enero ya no', (await ed('anio_nuevo', '2027-01-03')) === null);
comprobar('Verano: 3 de enero empieza', (await ed('verano', '2027-01-03')) === 2027);
comprobar('Verano: 21 de marzo ya terminó', (await ed('verano', '2027-03-21')) === null);
comprobar('San Valentín: el 14 de febrero', (await ed('san_valentin', '2027-02-14')) === 2027);
comprobar('Fiestas Patrias: el 28 de julio', (await ed('fiestas_patrias', '2027-07-28')) === 2027);
comprobar('Canción Criolla: el 1 de noviembre todavía', (await ed('cancion_criolla', '2026-11-01')) === 2026);
comprobar('Año Nuevo termina en enero del año siguiente', (await uno(`select temporada_hasta('anio_nuevo', 2026)::text`)) === '2027-01-02');
comprobar('Navidad termina el 26', (await uno(`select temporada_hasta('navidad', 2026)::text`)) === '2026-12-26');
let act = await uno(`select temporadas_activas_el('2026-10-31'::date)`);
comprobar('el 31 de octubre hay dos temporadas: Halloween y Canción Criolla',
  JSON.stringify(act) === '["halloween","cancion_criolla"]', JSON.stringify(act));
act = await uno(`select temporadas_activas_el('2027-02-14'::date)`);
comprobar('el 14 de febrero: verano y San Valentín', JSON.stringify(act) === '["verano","san_valentin"]', JSON.stringify(act));
act = await uno(`select temporadas_activas_el('2027-06-10'::date)`);
comprobar('en junio no hay ninguna', JSON.stringify(act) === '[]', JSON.stringify(act));
comprobar('una temporada que no existe no tiene edición', (await ed('carnaval', '2027-02-14')) === null);

// ================================================================ 2. ganar insignias
console.log('Insignias');
await comoAdmin('ana');
await falla('fuera de su temporada no se gana', () => reclamar('navidad', 10, '2026-06-01'), /no está activa/);
await falla('sin llegar a la meta no se gana', () => reclamar('navidad', 9, '2026-12-10'), /te falta/);
await falla('una temporada que no existe', () => reclamar('carnaval', 99, '2026-12-10'), /no existe/);
let r = await reclamar('navidad', 10, '2026-12-10');
comprobar('con la meta, dentro de la temporada, se gana', r.premios.length === 1 && r.premios[0].temporada === 'navidad'
  && r.premios[0].edicion === 2026, JSON.stringify(r));
r = await reclamar('navidad', 25, '2026-12-11');
comprobar('reclamar otra vez no la duplica', r.premios.length === 1);
r = await reclamar('anio_nuevo', 10, '2027-01-04');
comprobar('con 2 días de gracia todavía se gana (sin internet al final)', r.premios.some((x) => x.temporada === 'anio_nuevo' && x.edicion === 2026), JSON.stringify(r.premios));
await falla('con más de 2 días ya no', () => reclamar('anio_nuevo', 10, '2027-01-05'), /no está activa/);
r = await reclamar('navidad', 10, '2027-12-05');
comprobar('al año siguiente se gana otra (Navidad 2027, un recuerdo nuevo)', r.premios.filter((x) => x.temporada === 'navidad').length === 2);
comprobar('la respuesta trae lo activo y el día', JSON.stringify(r.activas) === '["navidad"]' && r.hoy === '2027-12-05', JSON.stringify(r));

// San Valentín: lo comprueba el servidor con el mural
await falla('San Valentín sin dedicar nada no se gana (aunque mande progreso)', () => reclamar('san_valentin', 99, '2027-02-14'), /Dedica una canción/);
await como('ana');
await q(`select dejar_en_mural('beto', $1::jsonb, 'para ti')`, [cancion('aaaaaaaaaaa')]);
await admin();
// la dedicatoria se hizo hoy: se mueve a una fecha de prueba (fuera de San Valentín primero)
await q(`update mural_perfil set creado = '2027-02-01 15:00:00+00' where autor = $1`, [personas.ana]);
await comoAdmin('ana');
await falla('una dedicatoria fuera de las fechas no cuenta', () => reclamar('san_valentin', 1, '2027-02-14'), /Dedica una canción/);
await admin();
// 15 de febrero 03:00 UTC = 14 de febrero 22:00 en Lima
await q(`update mural_perfil set creado = '2027-02-15 03:00:00+00' where autor = $1`, [personas.ana]);
await comoAdmin('ana');
r = await reclamar('san_valentin', 0, '2027-02-14');
comprobar('con una canción dedicada en San Valentín (hora de Lima) se gana', r.premios.some((x) => x.temporada === 'san_valentin'), JSON.stringify(r.premios));
await admin();
await q(`update mural_perfil set creado = '2027-02-16 04:00:00+00' where autor = $1`, [personas.ana]);
await comoAdmin('beto');
await falla('beto no dedicó nada: no la gana', () => reclamar('san_valentin', 1, '2027-02-14'), /Dedica una canción/);

// ================================================================ 3. el marco
console.log('Marcos');
await comoAdmin('beto');
await falla('sin la insignia no se pone el marco', () => elegir('navidad', '2026-12-10'), /Primero gana/);
await comoAdmin('ana');
await falla('fuera de la temporada no se pone', () => elegir('navidad', '2027-06-01'), /solo se puede poner durante su temporada/);
await falla('un marco que no existe', () => elegir('carnaval', '2026-12-10'), /no existe/);
r = await elegir('navidad', '2026-12-10');
comprobar('en su temporada, con la insignia, se pone', r.marco === 'navidad' && r.elegido === 'navidad', JSON.stringify(r));
r = await uno(`select temporada_mias_el('2026-12-27'::date)`);
comprobar('al terminar la temporada deja de verse solo', r.marco === null && r.elegido === 'navidad', JSON.stringify(r));
r = await uno(`select temporada_mias_el('2027-12-02'::date)`);
comprobar('y vuelve a verse en la misma fecha del año siguiente', r.marco === 'navidad');
r = await elegir(null, '2026-12-10');
comprobar('con null se quita', r.marco === null && r.elegido === null);
r = await elegir('navidad', '2026-12-10');

// lo que ven los demás
await comoAdmin('beto');
r = await deEl('ana', '2026-12-10');
comprobar('un amigo ve su marco de temporada', r && r.marco === 'navidad', JSON.stringify(r));
comprobar('y sus insignias', r.premios.length === 4, JSON.stringify(r.premios));
r = await deEl('ana', '2027-01-10');
comprobar('fuera de temporada ya no lleva el marco (pero conserva las insignias)', r.marco === null && r.premios.length === 4);
await comoAdmin('fan');
r = await deEl('ana', '2026-12-10');
comprobar('un desconocido ve lo de un perfil público adulto', r && r.marco === 'navidad');
r = await deEl('caro', '2026-12-10');
comprobar('un perfil privado sin amistad: nada', r === null);
r = await deEl('menor', '2026-12-10');
comprobar('un menor que no es su amigo: nada', r === null);
await comoAdmin('ana');
r = await deEl('menor', '2026-12-10');
comprobar('su amiga sí ve lo del menor', r && Array.isArray(r.premios));
await admin();
await q(`insert into bloqueos (quien, a) values ($1, $2)`, [personas.beto, personas.ana]);
await comoAdmin('ana');
r = await deEl('beto', '2026-12-10');
comprobar('con bloqueo no se ve nada', r === null);
await comoAdmin('beto');
r = await deEl('ana', '2026-12-10');
comprobar('ni al revés', r === null);
r = await deEl('nadie_existe', '2026-12-10');
comprobar('un usuario que no existe: nada', r === null);

// ================================================================ 4. permisos
console.log('Permisos');
await como('ana');
r = await uno(`select temporada_mias()`);
comprobar('temporada_mias funciona para la persona', r && Array.isArray(r.premios) && r.premios.length === 4);
r = await uno(`select temporada_de('fan')`);
comprobar('temporada_de funciona (hoy, en Lima)', r && Array.isArray(r.premios));
r = await uno(`select temporada_elegir_marco(null)`);
comprobar('temporada_elegir_marco(null) quita el marco', r && r.elegido === null);
await falla('reclamar hoy algo que no toca da un aviso claro o se gana', async () => {
  const hoyActiva = await uno(`select 'fiestas_patrias' = any(temporadas_activas_el(temporada_hoy()))`);
  if (hoyActiva) throw new Error('no está activa');   // hoy sí es Fiestas Patrias: la prueba no aplica
  await q(`select temporada_reclamar('fiestas_patrias', 10)`);
}, /no está activa/);
await falla('las tablas no se leen directamente', () => q(`select * from temporadas_premios`), /permission denied/i);
await falla('ni se escriben directamente', () => q(`insert into temporadas_premios (user_id, temporada, edicion) values (auth.uid(), 'navidad', 2026)`), /permission denied/i);
await falla('ni la elección', () => q(`update temporadas_eleccion set marco = 'navidad'`), /permission denied/i);
await falla('las funciones con el día como parámetro no se llaman desde la app', () => reclamar('navidad', 10, '2026-12-10'), /permission denied/i);
await falla('ni la de elegir', () => elegir('navidad', '2026-12-10'), /permission denied/i);
await falla('ni la de ver a otros', () => deEl('fan', '2026-12-10'), /permission denied/i);
await anonimo();
await falla('sin sesión no se reclama', () => q(`select temporada_reclamar('navidad', 10)`), /permission denied/i);
await falla('sin sesión no se mira', () => q(`select temporada_de('ana')`), /permission denied/i);

console.log(`\n${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
