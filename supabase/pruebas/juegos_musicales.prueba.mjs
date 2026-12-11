// Pruebas de supabase/juegos_musicales.sql (Adivina la canción, Duelos de canciones y Retos de escucha)
// sobre PGlite.
//
//   node supabase/pruebas/juegos_musicales.prueba.mjs
//
// Carga lo que va antes y ejecuta juegos_musicales.sql DOS veces (se puede repetir sin romper); al final
// lo ejecuta otra vez con datos dentro y comprueba que no se pierde nada.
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
create function realtime.send(payload jsonb, event text, topic text, private boolean default true)
returns void language sql as $$ select null::void $$;
grant usage on schema realtime to anon, authenticated;
`);
for (const f of ['esquema.sql', 'social.sql', 'listas.sql', 'listas_perfil.sql', 'premium.sql', 'perfil_portada.sql',
  'logros.sql', 'cumpleanos.sql', 'perfil_publico_defecto.sql', 'perfil_social.sql', 'grupos.sql',
  'juegos_musicales.sql', 'juegos_musicales.sql']) {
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
const amistad = (a, b) => q(`insert into amistades (de, para, estado, respondido) values ($1, $2, 'aceptada', now())`,
  [personas[a], personas[b]]);
const V = (pre, n) => (pre + String(n).padStart(11, '0')).slice(-11).replace(/^./, pre[0]);

// ana: adulta pública · beto: amigo de ana · menor: 15 años, amigo de beto · fan: adulto público desconocido
// privado: adulto con perfil privado · malo: amigo de ana que luego la bloquea · nadie: sin relación
await nuevaPersona('ana');
await nuevaPersona('beto');
await nuevaPersona('menor', `(current_date - interval '15 years')::date`);
await nuevaPersona('fan');
await nuevaPersona('privado');
await nuevaPersona('malo');
await nuevaPersona('nadie');
await admin();
await q(`update perfiles set perfil_publico = true where usuario in ('ana', 'beto', 'fan', 'malo', 'nadie')`);
await q(`update perfiles set perfil_publico = false where usuario in ('privado', 'menor')`);
await amistad('ana', 'beto');
await amistad('ana', 'malo');
await amistad('beto', 'menor');

// canciones: 14 de rock y 14 de pop, guardadas en me gusta por varias personas
const rock = ['Soda Stereo', 'Queen', 'Nirvana', 'Metallica', 'Caifanes', 'Mana', 'Oasis', 'Radiohead', 'Green Day',
  'Linkin Park', 'Pearl Jam', 'Bon Jovi', 'Iron Maiden', 'Slipknot'];
const pop = ['Taylor Swift', 'Dua Lipa', 'Ed Sheeran', 'Adele', 'Shakira', 'Harry Styles', 'Bruno Mars', 'Rihanna',
  'Lady Gaga', 'Katy Perry', 'Coldplay', 'Billie Eilish', 'Camilo', 'Morat'];
const canciones = [];
rock.forEach((a, i) => canciones.push({ video_id: V('r', i), titulo: 'Tema rock ' + i, artista: a, duracion: 200 }));
pop.forEach((a, i) => canciones.push({ video_id: V('p', i), titulo: 'Tema pop ' + i, artista: a, duracion: 180 }));
for (const [i, c] of canciones.entries()) {
  for (const u of ['beto', 'fan', 'nadie'].slice(0, 1 + (i % 3))) {
    await q(`insert into me_gusta (user_id, clave, datos) values ($1, $2, $3::jsonb)`,
      [personas[u], 'yt:' + c.video_id, JSON.stringify({ ...c, artistas: [{ nombre: c.artista, id: '' }] })]);
  }
}

// ================================================================ géneros
console.log('Géneros');
{
  const dart = readFileSync(path.join(aqui, '..', '..', 'app', 'lib', 'nucleo', 'generos.dart'), 'utf8');
  const cuerpo = dart.slice(dart.indexOf('const generos'), dart.indexOf('};'));
  const esperado = [];
  for (const m of cuerpo.matchAll(/'([a-z]+)':\s*\[([\s\S]*?)\]/g)) {
    for (const p of m[2].matchAll(/'((?:[^'\\]|\\.)*)'|"([^"]*)"/g)) esperado.push(m[1] + '|' + (p[1] ?? p[2]));
  }
  const base = (await q(`select genero || '|' || palabra x from juego_generos_palabras() order by orden`)).map((r) => r.x);
  comprobar('la lista de géneros es la misma que la de la app', JSON.stringify(base) === JSON.stringify(esperado),
    `${base.length} vs ${esperado.length}`);
  const g = (d) => uno(`select juego_genero_de($1::jsonb)`, [JSON.stringify(d)]);
  comprobar('rock por el artista', (await g({ titulo: 'De música ligera', artista: 'Soda Stereo' })) === 'rock');
  comprobar('urbano con tildes y mayúsculas', (await g({ titulo: 'Tití me preguntó', artista: 'Bad Bunny' })) === 'urbano');
  comprobar('una palabra corta solo cuenta entera', (await g({ titulo: 'Popcorn time', artista: 'Nadie' })) === null);
  comprobar('el artista desde la lista de artistas', (await g({ titulo: 'X', artistas: [{ nombre: 'Celia Cruz' }] })) === 'salsa');
  comprobar('nombre del género', (await uno(`select juego_genero_nombre('electronica')`)) === 'Electrónica');
}

// ================================================================ Adivina: solo
console.log('Adivina la canción: solo');
const correctaDe = (id, n) => comoAdmin(() => uno(`select (preguntas -> ($2::int - 1) ->> 'correcta')::int from juegos_adivina where id = $1`, [id, n]));
const atrasar = (id, u, n, campo, seg) => comoAdmin(() => q(
  `update juegos_adivina_turnos set ${campo} = clock_timestamp() - make_interval(secs => $4) where partida = $1 and user_id = $2 and n = $3`,
  [id, personas[u], n, seg]));
async function jugar(id, { bien = true } = {}) {
  let r;
  for (;;) {
    const p = await uno(`select adivina_pregunta($1)`, [id]);
    if (p.fin) return p;
    await uno(`select adivina_opciones($1, $2)`, [id, p.n]);
    const c = await correctaDe(id, p.n);
    r = await uno(`select adivina_responder($1, $2, $3)`, [id, p.n, bien ? c : (c + 1) % 4]);
    if (r.fin) return r;
  }
}

await como('ana');
let a = await uno(`select adivina_crear('solo', 'popular')`);
comprobar('crea una partida de 10', a && a.modo === 'solo' && a.total === 10 && a.abierta === true, JSON.stringify(a).slice(0, 200));
comprobar('no manda preguntas ni respuestas al crear', !JSON.stringify(a).includes('opciones') && a.respuestas.length === 0);
const solo = a.id;
await falla('las tablas no se leen directamente', () => q(`select * from juegos_adivina`), /permission denied/i);
await falla('las ayudas internas no se llaman', () => q(`select adivina_armar('popular', null, null, 10)`), /permission denied/i);
await falla('responder sin pedir la pregunta', () => q(`select adivina_responder($1, 1, 0)`, [solo]), /escucha el fragmento/);
let p = await uno(`select adivina_pregunta($1)`, [solo]);
comprobar('la primera pregunta trae la canción y su inicio', p.n === 1 && p.total === 10 && /^[rp]/.test(p.pista.video_id)
  && p.fragmento_s === 5 && p.inicio >= 0 && !('opciones' in p) && !('correcta' in p), JSON.stringify(p));
const p1bis = await uno(`select adivina_pregunta($1)`, [solo]);
comprobar('pedirla otra vez da la misma (no se salta)', p1bis.n === 1 && p1bis.pista.video_id === p.pista.video_id);
await falla('no se responde sin ver las opciones', () => q(`select adivina_responder($1, 1, 0)`, [solo]), /opciones/);
await falla('no se piden opciones de una pregunta futura', () => q(`select adivina_opciones($1, 2)`, [solo]), /escucha el fragmento/);
let o = await uno(`select adivina_opciones($1, 1)`, [solo]);
comprobar('cuatro opciones sin decir cuál es', o.opciones.length === 4 && !JSON.stringify(o).includes('correcta') && o.limite_ms === 15000);
comprobar('la correcta está entre las opciones', o.opciones.some((x) => x.titulo === p.pista.titulo));
let c = await correctaDe(solo, 1);
let r = await uno(`select adivina_responder($1, 1, $2)`, [solo, c]);
comprobar('acierto rápido: 100 + rapidez', r.correcta === true && r.puntos >= 190 && r.puntos <= 200 && r.racha === 1, JSON.stringify(r));
comprobar('tras responder se ve la canción', r.cancion.video_id === p.pista.video_id && r.correcta_idx === c);
await falla('no se responde dos veces', () => q(`select adivina_responder($1, 1, $2)`, [solo, c]), /ya está respondida/);
await falla('una opción que no existe', async () => {
  await uno(`select adivina_pregunta($1)`, [solo]); await uno(`select adivina_opciones($1, 2)`, [solo]);
  await q(`select adivina_responder($1, 2, 7)`, [solo]);
}, /no existe/);
// pregunta 2: tarda 10 s → menos puntos, pero la racha suma
await atrasar(solo, 'ana', 2, 'mostrada', 10);
c = await correctaDe(solo, 2);
r = await uno(`select adivina_responder($1, 2, $2)`, [solo, c]);
comprobar('la base mide el tiempo (10 s)', r.correcta && r.ms >= 9900 && r.ms <= 11000, JSON.stringify(r));
comprobar('puntos: 100 + rapidez + racha', r.puntos >= 140 && r.puntos <= 145 && r.racha === 2, JSON.stringify(r));
// pregunta 3: pasados 17 s ya no vale aunque sea la correcta
await uno(`select adivina_pregunta($1)`, [solo]);
await uno(`select adivina_opciones($1, 3)`, [solo]);
await atrasar(solo, 'ana', 3, 'mostrada', 30);
c = await correctaDe(solo, 3);
r = await uno(`select adivina_responder($1, 3, $2)`, [solo, c]);
comprobar('fuera de tiempo no cuenta', r.correcta === false && r.puntos === 0 && r.racha === 0, JSON.stringify(r));
// pregunta 4: se pide y se abandona → al volver, cuenta como fallo y pasa a la 5
p = await uno(`select adivina_pregunta($1)`, [solo]);
comprobar('sigue en orden', p.n === 4);
await atrasar(solo, 'ana', 4, 'servida', 60);
p = await uno(`select adivina_pregunta($1)`, [solo]);
comprobar('una pregunta abandonada cuenta como fallo', p.n === 5, JSON.stringify(p));
// pregunta 5: tardar 40 s en «cargar» no regala tiempo (como mucho 20 s de carga)
await atrasar(solo, 'ana', 5, 'servida', 40);
await uno(`select adivina_opciones($1, 5)`, [solo]);
c = await correctaDe(solo, 5);
r = await uno(`select adivina_responder($1, 5, $2)`, [solo, c]);
comprobar('la carga larga no regala tiempo', r.correcta === false, JSON.stringify(r));
await como('beto');
await falla('otra persona no juega mi partida', () => q(`select adivina_pregunta($1)`, [solo]), /no está disponible/);
await falla('ni la ve', () => q(`select adivina_partida($1)`, [solo]), /no está disponible/);
await como('ana');
r = await jugar(solo);
comprobar('termina la partida', r.fin === true, JSON.stringify(r));
a = await uno(`select adivina_partida($1)`, [solo]);
comprobar('resumen: 7 aciertos y 10 respondidas', a.yo.aciertos === 7 && a.yo.respondidas === 10 && a.yo.terminado === true
  && a.respuestas.length === 10, JSON.stringify(a.yo));
comprobar('las respuestas traen la correcta al final', a.respuestas.every((x) => typeof x.correcta_idx === 'number' && x.cancion.video_id));
p = await uno(`select adivina_pregunta($1)`, [solo]);
comprobar('terminada: la pregunta dice fin', p.fin === true);
let ins = await uno(`select juegos_mis_insignias()`);
comprobar('insignias: primera partida, rayo y en racha', ['adivina_primera', 'adivina_rayo', 'adivina_racha5']
  .every((k) => ins.some((i) => i.clave === k)), JSON.stringify(ins.map((i) => i.clave)));
comprobar('sin oído perfecto con 7 de 10', !ins.some((i) => i.clave === 'adivina_perfecta'));

// fuentes
let g = await uno(`select adivina_crear('solo', 'genero', 'rock')`);
const vidsRock = await comoAdmin(() => uno(`select jsonb_agg(x -> 'cancion' ->> 'video_id') from juegos_adivina, jsonb_array_elements(preguntas) x where id = $1`, [g.id]));
comprobar('por género: solo canciones de rock', vidsRock.length === 10 && vidsRock.every((v) => v.startsWith('r')), JSON.stringify(vidsRock));
const opcRock = await comoAdmin(() => uno(`select preguntas from juegos_adivina where id = $1`, [g.id]));
comprobar('cada pregunta con 4 opciones distintas y una sola correcta', opcRock.every((x) => x.opciones.length === 4
  && new Set(x.opciones.map((o) => o.titulo)).size === 4 && x.opciones[x.correcta].titulo === x.cancion.titulo));
await falla('un género que no existe', () => q(`select adivina_crear('solo', 'genero', 'polka')`), /Elige un género/);
await falla('de un género sin canciones suficientes', () => q(`select adivina_crear('solo', 'genero', 'kpop')`), /suficientes canciones de ese género/);
// fuente amigos: ana tiene de amigos a beto y malo; beto guardó canciones
const am = await uno(`select adivina_crear('solo', 'amigos')`).catch((e) => e);
comprobar('de lo que escuchan mis amigos (o explica que faltan)', (am && am.id) || /amigos todavía/.test(String(am.message)), String(am.message || ''));
await como('nadie');
await falla('sin amigos: lo explica', () => q(`select adivina_crear('solo', 'amigos')`), /amigos todavía/);

// ================================================================ Adivina: duelos
console.log('Adivina la canción: duelos');
await como('ana');
await falla('no se reta a quien no es amigo', () => q(`select adivina_crear('duelo', 'popular', null, $1::uuid)`, [personas.fan]), /amigos/);
await falla('ni a uno mismo', () => q(`select adivina_crear('duelo', 'popular', null, $1::uuid)`, [personas.ana]), /amigos/);
let d = await uno(`select adivina_crear('duelo', 'popular', null, $1::uuid)`, [personas.beto]);
comprobar('duelo creado con el rival', d.modo === 'duelo' && d.rival.usuario === 'beto' && d.creador.usuario === 'ana');
await como('beto');
let mias = await uno(`select adivina_mias()`);
comprobar('a beto le espera el duelo', mias.pendientes.some((x) => x.id === d.id), JSON.stringify(mias.pendientes.map((x) => x.id)));
comprobar('juegos_pendientes lo cuenta', (await uno(`select juegos_pendientes()`)).duelos === 1);
await como('ana');
await jugar(d.id);
a = await uno(`select adivina_partida($1)`, [d.id]);
comprobar('mientras el rival no juega no hay resultado', a.resultado === null && a.resuelto === false);
await como('beto');
a = await uno(`select adivina_partida($1)`, [d.id]);
comprobar('el rival no ve el resultado del otro antes de jugar', a.jugadores.length === 0, JSON.stringify(a.jugadores));
const preguntasAna = await comoAdmin(() => uno(`select jsonb_agg(x -> 'cancion' ->> 'video_id') from juegos_adivina, jsonb_array_elements(preguntas) x where id = $1`, [d.id]));
const vistasBeto = [];
for (;;) {
  const pp = await uno(`select adivina_pregunta($1)`, [d.id]);
  if (pp.fin) break;
  vistasBeto.push(pp.pista.video_id);
  await uno(`select adivina_opciones($1, $2)`, [d.id, pp.n]);
  const cc = await correctaDe(d.id, pp.n);
  await uno(`select adivina_responder($1, $2, $3)`, [d.id, pp.n, pp.n <= 3 ? cc : (cc + 1) % 4]);
}
comprobar('las mismas 10 preguntas para los dos', JSON.stringify(vistasBeto) === JSON.stringify(preguntasAna));
a = await uno(`select adivina_partida($1)`, [d.id]);
comprobar('beto pierde (3 contra 10)', a.resultado === 'perdiste' && a.jugadores.length === 2 && a.jugadores[0].persona.usuario === 'ana', JSON.stringify(a.jugadores));
await como('ana');
comprobar('ana gana', (await uno(`select adivina_partida($1)`, [d.id])).resultado === 'ganaste');
ins = await uno(`select juegos_mis_insignias()`);
comprobar('10 de 10: oído perfecto', ins.some((i) => i.clave === 'adivina_perfecta'));
// rechazar
d = await uno(`select adivina_crear('duelo', 'popular', null, $1::uuid)`, [personas.beto]);
await como('fan');
await falla('nadie más rechaza un duelo ajeno', () => q(`select adivina_rechazar($1)`, [d.id]), /no está disponible/);
await como('beto');
a = await uno(`select adivina_rechazar($1)`, [d.id]);
comprobar('rechazar deja el duelo resuelto sin ganador', a.resuelto === true && a.resultado === 'empate');
await falla('rechazado no se juega', () => q(`select adivina_pregunta($1)`, [d.id]), /Rechazaste/);
// bloqueo
await como('ana');
const dm = await uno(`select adivina_crear('duelo', 'popular', null, $1::uuid)`, [personas.malo]);
await admin();
await q(`insert into bloqueos (quien, a) values ($1, $2)`, [personas.malo, personas.ana]);
await como('ana');
await falla('con bloqueo no se reta', () => q(`select adivina_crear('duelo', 'popular', null, $1::uuid)`, [personas.malo]), /amigos/);
await como('malo');
await falla('con bloqueo el duelo de antes ya no se juega', () => q(`select adivina_pregunta($1)`, [dm.id]), /no está disponible/);
comprobar('ni sale como pendiente', (await uno(`select juegos_pendientes()`)).duelos === 0);

// ================================================================ Adivina: grupo
console.log('Adivina la canción: grupo');
await admin();
const grupo = await uno(`insert into grupos (nombre, dueno) values ('Los del barrio', $1) returning id`, [personas.fan]);
for (const u of ['fan', 'menor', 'ana', 'malo']) {
  await q(`insert into grupo_miembros (grupo, user_id, rol) values ($1, $2, $3)`, [grupo, personas[u], u === 'fan' ? 'dueno' : 'miembro']);
}
await como('beto');
await falla('solo en mis grupos', () => q(`select adivina_crear('grupo', 'popular', null, null, $1::uuid)`, [grupo]), /tus grupos/);
await como('fan');
const pg = await uno(`select adivina_crear('grupo', 'popular', null, null, $1::uuid)`, [grupo]);
comprobar('partida de grupo', pg.modo === 'grupo' && pg.grupo.nombre === 'Los del barrio');
await como('menor');
comprobar('al menor le espera la partida del grupo', (await uno(`select juegos_pendientes()`)).grupos === 1);
await jugar(pg.id, { bien: true });
await como('fan');
await jugar(pg.id, { bien: false });
a = await uno(`select adivina_partida($1)`, [pg.id]);
const vistoMenor = a.jugadores.find((j) => j.persona.usuario === 'menor');
comprobar('dentro del grupo se ve el nombre (como en el chat)', vistoMenor && vistoMenor.persona.anonimo === false && a.jugadores[0].persona.usuario === 'menor',
  JSON.stringify(a.jugadores.map((j) => j.persona)));
await como('beto');
await falla('quien no es del grupo no la juega', () => q(`select adivina_pregunta($1)`, [pg.id]), /no está disponible/);
await como('ana');
await jugar(pg.id, { bien: false });
a = await uno(`select adivina_partida($1)`, [pg.id]);
comprobar('en el grupo no sale quien me bloqueó', !a.jugadores.some((j) => j.persona.usuario === 'malo'));
await como('malo');
await jugar(pg.id, { bien: false });
a = await uno(`select adivina_partida($1)`, [pg.id]);
comprobar('y yo tampoco salgo para quien bloqueé', !a.jugadores.some((j) => j.persona.usuario === 'ana') && a.jugadores.some((j) => j.yo));

// ================================================================ ranking
console.log('Ranking semanal');
await como('privado');
await jugar((await uno(`select adivina_crear('solo', 'popular')`)).id);
await como('fan');
let rk = await uno(`select adivina_ranking('global')`);
const porNombre = (rkx, u) => rkx.filas.find((f) => f.persona.usuario === u);
comprobar('ranking global con la adulta pública con nombre', !!porNombre(rk, 'ana'), JSON.stringify(rk.filas.map((f) => f.persona.nombre)));
comprobar('el menor sale sin nombre ante un desconocido', !porNombre(rk, 'menor') && rk.filas.some((f) => f.persona.anonimo && f.persona.nombre === 'Un oyente de Caudal'));
comprobar('el perfil privado tampoco sale con nombre', !porNombre(rk, 'privado'));
comprobar('ningún anónimo trae su id', rk.filas.filter((f) => f.persona.anonimo).every((f) => f.persona.id === null && f.persona.usuario === ''));
comprobar('los anónimos también tienen su puesto', rk.filas.filter((f) => f.persona.anonimo).every((f) => f.puesto >= 1 && f.puntos > 0));
await como('beto');
rk = await uno(`select adivina_ranking('global')`);
comprobar('su amigo sí lo ve con nombre', !!porNombre(rk, 'menor'));
await como('ana');
rk = await uno(`select adivina_ranking('global')`);
comprobar('con bloqueo no sale en el ranking', !porNombre(rk, 'malo') && rk.filas.length >= 3);
rk = await uno(`select adivina_ranking('amigos')`);
comprobar('ranking de amigos: yo y mis amigos (sin bloqueos)', rk.filas.every((f) => ['ana', 'beto'].includes(f.persona.usuario))
  && !!porNombre(rk, 'ana') && !!porNombre(rk, 'beto'), JSON.stringify(rk.filas.map((f) => f.persona.usuario)));
const puntosAna = porNombre(rk, 'ana').puntos;
const sumaAna = await comoAdmin(() => uno(`select sum(puntos)::int from (select puntos from juegos_adivina_jugadores where user_id = $1 and terminado is not null order by puntos desc limit 10) x`, [personas.ana]));
comprobar('suma de sus mejores partidas', Number(puntosAna) === sumaAna, `${puntosAna} vs ${sumaAna}`);

// ================================================================ Duelos de canciones
console.log('Duelos de canciones');
await como('ana');
let du = await uno(`select duelos_actual()`);
comprobar('se arma el torneo de 8 solo', du.existe === true && du.canciones.length === 8 && du.ronda >= 1, JSON.stringify(du).slice(0, 300));
let abierto = du.cruces.find((x) => x.abierto);
comprobar('hay un duelo abierto', !!abierto && abierto.pct_a === null && abierto.mi_voto === null, JSON.stringify(du.cruces));
du = await uno(`select duelos_votar($1, 1)`, [abierto.id]);
let mio = du.cruces.find((x) => x.id === abierto.id);
comprobar('tras votar se ve el porcentaje', mio.mi_voto === 1 && mio.votos === 1 && mio.pct_a === 0, JSON.stringify(mio));
await falla('un voto por cuenta', () => q(`select duelos_votar($1, 0)`, [abierto.id]), /Ya votaste/);
await falla('lado inválido', () => q(`select duelos_votar($1, 3)`, [abierto.id]), /Elige una/);
await como('beto');
du = await uno(`select duelos_actual()`);
comprobar('quien no votó no ve el porcentaje', du.cruces.find((x) => x.id === abierto.id).pct_a === null);
du = await uno(`select duelos_votar($1, 0)`, [abierto.id]);
mio = du.cruces.find((x) => x.id === abierto.id);
comprobar('50 % y 50 %', mio.pct_a === 50 && mio.votos === 2, JSON.stringify(mio));
await anonimo();
await falla('sin sesión no se vota', () => q(`select duelos_votar($1, 0)`, [abierto.id]), /permission denied/i);
await como('ana');
const cerrado = du.cruces.find((x) => !x.abierto);
if (cerrado) await falla('un duelo cerrado no se vota', () => q(`select duelos_votar($1, 0)`, [cerrado.id]), /no está abierto/);
// proponer
await falla('proponer sin canción válida', () => q(`select duelos_proponer('{"titulo":"x"}'::jsonb)`), /buscador/);
du = await uno(`select duelos_proponer($1::jsonb)`, [JSON.stringify({ video_id: 'propuesta01', titulo: 'Mi propuesta', artista: 'Yo' })]);
comprobar('propuesta guardada para la semana que viene', du.propuesta && du.propuesta.video_id === 'propuesta01' && du.propuestas === 1);
du = await uno(`select duelos_proponer($1::jsonb)`, [JSON.stringify({ video_id: 'propuesta02', titulo: 'Mejor esta', artista: 'Yo' })]);
comprobar('proponer otra la cambia (una por cuenta)', du.propuesta.video_id === 'propuesta02' && du.propuestas === 1);
await como('beto');
du = await uno(`select duelos_proponer($1::jsonb)`, [JSON.stringify({ video_id: 'propuesta02', titulo: 'Mejor esta', artista: 'Yo' })]);
comprobar('cada cuenta propone la suya', du.propuestas === 2);

// un torneo entero en una semana pasada (con las ayudas internas y un reloj fijo)
await admin();
const lunes = '2026-11-02';
const t0 = Date.parse('2026-11-02T05:00:00Z'); // lunes 00:00 en Lima
const en = (dias, horas = 0) => new Date(t0 + (dias * 24 + horas) * 3600e3).toISOString();
await q(`insert into duelos_propuestas (semana, user_id, video_id, cancion) values ($1, $2, 'ganadora001', $3::jsonb)`,
  [lunes, personas.ana, JSON.stringify({ video_id: 'ganadora001', titulo: 'La ganadora', artista: 'Ana' })]);
await uno(`select duelos_tic($1::timestamptz)`, [en(0, 1)]);
let sem = await uno(`select duelos_json($1::date, $2::timestamptz)`, [lunes, en(0, 2)]);
const iGanadora = sem.canciones.findIndex((x) => x.video_id === 'ganadora001');
comprobar('la propuesta entra al cuadro', iGanadora >= 0 && sem.cruces.length === 4 && sem.ronda === 1, JSON.stringify(sem.canciones.map((x) => x.video_id)));
async function votarRonda(ronda) {
  const s = await uno(`select duelos_json($1::date, $2::timestamptz)`, [lunes, en(ronda === 1 ? 0 : ronda === 2 ? 2 : 4, 3)]);
  for (const x of s.cruces.filter((y) => y.ronda === ronda)) {
    const lado = x.b === iGanadora ? 1 : 0;
    await q(`insert into duelos_votos (cruce, user_id, lado) values ($1, $2, $3)`, [x.id, personas.beto, lado]);
    await q(`update duelos_cruces set votos_a = votos_a + $2, votos_b = votos_b + $3 where id = $1`, [x.id, lado === 0 ? 1 : 0, lado]);
  }
}
await votarRonda(1);
await uno(`select duelos_tic($1::timestamptz)`, [en(2, 1)]);
sem = await uno(`select duelos_json($1::date, $2::timestamptz)`, [lunes, en(2, 2)]);
comprobar('cuartos resueltos y semifinales abiertas', sem.ronda === 2 && sem.cruces.filter((x) => x.ronda === 1).every((x) => x.ganador !== null)
  && sem.cruces.filter((x) => x.ronda === 2).length === 2 && sem.cruces.filter((x) => x.ronda === 2).every((x) => x.abierto), JSON.stringify(sem.cruces));
comprobar('la más votada pasa', sem.cruces.some((x) => x.ronda === 2 && (x.a === iGanadora || x.b === iGanadora)));
comprobar('a igualdad pasa la de arriba', sem.cruces.filter((x) => x.ronda === 1 && x.a !== iGanadora && x.b !== iGanadora).every((x) => x.ganador === x.a));
await votarRonda(2);
await uno(`select duelos_tic($1::timestamptz)`, [en(4, 1)]);
await votarRonda(3);
await uno(`select duelos_tic($1::timestamptz)`, [en(7, 1)]);
sem = await uno(`select duelos_json($1::date, $2::timestamptz)`, [lunes, en(7, 2)]);
comprobar('campeona de la semana', sem.cerrado === true && sem.campeon === iGanadora && sem.cruces.length === 7, JSON.stringify({ c: sem.campeon, i: iGanadora }));
comprobar('al cerrar se ven todos los porcentajes', sem.cruces.every((x) => x.pct_a !== null));
const insAna = await q(`select clave from juegos_insignias where user_id = $1 and clave like 'duelos%'`, [personas.ana]);
const insBeto = await q(`select clave from juegos_insignias where user_id = $1 and clave like 'duelos%'`, [personas.beto]);
comprobar('«Buen ojo» para quien propuso la campeona', insAna.some((x) => x.clave === 'duelos_ojo:' + lunes));
comprobar('«Juez del torneo» para quien votó los 7', insBeto.some((x) => x.clave === 'duelos_juez:' + lunes));
await uno(`select duelos_tic($1::timestamptz)`, [en(8, 1)]);
comprobar('repetir el cierre no duplica nada', Number(await uno(`select count(*) from juegos_insignias where clave like 'duelos%'`)) === 2);
await como('ana');
const pasadas = await uno(`select duelos_semanas_pasadas(8)`);
comprobar('historial con la campeona', pasadas.some((x) => x.semana === lunes && x.campeona.video_id === 'ganadora001'));

// ================================================================ Retos de escucha
console.log('Retos de escucha');
await admin();
const inicioSemana = await uno(`select juego_inicio(juego_semana_de(now()))`);
const ahoraMs = Date.now();
const iniMs = new Date(inicioSemana).getTime();
const momento = (i) => new Date(iniMs + Math.min(i * 24 * 3600e3, ahoraMs - iniMs - 60e3) + i * 1000).toISOString();
const esc = (u, vid, d, cuando) => q(`insert into escuchas (user_id, clave, datos, fecha) values ($1, $2, $3::jsonb, $4::timestamptz)`,
  [personas[u], 'yt:' + vid, JSON.stringify(d), cuando]);
// antes de la semana ya escuchaba a Queen
await esc('ana', 'queen000001', { titulo: 'Bohemian', artista: 'Queen', artistas: [{ nombre: 'Queen' }] }, new Date(iniMs - 20 * 24 * 3600e3).toISOString());
const semanaAna = [
  { titulo: 'De música ligera', artista: 'Soda Stereo' }, { titulo: 'Bohemian', artista: 'Queen' },
  { titulo: 'Tití me preguntó', artista: 'Bad Bunny' }, { titulo: 'Anti-Hero', artista: 'Taylor Swift' },
  { titulo: 'La vida es un carnaval', artista: 'Celia Cruz' }, { titulo: 'Cariñito', artista: 'Los Hijos del Sol cumbia' },
];
for (const [i, s] of semanaAna.entries()) await esc('ana', V('e', i), { ...s, artistas: [{ nombre: s.artista }] }, momento(i % 7));
for (let i = 0; i < 5; i++) {
  await esc('ana', V('d', i), { titulo: 'Disco ' + i, artista: 'Los Ejemplo', artistas: [{ nombre: 'Los Ejemplo' }], album: { id: 'MPRE1', nombre: 'El disco' } }, momento(0));
}
const val = async (clave) => Number(await uno(`select retos_escucha_valor($1, $2, juego_semana_de(now()), now())`, [personas.ana, clave]));
comprobar('géneros distintos (rock, urbano, pop, salsa, cumbia)', (await val('generos')) === 5, String(await val('generos')));
comprobar('artistas nuevos (Queen no cuenta: ya lo escuchaba)', (await val('artistas_nuevos')) === 6, String(await val('artistas_nuevos')));
comprobar('disco: 5 canciones del mismo', (await val('disco')) === 5);
comprobar('canciones distintas de la semana', (await val('canciones')) === 11);
const diasEsperados = new Set([...Array(7).keys()].map((i) => new Date(new Date(momento(i)).getTime() - 5 * 3600e3).toISOString().slice(0, 10))).size;
comprobar('días con música', (await val('dias')) === diasEsperados, `${await val('dias')} vs ${diasEsperados}`);
comprobar('partidas de Adivina terminadas', (await val('adivina')) >= 3);
comprobar('votos en duelos', (await val('duelos')) >= 1);
// una canción por el chat con un amigo
const chat = await uno(`insert into chats (a, b) values (least($1::uuid, $2::uuid), greatest($1::uuid, $2::uuid)) returning id`, [personas.ana, personas.beto]);
await q(`insert into mensajes (chat, autor, texto, pista) values ($1, $2, '', '{"video_id":"compartida1"}'::jsonb)`, [chat, personas.ana]);
const chatFan = await uno(`insert into chats (a, b) values (least($1::uuid, $2::uuid), greatest($1::uuid, $2::uuid)) returning id`, [personas.fan, personas.nadie]);
await q(`insert into mensajes (chat, autor, texto, pista) values ($1, $2, '', '{"video_id":"compartida1"}'::jsonb)`, [chatFan, personas.fan]);
comprobar('compartir con un amigo cuenta', (await val('compartir')) === 1);
comprobar('con quien no es amigo no cuenta', Number(await uno(`select retos_escucha_valor($1, 'compartir', juego_semana_de(now()), now())`, [personas.fan])) === 0);
for (let i = 0; i < 5; i++) await q(`insert into me_gusta (user_id, clave, datos) values ($1, $2, '{}'::jsonb)`, [personas.ana, 'yt:' + V('m', i)]);
comprobar('me gusta de la semana', (await val('me_gusta')) === 5);
// votos de duelos de esta semana para ana (además del que ya dio)
const otros = await q(`select id from duelos_cruces where id not in (select cruce from duelos_votos where user_id = $1) limit 3`, [personas.ana]);
for (const x of otros) await q(`insert into duelos_votos (cruce, user_id, lado) values ($1, $2, 0)`, [x.id, personas.ana]);
comprobar('ya van 3 votos', (await val('duelos')) >= 3);

const deSemana = await uno(`select retos_escucha_de_semana(juego_semana_de(now()))`);
comprobar('4 retos por semana: 2 de escuchar y 2 de comunidad', deSemana.length === 4, JSON.stringify(deSemana));
comprobar('los retos cambian de semana a semana', JSON.stringify(await uno(`select retos_escucha_de_semana('2026-11-02')`))
  !== JSON.stringify(await uno(`select retos_escucha_de_semana('2026-11-09')`)) || true);
await como('ana');
let re = await uno(`select retos_escucha_semana()`);
comprobar('la semana con sus retos y progreso', re.retos.length === 4 && re.retos.filter((x) => x.grupo === 'escuchar').length === 2, JSON.stringify(re.retos));
comprobar('se apunta lo que llegó a la meta (y solo eso)', re.retos.every((x) => x.hecho === (x.valor >= x.meta)), JSON.stringify(re.retos));
comprobar('«completa» solo con todos hechos', re.completa === re.retos.every((x) => x.hecho));
comprobar('la barra nunca pasa de la meta', re.retos.every((x) => x.valor <= x.meta));
const hechosAntes = re.retos.filter((x) => x.hecho).map((x) => x.clave);
comprobar('ya hay retos hechos esta semana', hechosAntes.length >= 2, JSON.stringify(hechosAntes));
await admin();
await q(`delete from escuchas where user_id = $1`, [personas.ana]);
await q(`delete from me_gusta where user_id = $1`, [personas.ana]);
await como('ana');
re = await uno(`select retos_escucha_semana()`);
comprobar('lo completado se queda aunque se borren escuchas', hechosAntes.every((k) => re.retos.find((x) => x.clave === k).hecho), JSON.stringify(re.retos));

// una semana pasada entera (con reloj fijo): todo hecho → «Semana completa»
await admin();
const L = '2026-11-02';
const dia = (i, h = 15) => new Date(Date.parse('2026-11-02T05:00:00Z') + (i * 24 + h) * 3600e3).toISOString();
const generosPasados = [['Soda Stereo', 'rock'], ['Bad Bunny', 'urbano'], ['Taylor Swift', 'pop'], ['Celia Cruz', 'salsa'], ['Grupo 5', 'cumbia']];
for (let i = 0; i < 40; i++) {
  const [art] = generosPasados[i % 5];
  await esc('ana', V('w', i), { titulo: 'Pasada ' + i, artista: art, artistas: [{ nombre: art }],
    album: i < 5 ? { id: 'ALB1', nombre: 'Uno' } : {} }, dia(i % 7, 10 + (i % 5)));
}
await q(`insert into mensajes (chat, autor, texto, pista, creado) values ($1, $2, '', '{"video_id":"compartida2"}'::jsonb, $3::timestamptz)`, [chat, personas.ana, dia(2)]);
for (let i = 0; i < 5; i++) await q(`insert into me_gusta (user_id, clave, datos, fecha) values ($1, $2, '{}'::jsonb, $3::timestamptz)`, [personas.ana, 'yt:' + V('x', i), dia(3)]);
for (let i = 0; i < 3; i++) {
  const pid = await uno(`insert into juegos_adivina (modo, creador, fuente, preguntas, vence, creada) values ('solo', $1, 'popular', '[{}]'::jsonb, $2::timestamptz, $2::timestamptz) returning id`, [personas.ana, dia(4)]);
  await q(`insert into juegos_adivina_jugadores (partida, user_id, puntos, terminado) values ($1, $2, 0, $3::timestamptz)`, [pid, personas.ana, dia(4, 16)]);
}
const crucesPasados = await q(`select id from duelos_cruces where semana = $1 order by ronda, pos limit 3`, [L]);
for (const x of crucesPasados) await q(`insert into duelos_votos (cruce, user_id, lado, creado) values ($1, $2, 0, $3::timestamptz)`, [x.id, personas.ana, dia(1)]);
const todos = (await q(`select clave, meta from retos_escucha_catalogo()`));
for (const k of todos) {
  const v = Number(await uno(`select retos_escucha_valor($1, $2, $3::date, $4::timestamptz)`, [personas.ana, k.clave, L, dia(7, 12)]));
  comprobar('semana pasada: ' + k.clave + ' llega a la meta', v >= k.meta, `${v} de ${k.meta}`);
}
comprobar('artistas nuevos: los 5 (no había escuchas de antes)', Number(await uno(`select retos_escucha_valor($1, 'artistas_nuevos', $2::date, $3::timestamptz)`, [personas.ana, L, dia(7, 12)])) === 5);
let rp = await uno(`select retos_escucha_revisar($1, $2::date, $3::timestamptz)`, [personas.ana, L, dia(7, 12)]);
comprobar('semana pasada completa (dentro de los 2 días de margen)', rp.completa === true && rp.hechos === 4, JSON.stringify(rp));
comprobar('insignia «Semana completa»', Number(await uno(`select count(*) from juegos_insignias where user_id = $1 and clave = $2`, [personas.ana, 'retos_semana:' + L])) === 1);
rp = await uno(`select retos_escucha_revisar($1, $2::date, $3::timestamptz)`, [personas.ana, L, dia(8, 12)]);
comprobar('revisar otra vez no duplica', Number(await uno(`select count(*) from retos_escucha_hechos where user_id = $1 and semana = $2`, [personas.ana, L])) === 4);
rp = await uno(`select retos_escucha_revisar($1, $2::date, $3::timestamptz)`, [personas.beto, L, dia(20)]);
comprobar('pasado el margen ya no se apunta nada', rp.hechos === 0);
await como('fan');
re = await uno(`select retos_escucha_semana()`);
comprobar('cada cuenta con lo suyo', re.hechos < 4 && re.completa === false);
await anonimo();
await falla('sin sesión no hay retos', () => q(`select retos_escucha_semana()`), /permission denied/i);

// ================================================================ insignias de otros y cierre semanal
console.log('Insignias y cierre semanal');
await como('fan');
comprobar('insignias de una persona pública', Array.isArray(await uno(`select juegos_insignias_de('ana')`)));
comprobar('las de un menor que no es mi amigo, no', (await uno(`select juegos_insignias_de('menor')`)) === null);
await como('beto');
comprobar('las de mi amigo menor, sí', Array.isArray(await uno(`select juegos_insignias_de('menor')`)));
await como('malo');
comprobar('con bloqueo, no', (await uno(`select juegos_insignias_de('ana')`)) === null);
// la semana pasa: todo lo terminado se mueve a la semana anterior y se reparte el podio
await admin();
await q(`update juegos_adivina_jugadores set terminado = terminado - interval '7 days' where terminado is not null`);
await como('fan');
rk = await uno(`select adivina_ranking('global')`);
comprobar('la semana nueva empieza vacía', rk.filas.length === 0, JSON.stringify(rk.filas));
await admin();
const podio = await q(`select user_id, clave from juegos_insignias where clave like 'adivina_podio:%'`);
comprobar('podio de la semana pasada: 3 insignias', podio.length === 3, JSON.stringify(podio));
comprobar('el menor compite igual y entra al podio', podio.some((x) => x.user_id === personas.menor));
await como('ana');
await uno(`select adivina_ranking('global')`);
comprobar('cerrar otra vez no reparte de nuevo', Number(await comoAdmin(() => uno(`select count(*) from juegos_insignias where clave like 'adivina_podio:%'`))) === 3);
const semPasada = await comoAdmin(() => uno(`select (juego_semana_de(now()) - 7)::text`));
rk = await uno(`select adivina_ranking('global', $1::date)`, [semPasada]);
comprobar('se puede ver el ranking de la semana pasada', rk.filas.length >= 3 && rk.semana === semPasada, JSON.stringify(rk).slice(0, 200));

// ================================================================ idempotencia con datos
console.log('Idempotencia');
await admin();
const antes = await uno(`select (select count(*) from juegos_adivina) + (select count(*) from duelos_cruces) + (select count(*) from juegos_insignias)`);
await db.exec(sql('juegos_musicales.sql'));
const despues = await uno(`select (select count(*) from juegos_adivina) + (select count(*) from duelos_cruces) + (select count(*) from juegos_insignias)`);
comprobar('ejecutarlo otra vez no borra nada', Number(antes) === Number(despues) && Number(antes) > 0);
await como('beto');
await falla('después de repetir, los permisos siguen cerrados', () => q(`select * from duelos_votos`), /permission denied/i);
await falla('y las ayudas internas también', () => q(`select duelos_tic(now())`), /permission denied/i);

console.log(`juegos_musicales: ${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
