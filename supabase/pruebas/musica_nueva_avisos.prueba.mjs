// Pruebas de supabase/musica_nueva_avisos.sql sobre PGlite: «Beto subió “Título”» al publicarse música en la
// Comunidad (novedades_dispositivo_v6), a quién llega, el agrupado, el tope diario, el resumen del día y los
// pings al instante.
//
//   node supabase/pruebas/musica_nueva_avisos.prueba.mjs
//
// Carga todo lo que va antes (también tono_donador.sql, que redefine la v5) y ejecuta el archivo nuevo DOS
// veces (se puede repetir sin romper). realtime.send se simula y anota cada ping.
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { createHash, randomUUID } from 'node:crypto';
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
  'logros.sql', 'cumpleanos.sql', 'perfil_publico_defecto.sql', 'perfil_social.sql', 'grupos.sql',
  'notificaciones_dispositivo.sql', 'notificaciones_v2.sql', 'historias.sql', 'likes_respuestas.sql',
  'mascotas_propias.sql', 'retos_dj.sql', 'etiquetas_y_respuestas.sql', 'moderadores_modulos.sql',
  'disenos_historias_notas.sql', 'seguidores.sql', 'juegos_musicales.sql', 'momento_caudal.sql',
  'novedades_v5.sql', 'donadores_beneficios.sql', 'tono_donador.sql',
  'musica_nueva_avisos.sql', 'musica_nueva_avisos.sql']) {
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
  await db.query(`update public.perfiles set fecha_nacimiento = ${nacimiento}, perfil_publico = true where id = $1`, [r.rows[0].id]);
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
async function comoAdmin(fn) { const yo = quienSoy; await admin(); const r = await fn(); quienSoy = yo; await volver(); return r; }
const temaDe = (token) => 'av-' + createHash('sha256').update('caudal-aviso:' + token.toLowerCase()).digest('hex');
const pings = (token) => comoAdmin(async () => Number(await uno(`select count(*) from realtime.enviados where tema = $1`, [temaDe(token)])));
const amistad = (a, b) => comoAdmin(() => q(`insert into amistades (de, para, estado, respondido) values ($1, $2, 'aceptada', now())`,
  [personas[a], personas[b]]));

// cada teléfono guarda sus cursores como FuenteSondeo.kt
const tokens = {};
const cursores = {};
async function novedades(u) {
  const yo = quienSoy;
  await anonimo();
  const r = await uno(`select novedades_dispositivo_v6($1::uuid, $2::jsonb)`, [tokens[u], JSON.stringify(cursores[u] || {})]);
  if (r && r.cursores) cursores[u] = r.cursores;
  quienSoy = yo; await volver();
  return r;
}
// subir una canción como lo hace la app (registrar_subida); devuelve su id
let n = 0;
async function subir(u, titulo) {
  const yo = quienSoy;
  await como(u);
  n++;
  const id = await uno(`select registrar_subida($1, 'Artista', '', 200, $2, $3, 1000)`,
    [titulo, `${personas[u]}/c${n}.mp3`, `${personas[u]}/c${n}.jpg`]);
  quienSoy = yo; await volver();
  return id;
}
async function resolver(id, aprobar) {
  const yo = quienSoy;
  await como('moder');
  await q(`select revision_resolver($1::uuid, $2, 'no')`, [id, aprobar]);
  quienSoy = yo; await volver();
}
const estado = (id) => comoAdmin(() => uno(`select estado from canciones_subidas where id = $1`, [id]));
const filasMusica = () => comoAdmin(async () => Number(await uno(`select count(*) from musica_nueva`)));
const quienes = (r) => r.musica.map((x) => x.usuario);

for (const u of ['beto', 'ana', 'caro', 'dani', 'malo', 'moder', 'eli', 'fer', 'gus', 'hugo', 'ivan']) await nuevaPersona(u);
await nuevaPersona('nene', menor);
await comoAdmin(() => q(`insert into moderadores (user_id, modulos) values ($1, array['revision'])`, [personas.moder]));
await amistad('beto', 'caro');
await amistad('beto', 'malo');
await amistad('nene', 'caro');
for (const u of ['beto', 'moder', 'eli', 'fer', 'gus', 'hugo', 'ivan']) { await como('ana'); await uno(`select seguir($1)`, [u]); }
// un seguimiento viejo de ana hacia la menor (no debería existir; aun así no le llega nada)
await comoAdmin(() => q(`insert into seguidores (quien, a) values ($1, $2) on conflict do nothing`, [personas.ana, personas.nene]));
// beto bloquea a malo (siguen siendo «amigos» en la tabla)
await comoAdmin(() => q(`insert into bloqueos (quien, a) values ($1, $2)`, [personas.beto, personas.malo]));
await comoAdmin(() => q(`update amistades set estado = 'aceptada' where (de = $1 and para = $2) or (de = $2 and para = $1)`, [personas.beto, personas.malo]));
for (const u of ['ana', 'beto', 'caro', 'dani', 'malo']) {
  await como(u);
  tokens[u] = randomUUID();
  await q(`select registrar_dispositivo_aviso($1::uuid)`, [tokens[u]]);
}
const todos = async () => Object.fromEntries(await Promise.all(Object.keys(tokens).map(async (u) => [u, await pings(tokens[u])])));
const difer = (a, b) => Object.fromEntries(Object.keys(a).map((k) => [k, b[k] - a[k]]));

// ================================================================ arranque
console.log('Arranque');
let r = await novedades('ana');
comprobar('la v6 responde lo de la v5 (seguidores, juegos, mensajes)',
  Array.isArray(r.seguidores) && r.juegos && Array.isArray(r.mensajes), JSON.stringify(r).slice(0, 200));
comprobar('y arranca su cursor de música', 'musica' in r.cursores && 'seguidores' in r.cursores, JSON.stringify(r.cursores));
comprobar('la primera vez no trae nada', Array.isArray(r.musica) && r.musica.length === 0 && r.musica_resumen === null);
for (const u of ['beto', 'caro', 'dani', 'malo']) await novedades(u);

// ================================================================ subir en espera no avisa; aprobar sí
console.log('Publicar');
let p0 = await todos();
const s1 = await subir('beto', 'Luna de miel');
comprobar('subida de alguien normal: queda en revisión', (await estado(s1)) === 'pendiente');
comprobar('en espera no hace ping a nadie', JSON.stringify(difer(p0, await todos())) === JSON.stringify({ ana: 0, beto: 0, caro: 0, dani: 0, malo: 0 }));
comprobar('ni cuenta como música nueva', (await filasMusica()) === 0);
r = await novedades('ana');
comprobar('ana no recibe nada mientras está en espera', r.musica.length === 0);
p0 = await todos();
await resolver(s1, true);
let d = difer(p0, await todos());
comprobar('al aprobarse: ping a su seguidora (ana) y a su amiga (caro), a nadie más',
  JSON.stringify(d) === JSON.stringify({ ana: 1, beto: 0, caro: 1, dani: 0, malo: 0 }), JSON.stringify(d));
r = await novedades('ana');
comprobar('«Beto subió “Luna de miel”» a quien lo sigue', r.musica.length === 1 && r.musica[0].usuario === 'beto'
  && r.musica[0].nombre === 'Beto' && r.musica[0].nuevas === 1 && r.musica[0].canciones[0].titulo === 'Luna de miel'
  && r.musica[0].canciones[0].id === s1, JSON.stringify(r.musica));
r = await novedades('caro');
comprobar('y a su amiga', quienes(r).join() === 'beto', JSON.stringify(r.musica));
r = await novedades('dani');
comprobar('a un desconocido no (sin nombre)', r.musica.length === 0);
r = await novedades('malo');
comprobar('a alguien con bloqueo no', r.musica.length === 0);
r = await novedades('beto');
comprobar('a quien la subió no', r.musica.length === 0);
r = await novedades('ana');
comprobar('no se repite', r.musica.length === 0);

// ================================================================ rechazar no avisa
const rechazada = await subir('beto', 'Borrador');
await resolver(rechazada, false);
r = await novedades('ana');
comprobar('una canción rechazada no avisa', r.musica.length === 0 && (await estado(rechazada)) === 'retirada');

// ================================================================ varias seguidas: un aviso agrupado, un solo ping
console.log('Agrupado');
p0 = await todos();
const s2 = await subir('beto', 'Segunda'); await resolver(s2, true);
const s3 = await subir('beto', 'Tercera'); await resolver(s3, true);
d = difer(p0, await todos());
comprobar('en una tanda (menos de 30 min) no se vuelve a despertar a nadie', d.ana === 0 && d.caro === 0, JSON.stringify(d));
r = await novedades('ana');
comprobar('«Beto subió 3 canciones nuevas»: una entrada con las nuevas y el total reciente',
  r.musica.length === 1 && r.musica[0].nuevas === 2 && r.musica[0].total === 3
  && r.musica[0].canciones.map((x) => x.titulo).join() === 'Tercera,Segunda', JSON.stringify(r.musica));

// ================================================================ reportada y vuelta a aprobar: no repite
console.log('Reportes');
for (const u of ['dani', 'caro', 'eli']) { await como(u); await q(`select reportar_subida($1::uuid, 'x')`, [s1]); }
comprobar('con 3 reportes pasa a revisión', (await estado(s1)) === 'revision');
r = await novedades('ana');
p0 = await todos();
await resolver(s1, true);
comprobar('al volver a aprobarla no hay ping', JSON.stringify(difer(p0, await todos())) === JSON.stringify({ ana: 0, beto: 0, caro: 0, dani: 0, malo: 0 }));
r = await novedades('ana');
comprobar('ni aviso: cada canción se recomienda una sola vez', r.musica.length === 0, JSON.stringify(r.musica));

// ================================================================ quien publica sin revisión
console.log('Sin revisión');
p0 = await todos();
const m1 = await subir('moder', 'Del equipo');
comprobar('un moderador publica directo', (await estado(m1)) === 'publicada');
d = difer(p0, await todos());
comprobar('y avisa al instante a quien lo sigue', d.ana === 1 && d.dani === 0, JSON.stringify(d));
r = await novedades('ana');
comprobar('«Moder subió “Del equipo”»', quienes(r).join() === 'moder', JSON.stringify(r.musica));

// ================================================================ tope diario: 5 personas distintas
console.log('Tope diario');
// ana ya recibió de beto y moder (2). Publican eli..hugo (4 más): solo caben 3.
const publicarDe = async (u, titulo) => comoAdmin(async () => {
  const id = await uno(`insert into canciones_subidas (user_id, titulo, ruta, portada, estado)
    values ($1::uuid, $2::text, $1::text || '/' || $2::text || '.mp3', $1::text || '/' || $2::text || '.jpg', 'publicada') returning id`, [personas[u], titulo]);
  return id;
});
for (const u of ['eli', 'fer', 'gus', 'hugo']) await publicarDe(u, 'Tema de ' + u);
r = await novedades('ana');
comprobar('con el tope de 5 personas al día, de 4 nuevas solo llegan 3 (las más recientes)',
  r.musica.length === 3 && quienes(r).join() === 'hugo,gus,fer', JSON.stringify(quienes(r)));
r = await novedades('ana');
comprobar('lo que pasó el tope no se guarda para después', r.musica.length === 0);
p0 = await todos();
await publicarDe('ivan', 'Tema de ivan');
comprobar('con el tope lleno no se despierta su teléfono', (await pings(tokens.ana)) === p0.ana);
r = await novedades('ana');
comprobar('ni le llega', r.musica.length === 0);
// más música de alguien que ya le recomendamos hoy: no gasta tope (y fuera de la tanda, despierta)
await comoAdmin(() => q(`update musica_nueva set publicada = now() - interval '2 hours' where de = $1`, [personas.beto]));
p0 = await todos();
const s4 = await subir('beto', 'Cuarta'); await resolver(s4, true);
comprobar('fuera de la tanda, otra de beto despierta a ana aunque esté en el tope', (await pings(tokens.ana)) === p0.ana + 1);
r = await novedades('ana');
comprobar('y le llega: beto ya contaba hoy', quienes(r).join() === 'beto' && r.musica[0].nuevas === 1, JSON.stringify(r.musica));

// ================================================================ menores
console.log('Menores');
await novedades('caro');
p0 = await todos();
await publicarDe('nene', 'Canción de nene');
d = difer(p0, await todos());
comprobar('una menor: ping solo a su amiga (caro), no a ana aunque la «siga»', d.caro === 1 && d.ana === 0, JSON.stringify(d));
r = await novedades('caro');
comprobar('caro recibe «Nene subió …»', quienes(r).join() === 'nene', JSON.stringify(r.musica));
r = await novedades('ana');
comprobar('ana no', r.musica.length === 0, JSON.stringify(r.musica));

// ================================================================ resumen del día para el resto
console.log('Resumen del día');
const tarde = await comoAdmin(() => uno(`select case when t >= now() then t else t + interval '1 day' end from
  (select ((now() at time zone 'America/Lima')::date + time '19:00') at time zone 'America/Lima' as t) x`));
const noche = await comoAdmin(() => uno(`select $1::timestamptz + interval '4 hours'`, [tarde]));
const diaTarde = await comoAdmin(() => uno(`select ($1::timestamptz at time zone 'America/Lima')::date::text`, [tarde]));
const musicaDe = (u, desde, ahora) => comoAdmin(() => uno(`select aviso_musica_nueva($1, $2::jsonb, $3::timestamptz)`,
  [personas[u], JSON.stringify(desde), ahora]));
const cur = cursores.dani;
let m = await musicaDe('dani', { musica: cur.musica }, tarde);
// beto 4 (Luna de miel, Segunda, Tercera, Cuarta), moder 1, eli..ivan 5 = 10 canciones de 7 personas; la menor no cuenta
comprobar('de 18:00 a 22:00: «10 canciones de 7 personas» (sin la menor)',
  m.musica_resumen && m.musica_resumen.canciones === 10 && m.musica_resumen.personas === 7, JSON.stringify(m.musica_resumen));
comprobar('y su cursor queda en el día', m.cursores.musica_resumen === diaTarde, JSON.stringify(m.cursores));
m = await musicaDe('dani', { musica: cur.musica, musica_resumen: diaTarde }, tarde);
comprobar('una sola vez al día', m.musica_resumen === null);
m = await musicaDe('dani', { musica: cur.musica }, noche);
comprobar('de noche no', m.musica_resumen === null);
m = await musicaDe('dani', {}, tarde);
comprobar('la primera vez tampoco', m.musica_resumen === null && m.musica.length === 0);
m = await musicaDe('ana', { musica: cursores.ana.musica }, tarde);
comprobar('a quien ya se le recomendó todo con nombre no se le repite en el resumen', m.musica_resumen === null,
  JSON.stringify(m.musica_resumen));
m = await musicaDe('caro', { musica: cursores.caro.musica }, tarde);
comprobar('el resumen no cuenta lo de sus amigos (ya avisado): 6 de 6', m.musica_resumen
  && m.musica_resumen.canciones === 6 && m.musica_resumen.personas === 6, JSON.stringify(m.musica_resumen));
m = await musicaDe('malo', { musica: cursores.malo.musica }, tarde);
comprobar('ni lo de alguien con bloqueo', m.musica_resumen && m.musica_resumen.canciones === 6, JSON.stringify(m.musica_resumen));

// ================================================================ lo que abre el aviso
console.log('Abrir el aviso');
await como('ana');
let filas = await q(`select * from musica_nueva_ver('', $1::uuid)`, [s1]);
comprobar('la canción recomendada', filas.length === 1 && filas[0].titulo === 'Luna de miel' && filas[0].usuario === 'beto');
filas = await q(`select * from musica_nueva_ver('@Beto', null)`);
comprobar('lo último de beto, lo más nuevo primero (sin la rechazada)',
  filas.map((x) => x.titulo).join() === 'Cuarta,Tercera,Segunda,Luna de miel', filas.map((x) => x.titulo).join());
const pend = await subir('beto', 'En espera');
filas = await q(`select * from musica_nueva_ver('', $1::uuid)`, [pend]);
comprobar('lo que está en espera no se ve', filas.length === 0);
await como('malo');
filas = await q(`select * from musica_nueva_ver('beto', null)`);
comprobar('con bloqueo no se ve nada', filas.length === 0);

// ================================================================ permisos y lo de antes
console.log('Permisos');
await admin();
comprobar('anon llama a la v6 (con el token)', (await uno(`select has_function_privilege('anon', 'public.novedades_dispositivo_v6(uuid, jsonb)', 'execute')`)) === true);
comprobar('anon no llama musica_nueva_ver', (await uno(`select has_function_privilege('anon', 'public.musica_nueva_ver(text, uuid)', 'execute')`)) === false);
for (const f of ['musica_nueva_tope()', 'musica_nueva_le_llega(uuid, uuid)', 'musica_nueva_sin_cupo(uuid, uuid, date)',
  'musica_nueva_trg()', 'aviso_musica_nueva(uuid, jsonb, timestamptz)']) {
  comprobar('nadie de fuera llama ' + f, (await uno(`select has_function_privilege('authenticated', 'public.${f}', 'execute')`)) === false);
}
for (const t of ['musica_nueva', 'musica_nueva_entregas']) {
  comprobar('nadie de fuera lee ' + t, (await uno(`select has_table_privilege('authenticated', 'public.${t}', 'select')`)) === false);
}
for (const v of ['novedades_dispositivo_v2', 'novedades_dispositivo_v3', 'novedades_dispositivo_v4', 'novedades_dispositivo_v5']) {
  comprobar(v + ' sigue igual (una sola)', Number(await uno(`select count(*) from pg_proc where proname = $1`, [v])) === 1);
}
comprobar('la v5 no trae música (las apps viejas no cambian)',
  !('musica' in (await uno(`select novedades_dispositivo_v5($1::uuid, '{}'::jsonb)`, [tokens.ana]))));
await anonimo();
comprobar('un token desconocido: null', (await uno(`select novedades_dispositivo_v6($1::uuid, '{}'::jsonb)`, [randomUUID()])) === null);

console.log(`\n${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
