// Pruebas de supabase/retos_dj.sql (retos de DJ semanales) sobre PGlite.
//
//   node supabase/pruebas/retos_dj.prueba.mjs
//
// Carga esquema.sql + social.sql y ejecuta retos_dj.sql DOS veces (se puede repetir sin romper).
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import path from 'node:path';
import { createRequire } from 'node:module';

const aqui = path.dirname(fileURLToPath(import.meta.url));
const sql = (n) => readFileSync(path.join(aqui, '..', n), 'utf8');
const ruta = process.env.PGLITE_RUTA || 'C:\\Users\\USER\\agenty-ai\\node_modules\\@electric-sql\\pglite';
const require = createRequire(import.meta.url);
const { PGlite } = await import(pathToFileURL(require.resolve(ruta)).href);
const { SUPABASE_FALSO } = await import('./arnes.sql.mjs');

process.on('unhandledRejection', (e) => { console.log('ERROR: ' + (e && e.message || e)); process.exit(2); });
const db = new PGlite();
await db.exec(SUPABASE_FALSO);
for (const f of ['esquema.sql', 'social.sql', 'retos_dj.sql', 'retos_dj.sql']) await db.exec(sql(f));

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
const V = (n) => ('vid' + String(n).padStart(8, '0')).slice(0, 11);
const actual = () => uno(`select reto_dj_actual()`);
const subir = async (u, titulo, extra = {}) => {
  const antes = quienSoy;
  await admin();
  const id = await uno(`insert into canciones_subidas (user_id, titulo, ruta, portada, estado, creado)
    values ($1, $2, $5, $6, $3, $4) returning id`,
    [personas[u], titulo, extra.estado ?? 'publicada', extra.creado ?? new Date().toISOString(), personas[u] + '/set.m4a', personas[u] + '/p.jpg']);
  quienSoy = antes;
  await volver();
  return id;
};
const participar = (subida, temas, titulo = null) => uno(`select reto_dj_participar($1::uuid, $2::text[], $3)`, [subida, temas, titulo]);
const votar = (id, si = true) => uno(`select reto_dj_votar($1, $2)`, [id, si]);

const adulto = `'1990-05-05'::date`;
for (const [u, n] of [['ana', adulto], ['beto', adulto], ['caro', adulto], ['dani', adulto],
  ['menor', `((now() at time zone 'America/Lima')::date - interval '15 years')::date`], ['moder', adulto]]) await nuevaPersona(u, n);
await admin();
await q(`insert into amistades (de, para, estado, respondido) values ($1, $2, 'aceptada', now())`, [personas.ana, personas.menor]);
await q(`insert into moderadores (user_id) values ($1)`, [personas.moder]);

// ================================================================ 1. la semana se crea sola
console.log('Semana');
await anonimo();
await falla('sin sesión no se ve el reto', () => actual(), /permission denied/i);
await como('ana');
let r = await actual();
comprobar('sin canciones en la comunidad no hay reto todavía', r.existe === false && r.abierto === true, JSON.stringify(r));
await admin();
// 12 canciones con «me gusta» de varias personas
for (let i = 1; i <= 12; i++) {
  for (const u of ['ana', 'beto', 'caro', 'dani'].slice(0, 1 + (i % 4))) {
    await q(`insert into me_gusta (user_id, clave, datos) values ($1, $2, $3::jsonb)`,
      [personas[u], 'yt:' + V(i), JSON.stringify({ titulo: 'Tema ' + i, artistas: [{ nombre: 'Artista ' + i }], miniatura: i === 1 ? 'javascript:x' : 'https://i.ytimg.com/vi/' + V(i) + '/hq.jpg', duracion: 180 + i })]);
  }
}
await q(`insert into me_gusta (user_id, clave, datos) values ($1, 'sub:xyz', '{}'::jsonb)`, [personas.ana]); // no es de YouTube: no cuenta
await como('ana');
r = await actual();
comprobar('con canciones la semana se crea al abrirla', r.existe === true && r.canciones.length === 5, JSON.stringify(r).slice(0, 300));
const cinco = r.canciones.map((c) => c.video_id);
comprobar('cinco distintas y de YouTube', new Set(cinco).size === 5 && cinco.every((v) => /^vid/.test(v)));
const c1 = r.canciones.find((c) => c.video_id === V(1));
if (c1) comprobar('la carátula rara se cambia por la de YouTube', c1.miniatura === `https://i.ytimg.com/vi/${V(1)}/hqdefault.jpg` && c1.artista === 'Artista 1');
comprobar('trae fechas, votos y ranking vacío', r.desde < r.ahora && r.ahora < r.hasta && r.votos_max === 3 && r.mis_votos === 0 && r.sets.length === 0 && r.mi_set === null);
await como('beto');
const r2 = await actual();
comprobar('para todos es la misma semana', JSON.stringify(r2.canciones) === JSON.stringify(r.canciones));
await admin();
comprobar('una sola fila por semana', (await uno(`select count(*)::int from retos_dj`)) === 1);
// el banco manda (en otra semana) y no se repiten las de semanas recientes
for (let i = 50; i < 56; i++) await q(`insert into retos_dj_banco (video_id, titulo, artista) values ($1, $2, 'Banco')`, [V(i), 'Banco ' + i]);
const sig = await uno(`select (reto_dj_semana_de(now()) + 7)::text`);
comprobar('crear otra semana', (await uno(`select reto_dj_crear_semana($1::date)`, [sig])) === true);
const rSig = await uno(`select canciones from retos_dj where semana = $1::date`, [sig]);
comprobar('la del banco sale del banco', rSig.every((c) => c.artista === 'Banco') && (await uno(`select origen from retos_dj where semana = $1::date`, [sig])) === 'banco');
const sig2 = await uno(`select (reto_dj_semana_de(now()) + 14)::text`);
await uno(`select reto_dj_crear_semana($1::date)`, [sig2]);
const rSig2 = await uno(`select canciones from retos_dj where semana = $1::date`, [sig2]);
const usadasSig = new Set(rSig.map((c) => c.video_id));
comprobar('la semana siguiente no repite las recientes', rSig2.filter((c) => usadasSig.has(c.video_id)).length === 0 && rSig2.length === 5, JSON.stringify(rSig2.map((c) => c.video_id)));
comprobar('un día que no es lunes no se crea', (await uno(`select reto_dj_crear_semana(reto_dj_semana_de(now()) + 2)`)) === false);
await q(`delete from retos_dj where semana > reto_dj_semana_de(now())`);

// ================================================================ 2. participar
console.log('Participar');
await como('ana');
await falla('las tablas no se leen', () => q(`select * from retos_dj_sets`), /permission denied/i);
await falla('ni se escriben', () => q(`insert into retos_dj_votos (set_id, votante, semana) values (1, auth.uid(), now()::date)`), /permission denied/i);
await falla('las ayudas no se llaman', () => q(`select reto_dj_tic()`), /permission denied/i);
const setAna = await subir('ana', 'Mi set del lunes');
await falla('le falta una canción', () => participar(setAna, cinco.slice(0, 4)), /falta 1 de las 5/);
await falla('le faltan varias', () => participar(setAna, [cinco[0], 'basura']), /faltan 4 de las 5/);
const setBeto = await subir('beto', 'Set de Beto');
await falla('un set ajeno no vale', () => participar(setBeto, cinco), /hayas subido tú/);
const viejo = await subir('ana', 'Set viejo', { creado: new Date(Date.now() - 9 * 86400000).toISOString() });
await falla('un set de otra semana no vale', () => participar(viejo, cinco), /subido esta semana/);
r = await participar(setAna, [...cinco, V(7), V(7)], '  Mi   set\n del lunes ');
comprobar('inscrita', r.mi_set && r.mi_set.mio === true && r.mi_set.titulo === 'Mi set del lunes' && r.participantes === 1, JSON.stringify(r.mi_set));
comprobar('la subida viaja para poder escucharla', r.mi_set.subida.ruta.endsWith('/set.m4a') && r.mi_set.subida.portada.endsWith('/p.jpg'));
await como('beto');
r = await participar(setBeto, cinco);
await como('menor');
const setMenor = await subir('menor', 'Set del peque');
r = await participar(setMenor, cinco);
comprobar('un menor también participa', r.mi_set && r.mi_set.autor.anonimo === false);
await como('caro');
const setCaro = await subir('caro', 'En revisión', { estado: 'pendiente' });
r = await participar(setCaro, cinco);
comprobar('un set en revisión lo ve su autor', r.mi_set && r.sets.some((s) => s.mio));

// ================================================================ 3. quién ve qué
console.log('Quién ve qué');
await como('beto');
r = await actual();
comprobar('los demás no ven el set en revisión', !r.sets.some((s) => s.titulo === 'En revisión') && r.sets.length === 3, r.sets.map((s) => s.titulo).join());
const sMenorB = r.sets.find((s) => s.titulo === 'Set del peque');
comprobar('el menor sale sin nombre para quien no es su amigo', sMenorB.autor.anonimo === true && sMenorB.autor.usuario === '' && sMenorB.autor.id === null && sMenorB.subida.usuario === '', JSON.stringify(sMenorB.autor));
await como('ana');
r = await actual();
comprobar('su amiga sí ve quién es', r.sets.find((s) => s.titulo === 'Set del peque').autor.usuario === 'menor');
await admin();
await q(`insert into bloqueos (quien, a) values ($1, $2)`, [personas.dani, personas.beto]);
await como('dani');
r = await actual();
comprobar('con bloqueo no se ve el set', !r.sets.some((s) => s.titulo === 'Set de Beto'));
const idBeto = (await (async () => { await como('ana'); return (await actual()).sets.find((s) => s.titulo === 'Set de Beto').id; })());
await como('dani');
await falla('ni se vota', () => votar(idBeto), /ya no está en el reto/);

// ================================================================ 4. votar
console.log('Votar');
await como('ana');
r = await actual();
const idAna = r.mi_set.id, idMenor = r.sets.find((s) => s.titulo === 'Set del peque').id;
const idCaro = await (async () => { await admin(); const x = await uno(`select id from retos_dj_sets where titulo = 'En revisión'`); await como('ana'); return x; })();
await falla('no se vota el propio', () => votar(idAna), /tu propio set/);
await falla('no se vota uno en revisión', () => votar(idCaro), /ya no está en el reto/);
r = await votar(idBeto);
r = await votar(idBeto); // dos veces = un voto
comprobar('un voto por set', r.sets.find((s) => s.id === idBeto).votos === 1 && r.sets.find((s) => s.id === idBeto).vote === true && r.mis_votos === 1);
await como('caro');
r = await votar(idBeto);
r = await votar(idMenor);
await como('menor');
r = await votar(idAna);
comprobar('ranking por votos', r.sets[0].id === idBeto && r.sets[0].puesto === 1 && r.sets[0].votos === 2, r.sets.map((s) => s.titulo + ':' + s.votos).join());
// tope de 3 votos
await admin();
const extra = [];
for (const u of ['dani', 'moder']) {
  await como(u);
  const s = await subir(u, 'Extra ' + u);
  await participar(s, cinco);
  await admin();
  extra.push(await uno(`select id from retos_dj_sets where subida = $1`, [s]));
}
await como('ana');
r = await votar(idMenor);
r = await votar(extra[0]);
comprobar('tres votos', r.mis_votos === 3);
await falla('el cuarto no', () => votar(extra[1]), /tus 3 votos/);
r = await votar(extra[0], false);
r = await votar(extra[1]);
comprobar('quitar uno deja votar otro', r.mis_votos === 3 && r.sets.find((s) => s.id === extra[0]).votos === 0 && r.sets.find((s) => s.id === extra[1]).votos === 1);
// cambiar de set reinicia los votos
await como('beto');
const otroBeto = await subir('beto', 'Set de Beto 2');
r = await participar(otroBeto, cinco);
comprobar('cambiar de set: sus votos vuelven a cero', r.mi_set.titulo === 'Set de Beto 2' && r.mi_set.votos === 0 && r.participantes === 6);
await como('ana');
r = await actual();
comprobar('y a quien lo votó le vuelve el voto', r.mis_votos === 2 && !r.sets.find((s) => s.titulo === 'Set de Beto 2').vote);
r = await votar(r.sets.find((s) => s.titulo === 'Set de Beto 2').id);
// retirar
await como('moder');
r = await uno(`select reto_dj_retirar()`);
comprobar('retirar mi set', r.mi_set === null && !r.sets.some((s) => s.titulo === 'Extra moder'));

// ================================================================ 5. moderación
console.log('Moderación');
await como('ana');
await falla('ocultar sin ser moderador', () => uno(`select reto_dj_ocultar($1)`, [idMenor]), /moderación/);
await como('moder');
r = await uno(`select reto_dj_ocultar($1)`, [extra[0]]);
comprobar('el moderador oculta un set', !r.sets.some((s) => s.id === extra[0]));
r = await uno(`select reto_dj_ocultar($1, false)`, [extra[0]]);
comprobar('y lo vuelve a mostrar', r.sets.some((s) => s.id === extra[0]));

// ================================================================ 6. cierre e insignias
console.log('Cierre');
await admin();
const pasada = await uno(`select (reto_dj_semana_de(now()) - 7)::text`);
await q(`insert into retos_dj (semana, canciones) select $1::date, canciones from retos_dj where semana = reto_dj_semana_de(now())`, [pasada]);
const subP = {};
for (const u of ['ana', 'beto', 'caro', 'menor']) {
  subP[u] = await uno(`insert into canciones_subidas (user_id, titulo, ruta, portada, estado, creado) values ($1, $2, $3, $4, 'publicada', now() - interval '8 days') returning id`, [personas[u], 'Viejo ' + u, personas[u] + '/v.m4a', personas[u] + '/v.jpg']);
}
const votosP = { ana: 5, beto: 9, caro: 0, menor: 5 };
for (const u of Object.keys(subP)) {
  await q(`insert into retos_dj_sets (semana, autor, subida, titulo, votos, creado) values ($1::date, $2, $3, $4, $5, now() - make_interval(hours => $6))`,
    [pasada, personas[u], subP[u], 'Viejo ' + u, votosP[u], u === 'menor' ? 10 : 5]);
}
comprobar('aún sin insignias', (await uno(`select count(*)::int from retos_dj_insignias`)) === 0);
await como('beto');
r = await actual();
await admin();
const ins = await q(`select p.usuario, i.puesto, i.votos from retos_dj_insignias i join perfiles p on p.id = i.user_id order by i.puesto`);
comprobar('al abrir el reto se reparten las de la semana pasada', ins.map((x) => x.usuario + x.puesto).join() === 'beto1,menor2,ana3', JSON.stringify(ins));
comprobar('con 0 votos no hay insignia', !ins.some((x) => x.usuario === 'caro'));
comprobar('la semana pasada queda cerrada', (await uno(`select cerrado is not null from retos_dj where semana = $1::date`, [pasada])) === true);
await como('beto');
r = await actual();
await admin();
comprobar('cerrar dos veces no duplica', (await uno(`select count(*)::int from retos_dj_insignias`)) === 3);
await como('beto');
const rp = await uno(`select reto_dj_semana($1::date)`, [pasada]);
comprobar('la semana pasada se ve con su ranking final', rp.abierto === false && rp.cerrado === true && rp.sets[0].titulo === 'Viejo beto' && rp.insignias.length === 3);
comprobar('en las insignias el menor también va sin nombre', rp.insignias[1].autor.anonimo === true);
const idViejo = rp.sets[0].id;
await como('ana');
await falla('no se vota en una semana cerrada', () => votar(idViejo), /ya cerraron/);
const semanas = await uno(`select reto_dj_semanas(5)`);
comprobar('lista de semanas con su ganador', semanas.length === 2 && semanas[0].abierto === true && semanas[1].ganador.autor.usuario === 'beto', JSON.stringify(semanas).slice(0, 300));
await admin();
await q(`update perfiles set perfil_publico = true where usuario = 'beto'`);
await como('ana');
const insAna = await uno(`select reto_dj_insignias_de('@Beto')`);
comprobar('insignias de un perfil público', Array.isArray(insAna) && insAna.length === 1 && insAna[0].puesto === 1, JSON.stringify(insAna));
await como('dani');
comprobar('con bloqueo no se ven sus insignias', (await uno(`select reto_dj_insignias_de('beto')`)) === null);
await como('beto');
comprobar('las de un menor ajeno no se ven', (await uno(`select reto_dj_insignias_de('menor')`)) === null);
await como('ana');
comprobar('las de un menor amigo sí', (await uno(`select reto_dj_insignias_de('menor')`)).length === 1);
// mis sets de esta semana
await como('ana');
const mios = await uno(`select reto_dj_mis_sets()`);
comprobar('mis sets: solo los de esta semana', mios.length === 1 && mios[0].titulo === 'Mi set del lunes', JSON.stringify(mios.map((m) => m.titulo)));

console.log(`\nretos_dj.sql: ${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
