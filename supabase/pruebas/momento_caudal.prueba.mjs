// Pruebas de supabase/momento_caudal.sql sobre PGlite.
//
//   node supabase/pruebas/momento_caudal.prueba.mjs
//
// Carga todo lo que va antes y ejecuta el archivo nuevo DOS veces (se puede repetir sin romper).
// realtime.send se simula y anota cada ping. La hora del Momento se mueve a mano (como admin) para
// probar «todavía no», «a tiempo» y «tarde».
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { randomUUID } from 'node:crypto';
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
  'notificaciones_dispositivo.sql', 'notificaciones_v2.sql', 'seguidores.sql',
  'momento_caudal.sql', 'momento_caudal.sql']) {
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
async function comoAdmin(fn) { const yo = quienSoy; await admin(); const r = await fn(); quienSoy = yo; await volver(); return r; }
const amistad = (a, b) => comoAdmin(() => q(`insert into amistades (de, para, estado, respondido) values ($1, $2, 'aceptada', now())`,
  [personas[a], personas[b]]));
// la hora del Momento de hoy: `desplazamiento` respecto de ahora (p. ej. '-30 seconds', '+1 hour')
const horaHoy = (desplazamiento) => comoAdmin(async () => {
  await q(`select momento_hora(momento_dia_de(now()))`);
  await q(`update momento_dias set hora = now() + $1::interval, anunciado = null where dia = momento_dia_de(now())`, [desplazamiento]);
});
const cancion = (id) => JSON.stringify({ video_id: id, titulo: 'Canción ' + id, artista: 'Artista', miniatura: 'https://i.ytimg.com/vi/' + id + '/hq.jpg' });

// ana, beto, caro: amigos · dj: mayor público al que sigue ana · fan: extraño · nene: menor amigo de ana
// malo: amigo de ana que la bloquea
for (const u of ['ana', 'beto', 'caro', 'djmax', 'fan', 'malo']) await nuevaPersona(u);
await nuevaPersona('nene', menor);
await amistad('ana', 'beto'); await amistad('ana', 'caro'); await amistad('ana', 'nene'); await amistad('ana', 'malo');
await como('ana');
await uno(`select seguir('djmax')`);

// ================================================================ la hora es secreta
console.log('La hora es secreta');
const hoy = await comoAdmin(() => uno(`select momento_dia_de(now())::text`));
const h = await comoAdmin(() => uno(`select momento_hora(momento_dia_de(now()))`));
const enLima = await comoAdmin(() => uno(`select to_char($1::timestamptz at time zone 'America/Lima', 'HH24:MI')`, [h]));
comprobar('la hora sorteada cae entre 10:00 y 22:00 de Lima', enLima >= '10:00' && enLima < '22:00', enLima);
comprobar('se sortea una sola vez por día', (await comoAdmin(() => uno(`select momento_hora(momento_dia_de(now()))`))).getTime() === h.getTime());
const muestras = await comoAdmin(() => q(`select to_char(momento_hora(d::date) at time zone 'America/Lima', 'HH24:MI') as t
  from generate_series(current_date + 10, current_date + 70, interval '1 day') d`));
comprobar('60 días: todas entre 10:00 y 22:00', muestras.every((m) => m.t >= '10:00' && m.t < '22:00'), JSON.stringify(muestras.slice(0, 5)));
comprobar('y no siempre a la misma hora', new Set(muestras.map((m) => m.t)).size > 20);
await horaHoy('+1 hour');
await como('ana');
let e = await uno(`select momento_estado()`);
comprobar('antes de la hora: no activo', e.activo === false, JSON.stringify(e));
comprobar('antes de la hora no dice nada de cuándo', !('empezo' in e) && !('a_tiempo_hasta' in e) && !Object.keys(e).some((k) => /^(hora|empezo|a_tiempo_hasta|mio)$/.test(k)));
await falla('la app no lee la tabla de horas', () => q(`select * from momento_dias`), /permission denied/i);
await falla('la app no llama a momento_hora', () => q(`select momento_hora(current_date)`), /permission denied/i);
await falla('ni a momento_actual', () => q(`select * from momento_actual(now())`), /permission denied/i);
await falla('no se publica antes de la hora', () => q(`select momento_publicar($1::jsonb, '')`, [cancion('aaaaaaaaaaa')]), /todavía no llega/);
await anonimo();
await falla('sin sesión no se llama momento_estado', () => q(`select momento_estado()`), /permission denied/i);

// ================================================================ empieza: ping a todos
console.log('Empieza el Momento');
const tokens = {};
for (const u of ['ana', 'beto', 'caro']) {
  await como(u);
  tokens[u] = randomUUID();
  await q(`select registrar_dispositivo_aviso($1::uuid)`, [tokens[u]]);
}
const pingsTotal = () => comoAdmin(async () => Number(await uno(`select count(*) from realtime.enviados`)));
await horaHoy('-30 seconds');
const p0 = await pingsTotal();
await como('beto');
e = await uno(`select momento_estado()`);
comprobar('ya está activo', e.activo === true && e.dia === hoy, JSON.stringify(e));
comprobar('con la cuenta atrás de 2 minutos', e.a_tiempo_hasta - e.empezo === 120000 && e.ahora >= e.empezo);
const p1 = await pingsTotal();
comprobar('al empezar se manda el ping a todos los dispositivos', p1 - p0 === 3, `${p1 - p0}`);
await uno(`select momento_estado()`);
comprobar('el anuncio sale una sola vez', (await pingsTotal()) === p1);
comprobar('momento_tic (pg_cron) tampoco repite', await comoAdmin(async () => { await q(`select momento_tic()`); return true; }) && (await pingsTotal()) === p1);

// ================================================================ publicar
console.log('Publicar');
await comoAdmin(() => q(`insert into momento_rachas (user_id, racha, mejor, ultimo_dia) values ($1, 4, 6, momento_dia_de(now()) - 1)`, [personas.ana]));
await como('ana');
let f = await uno(`select momento_feed()`);
comprobar('antes de publicar, el feed está bloqueado', f.bloqueado === true && f.momentos.length === 0, JSON.stringify(f));
await falla('sin canción no se publica', () => q(`select momento_publicar('{}'::jsonb, '')`), /Elige una canción/);
let m = await uno(`select momento_publicar($1::jsonb, $2)`, [cancion('aaaaaaaaaaa'), '  Lo que   suena en la oficina ' + 'x'.repeat(100)]);
comprobar('publicado a tiempo', m.tarde === false && m.es_mio === true && m.cancion.video_id === 'aaaaaaaaaaa', JSON.stringify(m));
comprobar('el texto se limpia y se corta a 80', m.texto.startsWith('Lo que suena en la oficina') && m.texto.length === 80);
comprobar('la racha sigue: 4 → 5', m.racha === 5, JSON.stringify(m.racha));
comprobar('caduca a las 24 h', Math.abs(new Date(m.vence) - new Date(m.creado) - 86400000) < 2000);
await falla('un solo Momento por día', () => q(`select momento_publicar($1::jsonb, '')`, [cancion('bbbbbbbbbbb')]), /Ya compartiste/);
e = await uno(`select momento_estado()`);
comprobar('el estado trae el mío', e.mio && e.mio.id === m.id && e.racha === 5 && e.mejor === 6, JSON.stringify(e));

await horaHoy('-10 minutes');
await como('beto');
f = await uno(`select momento_feed()`);
comprobar('beto aún no publica: ve cuántos hay pero no cuáles', f.bloqueado === true && f.cuantos === 1 && f.momentos.length === 0
  && f.quienes.length === 1 && f.quienes[0].usuario === 'ana', JSON.stringify(f));
await falla('sin publicar no se da me gusta', () => q(`select momento_me_gusta($1, true)`, [m.id]), /Comparte tu Momento/);
const mb = await uno(`select momento_publicar($1::jsonb, 'tarde pero seguro')`, [cancion('ccccccccccc')]);
comprobar('pasados los 2 minutos sale «tarde»', mb.tarde === true && mb.retraso_s >= 590, JSON.stringify(mb));
comprobar('primera racha: 1', mb.racha === 1);
f = await uno(`select momento_feed()`);
comprobar('tras publicar, beto ve el de ana', f.bloqueado === false && f.momentos.length === 1 && f.momentos[0].usuario === 'ana', JSON.stringify(f));
let ml = await uno(`select momento_me_gusta($1, true)`, [m.id]);
comprobar('me gusta', ml.me_gusta === true && ml.total_likes === 1 && !('personas' in ml), JSON.stringify(ml));
ml = await uno(`select momento_me_gusta($1, true)`, [m.id]);
comprobar('dos veces no duplica', ml.total_likes === 1);
await falla('no a mi propio Momento', () => q(`select momento_me_gusta($1, true)`, [mb.id]), /propio/);

// ================================================================ quién ve qué
console.log('Quién ve qué');
await como('djmax');
const md = await uno(`select momento_publicar($1::jsonb, 'desde la cabina')`, [cancion('ddddddddddd')]);
await como('nene');
const mn = await uno(`select momento_publicar($1::jsonb, 'colegio')`, [cancion('nnnnnnnnnnn')]);
await como('nene');
ml = await uno(`select momento_me_gusta($1, true)`, [m.id]);
comprobar('el menor amigo da me gusta', ml.total_likes === 2);
await como('fan');
await uno(`select momento_publicar($1::jsonb, '')`, [cancion('fffffffffff')]);
f = await uno(`select momento_feed()`);
comprobar('un extraño no ve nada (ni amigos ni seguidos)', f.momentos.length === 0 && f.cuantos === 0, JSON.stringify(f));
await falla('ni puede dar me gusta', () => q(`select momento_me_gusta($1, true)`, [m.id]), /ya no está/);
await uno(`select seguir('djmax')`);
f = await uno(`select momento_feed()`);
comprobar('al seguir al DJ ve su Momento', f.momentos.length === 1 && f.momentos[0].usuario === 'djmax');
await como('ana');
f = await uno(`select momento_feed()`);
const vistos = f.momentos.map((x) => x.usuario).sort();
comprobar('ana ve amigos (también el menor) y a quien sigue', JSON.stringify(vistos) === JSON.stringify(['beto', 'djmax', 'nene']), JSON.stringify(vistos));
await como('ana');
e = await uno(`select momento_estado()`);
comprobar('el dueño ve quién le dio me gusta', e.mio.personas.map((x) => x.usuario).sort().join() === 'beto,nene', JSON.stringify(e.mio.personas));
// bloqueo
await como('malo');
await uno(`select momento_publicar($1::jsonb, '')`, [cancion('mmmmmmmmmmm')]);
await uno(`select momento_me_gusta($1, true)`, [m.id]);
await comoAdmin(() => q(`insert into bloqueos (quien, a) values ($1, $2)`, [personas.malo, personas.ana]));
await como('ana');
f = await uno(`select momento_feed()`);
comprobar('con bloqueo no se ve su Momento', !f.momentos.some((x) => x.usuario === 'malo'));
e = await uno(`select momento_estado()`);
comprobar('ni su me gusta cuenta', e.mio.total_likes === 2 && !e.mio.personas.some((x) => x.usuario === 'malo'), JSON.stringify(e.mio));
await como('malo');
await falla('el bloqueado no da me gusta', () => q(`select momento_me_gusta($1, true)`, [m.id]), /ya no está/);
// un menor que sigue al DJ le da me gusta: cuenta, pero el DJ (que no es su amigo) no ve quién es
await como('nene');
await uno(`select seguir('djmax')`);
await uno(`select momento_me_gusta($1, true)`, [md.id]);
await como('djmax');
e = await uno(`select momento_estado()`);
comprobar('el DJ no ve al menor desconocido entre sus me gusta', e.mio.id === md.id && e.mio.total_likes === 1
  && !e.mio.personas.some((x) => x.usuario === 'nene'), JSON.stringify(e.mio));

// ================================================================ racha en el perfil
console.log('Racha');
await como('beto');
let r = await uno(`select momento_racha_de('ana')`);
comprobar('la racha de ana', r.racha === 5 && r.mejor === 6 && r.hoy === true, JSON.stringify(r));
await como('fan');
comprobar('un extraño no ve la racha de un menor', (await uno(`select momento_racha_de('nene')`)) === null);
comprobar('pero sí la del DJ público', (await uno(`select momento_racha_de('djmax')`)).racha === 1);
await comoAdmin(() => q(`update momento_rachas set ultimo_dia = momento_dia_de(now()) - 2 where user_id = $1`, [personas.djmax]));
comprobar('si se salta un día, la racha se corta', (await uno(`select momento_racha_de('djmax')`)).racha === 0);

// ================================================================ borrar y caducar
console.log('Borrar y caducar');
await como('nene');
comprobar('borrar el mío', (await uno(`select momento_borrar()`)) === true);
await como('ana');
f = await uno(`select momento_feed()`);
comprobar('ya no sale', !f.momentos.some((x) => x.id === mn.id));
await comoAdmin(() => q(`update momentos set vence = now() - interval '1 minute' where id = $1`, [mb.id]));
f = await uno(`select momento_feed()`);
comprobar('a las 24 h caduca', !f.momentos.some((x) => x.id === mb.id));
await falla('no se reacciona a uno caducado', () => q(`select momento_me_gusta($1, true)`, [mb.id]), /ya no está/);

// ================================================================ permisos
console.log('Permisos');
await admin();
for (const fn of ['momento_estado()', 'momento_publicar(jsonb, text)', 'momento_feed()', 'momento_me_gusta(bigint, boolean)',
  'momento_borrar()', 'momento_racha_de(text)']) {
  comprobar('anon no llama ' + fn, (await uno(`select has_function_privilege('anon', 'public.${fn}', 'execute')`)) === false);
  comprobar('authenticated sí llama ' + fn, (await uno(`select has_function_privilege('authenticated', 'public.${fn}', 'execute')`)) === true);
}
for (const fn of ['momento_hora(date)', 'momento_actual(timestamptz)', 'momento_anunciar(timestamptz)', 'momento_tic()',
  'momento_json(public.momentos)']) {
  comprobar('nadie de fuera llama ' + fn, (await uno(`select has_function_privilege('authenticated', 'public.${fn}', 'execute')`)) === false);
}
for (const t of ['momentos', 'momentos_likes', 'momento_rachas', 'momento_dias']) {
  comprobar('RLS en ' + t, (await uno(`select relrowsecurity from pg_class where relname = $1`, [t])) === true);
}

console.log(`\n${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
