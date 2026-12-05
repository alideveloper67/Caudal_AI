// Pruebas de supabase/historias.sql (historias musicales de 24 h) sobre PGlite.
//
//   node supabase/pruebas/historias.prueba.mjs
//
// Carga todo lo que va antes y ejecuta historias.sql DOS veces (se puede repetir sin romper).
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
  'logros.sql', 'cumpleanos.sql', 'perfil_publico_defecto.sql', 'perfil_social.sql', 'historias.sql', 'historias.sql']) {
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
const cancion = (id, titulo = 'Canción ' + id) => JSON.stringify({ video_id: id, titulo, artista: 'Artista', miniatura: 'https://i.ytimg.com/vi/' + id + '/hq.jpg', basura: 'x' });
const publicar = (id, extra = {}) => uno(
  `select publicar_historia($1::jsonb, $2, $3, $4, $5, $6::jsonb)`,
  [cancion(id), extra.inicio ?? 30, extra.texto ?? '', extra.emoji ?? null, extra.estilo ?? 'portada', JSON.stringify(extra.letra ?? [])]);
const de = (u) => uno(`select historias_de($1)`, [u]);

// ana: adulta y pública · beto, dani, eva: amigos adultos de ana · caro: adulta, privada, no es amiga
// menor: amigo menor de ana · fan: adulto, extraño
const adulto = `'1990-05-05'::date`;
for (const [u, n] of [['ana', adulto], ['beto', adulto], ['caro', adulto], ['dani', adulto], ['eva', adulto],
  ['menor', `((now() at time zone 'America/Lima')::date - interval '15 years')::date`], ['fan', adulto]]) await nuevaPersona(u, n);
await admin();
for (const u of ['beto', 'dani', 'eva', 'menor']) await amistad('ana', u);
await amistad('caro', 'beto');
await como('caro');
await q(`update perfiles set perfil_publico = false where id = auth.uid()`);
await admin();
comprobar('ana quedó pública (perfil por defecto)', (await uno(`select perfil_publico from perfiles where usuario = 'ana'`)) === true);

// ================================================================ 1. publicar
console.log('Publicar');
await como('ana');
let h = await publicar('aaaaaaaaaaa', {
  inicio: 42, texto: '  Esta   me\n encanta  ', emoji: '🔥', estilo: 'Sakura',
  letra: [[3000, '  segunda   línea '], [0, 'primera'], [99999, 'muy tarde'], [500, '   '], ['x', 'mala'], 'basura', [-5, 'antes']],
});
comprobar('publicar devuelve la historia', h && h.id > 0 && h.es_mia === true && h.cancion.video_id === 'aaaaaaaaaaa', JSON.stringify(h));
comprobar('la canción se guarda solo con sus cuatro claves', JSON.stringify(Object.keys(h.cancion).sort()) === '["artista","miniatura","titulo","video_id"]');
comprobar('el inicio se guarda en segundos enteros', h.inicio === 42, String(h.inicio));
comprobar('el fragmento dura 15 s', h.largo === 15);
comprobar('el texto queda limpio', h.texto === 'Esta me encanta', h.texto);
comprobar('el emoji y el estilo se guardan', h.emoji === '🔥' && h.estilo === 'sakura', JSON.stringify([h.emoji, h.estilo]));
comprobar('la letra queda limpia, en orden y sin líneas vacías ni raras',
  JSON.stringify(h.letra) === JSON.stringify([[0, 'primera'], [0, 'antes'], [3000, 'segunda línea'], [15000, 'muy tarde']]), JSON.stringify(h.letra));
comprobar('al dueño le llega cuántos la vieron', h.vistas === 0 && h.vista === true);
let h2 = await uno(`select publicar_historia($1::jsonb, 99999, $2, '💩', 'raro')`, [cancion('bbbbbbbbbbb'), 'x'.repeat(200)]);
comprobar('el inicio no pasa de 10 minutos', h2.inicio === 600);
comprobar('el texto se corta a 80 letras', h2.texto.length === 80);
comprobar('un emoji fuera de la lista no se guarda', h2.emoji === null);
comprobar('un estilo raro toma el de la portada', h2.estilo === 'portada');
comprobar('sin letra queda una lista vacía', Array.isArray(h2.letra) && h2.letra.length === 0);
await admin();
comprobar('varias historias a la vez (no se reemplazan)', (await uno(`select count(*)::int from historias where user_id = $1`, [personas.ana])) === 2);
comprobar('cada historia dura 24 horas', (await uno(`select round(extract(epoch from vence - creado) / 3600)::int from historias where user_id = $1 limit 1`, [personas.ana])) === 24);
await como('ana');
await falla('una historia sin canción no entra', () => q(`select publicar_historia('{"titulo":"sin id"}'::jsonb)`), /Elige una canción/);
await falla('un video_id raro no entra', () => q(`select publicar_historia('{"video_id":"<script>"}'::jsonb)`), /Elige una canción/);
await falla('sin sesión no se publica', async () => { await anonimo(); await q(`select publicar_historia($1::jsonb)`, [cancion('ccccccccccc')]); }, /permission denied/i);
await como('ana');
await falla('las tablas no se leen directamente', () => q(`select * from historias`), /permission denied/i);
await falla('ni se escriben directamente', () => q(`insert into historias (user_id, cancion) values (auth.uid(), '{}'::jsonb)`), /permission denied/i);
await falla('ni las vistas', () => q(`select * from historias_vistas`), /permission denied/i);

// ================================================================ 2. quién las ve
console.log('Quién las ve');
await como('beto');
let g = await de('ana');
comprobar('un amigo ve las historias', g && g.total === 2 && g.historias.length === 2 && g.es_mio === false, JSON.stringify(g));
comprobar('en orden de publicación', g.historias[0].cancion.video_id === 'aaaaaaaaaaa');
comprobar('sin ver todavía', g.sin_ver === 2 && g.historias.every((x) => x.vista === false));
comprobar('al amigo no le llega cuántos la vieron', !('vistas' in g.historias[0]));
await como('fan');
comprobar('un extraño ve las de un perfil público', (await de('ana'))?.total === 2);
await como('caro');
await publicar('ddddddddddd', { texto: 'secreta' });
await como('fan');
comprobar('las de un perfil privado NO las ve un extraño', (await de('caro')) === null);
await como('beto');
comprobar('las de un perfil privado SÍ las ve un amigo', (await de('caro'))?.total === 1);
await como('menor');
await publicar('eeeeeeeeeee', { texto: 'soy menor' });
await como('fan');
comprobar('las de un menor NO las ve un extraño', (await de('menor')) === null);
await como('ana');
comprobar('las de un menor SÍ las ve su amiga', (await de('menor'))?.historias?.[0]?.texto === 'soy menor');
comprobar('quien no existe da null', (await de('nadie')) === null);
await anonimo();
await falla('sin sesión no se pregunta', () => q(`select historias_de('ana')`), /permission denied/i);

// fila de historias
await como('beto');
await publicar('fffffffffff');
let fila = await uno(`select historias_amigos()`);
comprobar('la fila trae primero las mías', fila[0]?.usuario === 'beto' && fila[0]?.es_mio === true, JSON.stringify(fila.map((x) => x.usuario)));
comprobar('y las de mis amigas (ana y caro)', fila.some((x) => x.usuario === 'ana') && fila.some((x) => x.usuario === 'caro'));
comprobar('pero no las de quien no es mi amigo (menor)', !fila.some((x) => x.usuario === 'menor'));
comprobar('cada grupo trae foto, nombre, marco y cuántas faltan por ver',
  fila.every((x) => 'foto_url' in x && 'nombre' in x && x.marco === 'ninguno' && typeof x.sin_ver === 'number'));
comprobar('lo mío no cuenta como «sin ver»', fila[0].sin_ver === 0);

// ================================================================ 3. visto por
console.log('Visto por');
const [idA, idB] = (await de('ana')).historias.map((x) => x.id);
comprobar('ver una historia la anota', (await uno(`select ver_historia($1)`, [idA])) === true);
comprobar('verla otra vez no rompe nada', (await uno(`select ver_historia($1)`, [idA])) === true);
g = await de('ana');
comprobar('queda marcada como vista', g.historias[0].vista === true && g.historias[1].vista === false && g.sin_ver === 1, JSON.stringify(g));
fila = await uno(`select historias_amigos()`);
comprobar('en la fila, lo que falta por ver va antes que lo visto', (() => {
  const i = fila.findIndex((x) => x.usuario === 'ana'), j = fila.findIndex((x) => x.usuario === 'caro');
  return fila.find((x) => x.usuario === 'ana').sin_ver === 1 && i > 0 && j > 0;
})());
await uno(`select ver_historia($1)`, [idB]);
await como('ana');
comprobar('nadie se anota como visita de lo suyo', (await uno(`select ver_historia($1)`, [idA])) === false);
await como('fan');
await uno(`select ver_historia($1)`, [idA]);
await como('eva');
await q(`update perfiles set ocultar_visitas = true where id = auth.uid()`);
await uno(`select ver_historia($1)`, [idA]);
await como('dani');
await uno(`select ver_historia($1)`, [idA]);
await como('caro');
comprobar('un extraño adulto anota la de un perfil público', (await uno(`select ver_historia($1)`, [idA])) === true);
await como('fan');
const idCaro = (await (async () => { await como('beto'); return (await de('caro')).historias[0].id; })());
await como('fan');
comprobar('un extraño no anota la de un perfil privado', (await uno(`select ver_historia($1)`, [idCaro])) === false);
await como('ana');
let vistas = await uno(`select vistas_historia($1)`, [idA]);
comprobar('cuenta a todos los que la vieron (beto, fan, eva, dani, caro)', vistas.total === 5, JSON.stringify(vistas));
const nombres = vistas.personas.map((x) => x.usuario);
comprobar('con nombre solo amigos (fan y caro no)', !nombres.includes('fan') && !nombres.includes('caro'), JSON.stringify(nombres));
comprobar('eva escondió sus visitas: no sale', !nombres.includes('eva'));
comprobar('beto y dani salen', nombres.includes('beto') && nombres.includes('dani'));
comprobar('y se dice cuántos quedan sin nombre', vistas.sin_nombre === 3, String(vistas.sin_nombre));
comprobar('el número también llega en la propia historia', (await de('ana')).historias[0].vistas === 5);
await como('beto');
comprobar('nadie lee quién vio una historia ajena', (await uno(`select vistas_historia($1)`, [idA])) === null);
// bloqueo
await como('ana');
await q(`select bloquear($1)`, [personas.dani]);
vistas = await uno(`select vistas_historia($1)`, [idA]);
comprobar('alguien bloqueado no cuenta ni sale', vistas.total === 4 && !vistas.personas.some((x) => x.usuario === 'dani'), JSON.stringify(vistas));
await como('dani');
comprobar('ni ve las historias de quien lo bloqueó', (await de('ana')) === null);
comprobar('ni le salen en la fila', !(await uno(`select historias_amigos()`)).some((x) => x.usuario === 'ana'));
comprobar('ni puede anotarse como visita', (await uno(`select ver_historia($1)`, [idB])) === false);
await como('ana');
await q(`select desbloquear($1)`, [personas.dani]);

// ================================================================ 4. responder
console.log('Responder');
await como('beto');
let r = await uno(`select responder_historia($1, $2)`, [idA, ' 🔥 ']);
comprobar('un amigo responde con un emoji', r && r.chat && r.mensaje > 0, JSON.stringify(r));
let msj = (await q(`select texto, pista from mensajes where id = $1`, [r.mensaje]))[0];
comprobar('llega por el chat de siempre con el texto', msj && msj.texto === '🔥' && msj.pista === null, JSON.stringify(msj));
let tarjeta = (await q(`select texto, pista, id from mensajes where id = $1`, [r.tarjeta]))[0];
comprobar('antes va la tarjeta con la canción de la historia y la marca «historia»',
  tarjeta && tarjeta.id < r.mensaje && tarjeta.pista.video_id === 'aaaaaaaaaaa' && tarjeta.pista.clave === 'yt:aaaaaaaaaaa'
  && tarjeta.pista.historia?.id === idA && tarjeta.pista.historia?.inicio === h.inicio, JSON.stringify(tarjeta));
r = await uno(`select responder_historia($1, $2)`, [idA, 'Me encanta esta canción\r\n\n\n\n¿la vamos a ver?']);
comprobar('responder con un mensaje usa el mismo chat', (await q(`select count(distinct chat)::int as n from mensajes`))[0].n === 1);
comprobar('y no repite la tarjeta de la misma historia', r.tarjeta === null && (await uno(`select count(*)::int from mensajes where pista is not null`)) === 1);
comprobar('el mensaje queda limpio', (await uno(`select texto from mensajes where id = $1`, [r.mensaje])) === 'Me encanta esta canción\n\n¿la vamos a ver?');
comprobar('beto lo ve en sus chats', (await uno(`select count(*)::int from mis_chats()`)) === 1);
await como('ana');
const chats = await q(`select * from mis_chats()`);
comprobar('a ana le llega como mensaje sin leer', chats.length === 1 && chats[0].sin_leer === 3 && chats[0].usuario === 'beto', JSON.stringify(chats));
await falla('nadie responde a lo suyo', () => q(`select responder_historia($1, 'hola')`, [idA]), /propia/);
await como('beto');
await falla('vacío no se manda', () => q(`select responder_historia($1, '   ')`, [idA]), /Escribe algo/);
await como('fan');
await falla('un extraño no responde (aunque la vea)', () => q(`select responder_historia($1, 'hola')`, [idA]), /Solo sus amigos/);
await como('ana');
await q(`select bloquear($1)`, [personas.beto]);
await como('beto');
await falla('con bloqueo no se responde', () => q(`select responder_historia($1, 'hola')`, [idB]), /Solo sus amigos/);
await como('ana');
await q(`select desbloquear($1)`, [personas.beto]);
await como('eva');
let topeR = null;
for (let i = 0; i < 31; i++) {
  try { await q(`select responder_historia($1, $2)`, [idA, 'r' + i]); }
  catch (e) { topeR = { i, m: e.message }; await volver(); break; }
}
comprobar('como mucho 30 respuestas por hora', topeR && topeR.i === 30 && /seguidas/.test(topeR.m), JSON.stringify(topeR));

// ================================================================ 5. borrar, caducar y topes
console.log('Borrar, caducar y topes');
await como('beto');
comprobar('nadie borra la historia de otro', (await uno(`select borrar_historia($1)`, [idB])) === false);
await como('ana');
comprobar('la dueña borra la suya', (await uno(`select borrar_historia($1)`, [idB])) === true);
comprobar('y ya no está', (await de('ana')).total === 1);
await admin();
await q(`update historias set vence = now() - interval '1 minute' where user_id = $1`, [personas.beto]);
await como('ana');
comprobar('una historia caducada ya no se ve', (await de('beto')).total === 0);
comprobar('ni sale en la fila', !(await uno(`select historias_amigos()`)).some((x) => x.usuario === 'beto'));
await como('ana');
await falla('responder a una caducada', async () => {
  await admin(); const id = await uno(`select id from historias where user_id = $1 limit 1`, [personas.beto]);
  await como('ana'); await q(`select responder_historia($1, 'hola')`, [id]);
}, /ya no está/);
await como('beto');
await publicar('ggggggggggg');
await admin();
comprobar('al publicar, lo caducado de uno se borra', (await uno(`select count(*)::int from historias where user_id = $1`, [personas.beto])) === 1);
// tope de activas
await como('eva');
let tope = null;
for (let i = 0; i < 11; i++) {
  try { await publicar('hhhhhhhhhh' + (i % 10)); }
  catch (e) { tope = { i, m: e.message }; await volver(); break; }
}
comprobar('como mucho 10 activas a la vez', tope && tope.i === 10 && /10 historias activas/.test(tope.m), JSON.stringify(tope));
// tope diario: borrar no regala más
const misIds = (await de('eva')).historias.map((x) => x.id);
for (const id of misIds) await q(`select borrar_historia($1)`, [id]);
tope = null;
for (let i = 0; i < 11; i++) {
  try { await publicar('iiiiiiiiii' + (i % 10)); if (i % 2 === 1) for (const x of (await de('eva')).historias) await q(`select borrar_historia($1)`, [x.id]); }
  catch (e) { tope = { i, m: e.message }; await volver(); break; }
}
comprobar('como mucho 20 al día aunque se borren', tope && tope.i === 10 && /muchas historias/.test(tope.m), JSON.stringify(tope));

// ================================================================ permisos y compatibilidad
console.log('Permisos');
await admin();
for (const f of ['historia_letra_limpia(jsonb)', 'historia_visible(public.historias)', 'historia_json(public.historias)', 'historias_grupo(uuid)']) {
  comprobar('ayuda interna cerrada: ' + f, (await uno(`select has_function_privilege('authenticated', 'public.${f}', 'execute')`)) === false);
}
for (const f of ['historias_de(text)', 'historias_amigos()', 'publicar_historia(jsonb, integer, text, text, text, jsonb)', 'responder_historia(bigint, text)', 'ver_historia(bigint)']) {
  comprobar('anon no llama ' + f, (await uno(`select has_function_privilege('anon', 'public.${f}', 'execute')`)) === false);
  comprobar('authenticated sí llama ' + f, (await uno(`select has_function_privilege('authenticated', 'public.${f}', 'execute')`)) === true);
}
comprobar('perfil_social sigue igual (no se tocó)', (await uno(`select count(*)::int from pg_proc where proname = 'perfil_social'`)) === 1);
await como('beto');
comprobar('las notas siguen funcionando', (await uno(`select publicar_nota($1::jsonb, 'hola')`, [cancion('jjjjjjjjjjj')]))?.texto === 'hola');
await admin();
await q(`delete from auth.users where id = $1`, [personas.ana]);
comprobar('al borrar una cuenta se van sus historias y sus vistas',
  (await uno(`select (select count(*) from historias where user_id = $1)
                   + (select count(*) from historias_vistas where quien = $1)
                   + (select count(*) from historias_dia where user_id = $1)`, [personas.ana])) == 0);

console.log(`\n${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
