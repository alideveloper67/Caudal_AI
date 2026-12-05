// Pruebas de supabase/chat_musical.sql («Escuchando ahora», «Lo que los dos aman» y la mezcla con
// alguien) sobre PGlite.
//
//   node supabase/pruebas/chat_musical.prueba.mjs
//
// Carga todo lo que va antes y ejecuta chat_musical.sql DOS veces (se puede repetir sin romper).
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
  'chat_musical.sql', 'chat_musical.sql']) {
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
const pista = (id, titulo = 'Canción ' + id, extra = {}) =>
  JSON.stringify({ video_id: id, clave: 'yt:' + id, titulo, artista: 'Artista ' + titulo, miniatura: 'https://i.ytimg.com/vi/' + id + '/hq.jpg', archivo: 'C:/secreto.mp3', ...extra });
const vid = (n) => ('v' + String(n).padStart(10, '0')).slice(0, 11);   // 11 caracteres válidos
const escuchar = (u, n, veces, dias = 1) => q(
  `insert into escuchas (user_id, clave, datos, fecha)
   select $1, 'yt:' || $2::text, jsonb_build_object('titulo', 'Tema ' || $2::text, 'artista', 'Grupo ' || $3::text, 'video_id', $2::text),
          now() - ($4::int || ' days')::interval from generate_series(1, $5::int)`,
  [personas[u], vid(n), String(n % 3), dias, veces]);
const megusta = (u, n) => q(`insert into me_gusta (user_id, clave, datos) values ($1, 'yt:' || $2::text,
  jsonb_build_object('titulo', 'Tema ' || $2::text, 'artistas', jsonb_build_array(jsonb_build_object('nombre', 'Grupo X'))))`,
  [personas[u], vid(n)]);

// ana y beto: amigos adultos · caro: adulta pública, no amiga · dani: adulta privada, no amiga
// menor: amigo de ana, menor de edad · eva: amiga de ana que la bloqueó después
const adulto = `'1990-05-05'::date`;
for (const [u, n] of [['ana', adulto], ['beto', adulto], ['caro', adulto], ['dani', adulto], ['eva', adulto],
  ['menor', `((now() at time zone 'America/Lima')::date - interval '15 years')::date`]]) await nuevaPersona(u, n);
await admin();
for (const u of ['beto', 'menor', 'eva']) await amistad('ana', u);
await q(`update perfiles set perfil_publico = true where usuario in ('ana', 'beto', 'caro')`);
await q(`update perfiles set perfil_publico = false where usuario = 'dani'`);

// ================================================================ 1. escuchando ahora
console.log('Escuchando ahora');
await admin();
comprobar('el ajuste viene activado', (await uno(`select mostrar_escuchando from perfiles where usuario = 'beto'`)) === true);
comprobar('la tabla tiene seguridad por filas',
  (await uno(`select relrowsecurity from pg_class where relname = 'escuchando_ahora'`)) === true);

await como('beto');
comprobar('mi ajuste: activado', (await uno(`select mi_ajuste_escuchando()`)) === true);
comprobar('poner lo que suena devuelve true', (await uno(`select poner_escuchando($1::jsonb, 'abc234')`, [pista('aaaaaaaaaaa', 'Coro')])) === true);
await falla('nadie lee la tabla directo', () => q(`select * from escuchando_ahora`), /permission|permiso/i);
await falla('nadie escribe la tabla directo', () => q(`insert into escuchando_ahora (user_id, pista) values (auth.uid(), '{}')`), /permission|permiso/i);

await como('ana');
let filas = await q(`select * from escuchando_amigos()`);
comprobar('ana (amiga) ve a beto', filas.length === 1 && filas[0].usuario === 'beto', JSON.stringify(filas));
const p0 = filas[0]?.pista || {};
comprobar('la canción llega limpia (sin rutas de archivos)', p0.titulo === 'Coro' && !('archivo' in p0) && p0.video_id === 'aaaaaaaaaaa',
  JSON.stringify(p0));
comprobar('la sala se guarda en mayúsculas', filas[0]?.sala === 'ABC234', filas[0]?.sala);

await como('caro');
comprobar('caro (no amiga, aunque pública) no ve nada', (await q(`select * from escuchando_amigos()`)).length === 0);
await anonimo();
await falla('sin sesión no se ve nada', () => q(`select * from escuchando_amigos()`), /permission|permiso/i);

// un archivo del teléfono no se muestra (es como no sonar nada)
await como('beto');
await q(`select poner_escuchando($1::jsonb)`, [JSON.stringify({ titulo: 'Mi audio', archivo: 'C:/x.mp3', clave: 'local:1' })]);
await como('ana');
comprobar('un archivo propio no aparece', (await q(`select * from escuchando_amigos()`)).length === 0);

// sala rara: se ignora; pista enorme: se recorta
await como('beto');
await q(`select poner_escuchando($1::jsonb, 'no-vale')`, [pista('bbbbbbbbbbb', 'x'.repeat(900))]);
await como('ana');
filas = await q(`select * from escuchando_amigos()`);
comprobar('sala inválida queda vacía', filas.length === 1 && filas[0].sala === null);
comprobar('el título se recorta a 150', filas[0]?.pista?.titulo?.length === 150);

// caduca a los 10 minutos sin actualizar
await admin();
await q(`update escuchando_ahora set actualizado = now() - interval '11 minutes' where user_id = $1`, [personas.beto]);
await como('ana');
comprobar('caduca a los 10 minutos', (await q(`select * from escuchando_amigos()`)).length === 0);
await como('beto');
await q(`select poner_escuchando($1::jsonb)`, [pista('ccccccccccc', 'Otra')]);
await como('ana');
comprobar('al volver a subirla aparece otra vez', (await q(`select * from escuchando_amigos()`)).length === 1);

// el ajuste apagado: no se guarda y se borra lo que hubiera
await como('beto');
comprobar('apagar el ajuste devuelve false', (await uno(`select ajustar_escuchando(false)`)) === false);
comprobar('mi ajuste: apagado', (await uno(`select mi_ajuste_escuchando()`)) === false);
await como('ana');
comprobar('apagarlo borra lo que había', (await q(`select * from escuchando_amigos()`)).length === 0);
await como('beto');
comprobar('con el ajuste apagado, poner devuelve false', (await uno(`select poner_escuchando($1::jsonb)`, [pista('ddddddddddd')])) === false);
await admin();
comprobar('y no queda nada guardado', Number(await uno(`select count(*) from escuchando_ahora where user_id = $1`, [personas.beto])) === 0);
await como('beto');
await q(`select ajustar_escuchando(true)`);
await q(`select poner_escuchando($1::jsonb)`, [pista('ddddddddddd')]);
await como('ana');
comprobar('al encenderlo de nuevo se ve', (await q(`select * from escuchando_amigos()`)).length === 1);

// quitar
await como('beto');
await q(`select quitar_escuchando()`);
await como('ana');
comprobar('quitar lo deja de mostrar', (await q(`select * from escuchando_amigos()`)).length === 0);

// menor: lo ven sus amigos; los que no son amigos, no
await como('menor');
await q(`select poner_escuchando($1::jsonb)`, [pista('eeeeeeeeeee')]);
await como('ana');
comprobar('ana (amiga) ve al menor', (await q(`select usuario from escuchando_amigos()`)).some((f) => f.usuario === 'menor'));
await como('caro');
comprobar('caro no ve al menor', (await q(`select * from escuchando_amigos()`)).length === 0);

// bloqueo: eva era amiga de ana; ana la bloquea (bloquear() borra la amistad) y además se prueba un
// bloqueo con la amistad aún en la tabla
await como('eva');
await q(`select poner_escuchando($1::jsonb)`, [pista('fffffffffff')]);
await como('ana');
comprobar('antes del bloqueo, ana ve a eva', (await q(`select usuario from escuchando_amigos()`)).some((f) => f.usuario === 'eva'));
await admin();
await q(`insert into bloqueos (quien, a) values ($1, $2)`, [personas.eva, personas.ana]);
await como('ana');
comprobar('con un bloqueo, ana ya no ve a eva', !(await q(`select usuario from escuchando_amigos()`)).some((f) => f.usuario === 'eva'));
await admin();
await q(`delete from bloqueos where quien = $1`, [personas.eva]);

// ================================================================ 2. lo que los dos aman
console.log('Lo que los dos aman');
await admin();
// comunes de ana y beto: 1..7 (más de 5) con distinta fuerza; 8 solo una escucha de beto (no basta);
// 20..29 solo de ana; 30..39 solo de beto
for (let n = 1; n <= 7; n++) { await escuchar('ana', n, 2 + n); await escuchar('beto', n, 2 + n); }
await escuchar('ana', 8, 5); await escuchar('beto', 8, 1);
for (let n = 20; n < 30; n++) await escuchar('ana', n, 3);
for (let n = 30; n < 40; n++) await escuchar('beto', n, 3);
await megusta('ana', 50); await megusta('beto', 50);           // un me gusta de cada uno vale
await escuchar('beto', 60, 4, 200);                            // de hace más de 120 días: no cuenta
await escuchar('ana', 60, 4);
// caro (pública, no amiga) y dani (privada, no amiga) comparten canciones con ana
for (let n = 1; n <= 3; n++) { await escuchar('caro', n, 3); await escuchar('dani', n, 3); }
await escuchar('caro', 70, 6); await escuchar('caro', 71, 4, 45);

await como('ana');
let r = await uno(`select lo_que_los_dos_aman($1)`, [personas.beto]);
comprobar('con beto: permitido', r.permitido === true, JSON.stringify(r));
comprobar('como mucho 5', r.canciones.length === 5, String(r.canciones.length));
const ids = r.canciones.map((c) => c.video_id);
comprobar('primero lo que más quieren los dos', JSON.stringify(ids) === JSON.stringify([7, 6, 5, 4, 3].map(vid)),
  JSON.stringify(ids));
comprobar('solo coincidencias (nada solo de beto)', ids.every((v) => ![30, 31, 32, 33, 34, 35, 36, 37, 38, 39].map(vid).includes(v)));
comprobar('una sola escucha de uno no basta', !ids.includes(vid(8)));
comprobar('lo de hace más de 120 días no cuenta', !ids.includes(vid(60)));
comprobar('cada canción solo con lo sencillo',
  r.canciones.every((c) => JSON.stringify(Object.keys(c).sort()) === '["artista","clave","duracion","miniatura","titulo","video_id"]'),
  JSON.stringify(r.canciones[0]));
r = await uno(`select lo_que_los_dos_aman($1, 50)`, [personas.beto]);
comprobar('el límite nunca pasa de 5', r.canciones.length === 5);
r = await uno(`select lo_que_los_dos_aman($1, 2)`, [personas.beto]);
comprobar('se puede pedir menos', r.canciones.length === 2);
// el me gusta de los dos también cuenta: con pocas escuchas, aparece
await admin();
await q(`delete from escuchas where user_id in ($1, $2) and clave in (select 'yt:' || x from unnest($3::text[]) x)`,
  [personas.ana, personas.beto, [1, 2, 3, 4, 5, 6].map(vid)]);
await como('ana');
r = await uno(`select lo_que_los_dos_aman($1)`, [personas.beto]);
comprobar('un me gusta de cada uno cuenta como amor', r.canciones.some((c) => c.video_id === vid(50)), JSON.stringify(r.canciones.map((c) => c.video_id)));

await admin();
for (let n = 1; n <= 3; n++) await escuchar('ana', n, 3);
await como('ana');
r = await uno(`select lo_que_los_dos_aman($1)`, [personas.caro]);
comprobar('con caro (pública, adulta): permitido, con lo que comparten', r.permitido === true && r.canciones.length === 3 && r.canciones.every((c) => [1, 2, 3].map(vid).includes(c.video_id)),
  JSON.stringify(r));
r = await uno(`select lo_que_los_dos_aman($1)`, [personas.dani]);
comprobar('con dani (privada, no amiga): no', r.permitido === false && r.motivo === 'privado' && r.canciones.length === 0, JSON.stringify(r));
r = await uno(`select lo_que_los_dos_aman($1)`, [personas.ana]);
comprobar('consigo mismo: no', r.permitido === false);

// estadísticas ocultas
await admin();
await q(`update perfiles set mostrar_top = false where usuario = 'beto'`);
await como('ana');
r = await uno(`select lo_que_los_dos_aman($1)`, [personas.beto]);
comprobar('beto ocultó sus estadísticas: no', r.permitido === false && r.motivo === 'ocultas', JSON.stringify(r));
r = await uno(`select mezcla_con($1)`, [personas.beto]);
comprobar('y tampoco hay mezcla', r.permitido === false && r.motivo === 'ocultas' && r.suyas.length === 0);
await admin();
await q(`update perfiles set mostrar_top = true where usuario = 'beto'`);

// bloqueo
await admin();
await q(`insert into bloqueos (quien, a) values ($1, $2)`, [personas.caro, personas.ana]);
await como('ana');
await admin();
for (let n = 1; n <= 3; n++) await escuchar('ana', n, 3);
await como('ana');
r = await uno(`select lo_que_los_dos_aman($1)`, [personas.caro]);
comprobar('con un bloqueo: no disponible', r.permitido === false && r.motivo === 'no_disponible');
await admin();
await q(`delete from bloqueos where quien = $1`, [personas.caro]);
await anonimo();
await falla('sin sesión no se cruza nada', () => q(`select lo_que_los_dos_aman($1)`, [personas.beto]), /permission|permiso/i);
await como('ana');
await falla('la función interna no se llama desde la app', () => q(`select * from aprecio_canciones($1, $2)`, [personas.ana, personas.beto]),
  /permission|permiso/i);

// ================================================================ 3. la mezcla
console.log('Mezcla');
await como('ana');
// vuelven las comunes para la mezcla
await admin();
for (let n = 1; n <= 3; n++) { await escuchar('ana', n, 3); await escuchar('beto', n, 3); }
await como('ana');
r = await uno(`select mezcla_con($1)`, [personas.beto]);
comprobar('mezcla con un amigo: permitida', r.permitido === true, JSON.stringify(r).slice(0, 300));
comprobar('trae lo común', r.comunes.length >= 3 && r.comunes.length <= 15, String(r.comunes.length));
comprobar('trae lo mío (sin lo común)', r.mias.length > 0 && r.mias.every((c) => !r.comunes.some((x) => x.video_id === c.video_id)));
comprobar('trae lo suyo (25 como mucho, sin lo común)', r.suyas.length > 0 && r.suyas.length <= 25
  && r.suyas.every((c) => !r.comunes.some((x) => x.video_id === c.video_id)));
comprobar('trae la afinidad', typeof r.afinidad === 'number');
comprobar('nada de rutas en la mezcla', !JSON.stringify(r).includes('secreto'));

r = await uno(`select mezcla_con($1)`, [personas.caro]);
comprobar('con caro (pública, no amiga): permitida', r.permitido === true);
comprobar('de caro solo su top del mes (5 como mucho)', r.suyas.length <= 5 && r.suyas.some((c) => c.video_id === vid(70)),
  JSON.stringify(r.suyas.map((c) => c.video_id)));
comprobar('de caro nada de hace más de 30 días', !r.suyas.some((c) => c.video_id === vid(71)));
r = await uno(`select mezcla_con($1)`, [personas.dani]);
comprobar('con dani (privada): no', r.permitido === false && r.motivo === 'privado' && r.comunes.length === 0);

console.log(`\n${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
