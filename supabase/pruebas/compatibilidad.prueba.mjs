// Pruebas de supabase/compatibilidad.sql (compatibilidad musical entre amigos y la huella musical)
// sobre PGlite.
//
//   node supabase/pruebas/compatibilidad.prueba.mjs
//
// Carga todo lo que va antes y ejecuta compatibilidad.sql DOS veces (se puede repetir sin romper).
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
  'chat_musical.sql', 'compatibilidad.sql', 'compatibilidad.sql']) {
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

// ana, beto: amigos · caro: pública, no amiga · dani: amiga que oculta sus estadísticas
// eva: amiga con bloqueo · menor: amigo menor de edad · nuevo: amigo sin nada escuchado
for (const u of ['ana', 'beto', 'caro', 'dani', 'eva', 'nuevo']) await nuevaPersona(u);
await nuevaPersona('menor', `((now() at time zone 'America/Lima')::date - interval '15 years')::date`);
await admin();
for (const u of ['beto', 'dani', 'eva', 'menor', 'nuevo']) await amistad('ana', u);
await q(`update perfiles set perfil_publico = true where usuario in ('ana', 'beto', 'caro')`);
await q(`update perfiles set mostrar_top = false where usuario = 'dani'`);
await q(`insert into bloqueos (quien, a) values ($1, $2)`, [personas.eva, personas.ana]);

// ================================================================ 1. la huella
console.log('Huella musical');
await admin();
comprobar('la tabla tiene seguridad por filas', (await uno(`select relrowsecurity from pg_class where relname = 'huella_musical'`)) === true);
comprobar('géneros escritos de mil formas', (await uno(`select array[genero_clave('Reguetón'), genero_clave('Hip hop'), genero_clave('ELECTRÓNICA'), genero_clave('k-pop'), genero_clave('Jazz'), genero_clave('xyz')]::text`))
  === '{urbano,hiphop,electronica,kpop,clasica,NULL}');
await como('ana');
comprobar('guardar mi huella', (await uno(`select poner_huella_musical(70, array['Rock', 'rock', 'Pop', 'raro', 'Salsa', 'Cumbia', 'Bachata', 'Baladas'])`)) === true);
await admin();
let fila = (await q(`select * from huella_musical where user_id = $1`, [personas.ana]))[0];
comprobar('géneros limpios, sin repetir, como mucho 5', JSON.stringify(fila.generos) === '["rock","pop","salsa","cumbia","bachata"]', JSON.stringify(fila.generos));
comprobar('energía guardada', fila.energia === 70);
await como('ana');
await q(`select poner_huella_musical(150, '{}')`);
await admin();
comprobar('una energía fuera de rango queda vacía', (await uno(`select energia from huella_musical where user_id = $1`, [personas.ana])) === null);
await como('ana');
await falla('nadie lee las huellas directo', () => q(`select * from huella_musical`), /permission|permiso/i);
await falla('nadie las escribe directo', () => q(`insert into huella_musical (user_id, energia) values (auth.uid(), 1)`), /permission|permiso/i);
await falla('demasiados géneros', () => q(`select poner_huella_musical(50, array_fill('rock'::text, array[30]))`), /demasiados/i);
await falla('lo interno no se llama desde la app', () => q(`select generos_de($1)`, [personas.beto]), /permission|permiso/i);
await anonimo();
await falla('sin sesión no se guarda', () => q(`select poner_huella_musical(10, '{}')`), /permission|permiso/i);

// ================================================================ 2. privacidad
console.log('Privacidad');
await como('ana');
let r = await compat('caro');
comprobar('con alguien que no es amigo (aunque público): no', r.permitido === false && r.motivo === 'solo_amigos', JSON.stringify(r));
r = await compat('dani');
comprobar('con estadísticas ocultas: no', r.permitido === false && r.motivo === 'ocultas');
r = await compat('eva');
comprobar('con bloqueo: no disponible', r.permitido === false && r.motivo === 'no_disponible');
r = await compat('ana');
comprobar('consigo mismo: no', r.permitido === false && r.motivo === 'no_disponible');
comprobar('sin permiso no sale nada', r.canciones.length === 0 && r.artistas_comunes.length === 0 && r.porcentaje === null);
await como('caro');
r = await compat('ana');
comprobar('tampoco al revés', r.permitido === false && r.motivo === 'solo_amigos');
await anonimo();
await falla('sin sesión no hay compatibilidad', () => q(`select compatibilidad_con($1)`, [personas.beto]), /permission|permiso/i);

// ================================================================ 3. sin datos
console.log('Sin datos');
await como('ana');
r = await compat('nuevo');
comprobar('amigo sin nada escuchado: permitido, sin porcentaje', r.permitido === true && r.porcentaje === null && r.partes.length === 0, JSON.stringify(r));

// ================================================================ 4. con datos
console.log('Con datos');
await admin();
// muy parecidos: ana y beto escuchan lo mismo
for (let n = 1; n <= 6; n++) { await escuchar('ana', n, 4); await escuchar('beto', n, 4); }
await escuchar('ana', 20, 3); await escuchar('beto', 30, 3);
await q(`update perfiles set generos = array['Rock', 'Reguetón'] where usuario = 'beto'`);
await como('beto');
await q(`select poner_huella_musical(65, array['pop'])`);
await como('ana');
await q(`select poner_huella_musical(70, array['Rock', 'Pop', 'Cumbia'])`);
r = await compat('beto');
comprobar('permitido con un amigo', r.permitido === true, JSON.stringify(r).slice(0, 300));
const partes = Object.fromEntries(r.partes.map((p) => [p.clave, p.valor]));
comprobar('trae las cuatro partes', ['artistas', 'canciones', 'generos', 'energia'].every((k) => typeof partes[k] === 'number'), JSON.stringify(r.partes));
comprobar('canciones muy parecidas: alto', partes.canciones >= 80, String(partes.canciones));
comprobar('géneros: 2 de 3 en común (rock, pop)', partes.generos === 67, String(partes.generos));
comprobar('energía 70 vs 65: 90', partes.energia === 90, String(partes.energia));
comprobar('el porcentaje es la media ponderada', r.porcentaje === Math.round((0.35 * partes.artistas + 0.35 * partes.canciones + 0.2 * partes.generos + 0.1 * partes.energia)),
  `${r.porcentaje} vs partes ${JSON.stringify(partes)}`);
comprobar('nivel según el porcentaje', typeof r.nivel === 'string');
comprobar('géneros en común, con su nombre', JSON.stringify(r.generos_comunes) === '["Pop","Rock"]', JSON.stringify(r.generos_comunes));
comprobar('artistas en común', r.artistas_comunes.length > 0 && r.artistas_comunes.length <= 5);
comprobar('cuántas canciones en común', r.canciones_comunes === 6, String(r.canciones_comunes));
comprobar('las canciones que aman los dos (5 como mucho, limpias)', r.canciones.length === 5 && !JSON.stringify(r.canciones).includes('"datos"'));
comprobar('energía de los dos', r.energia && r.energia.mia === 70 && r.energia.suya === 65);
comprobar('nada de lo de beto que ana no tenga', !JSON.stringify(r).includes(vid(30)));
// simétrico
await como('beto');
const r2 = await compat('ana');
comprobar('lo mismo visto desde el otro lado', r2.porcentaje === r.porcentaje, `${r2.porcentaje} vs ${r.porcentaje}`);

// sin energía de uno: la parte no cuenta y no se inventa
await admin();
await q(`update huella_musical set energia = null where user_id = $1`, [personas.beto]);
await como('ana');
r = await compat('beto');
comprobar('sin energía de uno: esa parte no cuenta', !r.partes.some((p) => p.clave === 'energia') && r.energia === null);

// gustos distintos: bajo
await admin();
for (let n = 100; n <= 105; n++) await escuchar('menor', n, 4, 'Otro ' + n);
await q(`update perfiles set generos = array['K-pop'] where usuario = 'menor'`);
await como('ana');
r = await compat('menor');
comprobar('con un amigo menor de edad también (son amigos)', r.permitido === true);
comprobar('gustos distintos: porcentaje bajo', r.porcentaje !== null && r.porcentaje < 20, String(r.porcentaje));
comprobar('nivel «opuestos»', r.nivel === 'opuestos');

// al dejar de ser amigos o al bloquear, se acaba
await admin();
await q(`delete from amistades where (de = $1 and para = $2) or (de = $2 and para = $1)`, [personas.ana, personas.menor]);
await como('ana');
comprobar('ya no son amigos: no', (await compat('menor')).motivo === 'solo_amigos');
await admin();
await q(`insert into bloqueos (quien, a) values ($1, $2)`, [personas.ana, personas.beto]);
await como('beto');
comprobar('con bloqueo (aunque sigan en la tabla de amistades): no', (await compat('ana')).motivo === 'no_disponible');

console.log(`\n${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
