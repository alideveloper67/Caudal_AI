// Pruebas de supabase/cancion_perfil_donador.sql sobre PGlite: la canción de fondo del perfil del donador.
//
//   node supabase/pruebas/cancion_perfil_donador.prueba.mjs
//
// Carga lo que va antes y ejecuta el archivo nuevo DOS veces (idempotencia). Revisa: solo donadores, el
// tramo (≤ 30 s), canciones de YouTube y de la Comunidad (nunca archivos), bloqueos, perfil privado y anon.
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
for (const f of ['esquema.sql', 'social.sql', 'listas.sql', 'listas_perfil.sql', 'premium.sql',
  'perfil_portada.sql', 'donadores_extra.sql', 'donadores_beneficios.sql', 'titulo_moderador.sql',
  'cancion_perfil_donador.sql', 'cancion_perfil_donador.sql']) {
  try { await db.exec(sql(f)); } catch (e) { console.log('Al cargar ' + f + ': ' + e.message); process.exit(2); }
}

let ok = 0, mal = 0;
function comprobar(nombre, cond, detalle = '') {
  if (cond) ok++; else { mal++; console.log('  FALLA: ' + nombre + (detalle ? '  -> ' + detalle : '')); }
}
const personas = {};
async function nuevaPersona(usuario) {
  const r = await db.query(
    `insert into auth.users (id, email, raw_user_meta_data)
     values (gen_random_uuid(), $1, jsonb_build_object('usuario', $2::text, 'nombre', $2::text)) returning id`,
    [usuario + '@prueba.test', usuario]);
  personas[usuario] = r.rows[0].id;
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
const titulo = (u, clave, vence = null) => comoAdmin(() => q(
  `insert into titulos_especiales (user_id, titulo, nombre, vence) values ($1, $2, $2, $3)
   on conflict (user_id, titulo) do update set vence = excluded.vence`, [personas[u], clave, vence]));
const guardado = (u) => comoAdmin(async () => (await q(
  `select cancion_perfil as c, cancion_perfil_inicio as i, cancion_perfil_largo as l from perfiles where id = $1`,
  [personas[u]]))[0]);
const amistad = (a, b) => comoAdmin(() => q(
  `insert into amistades (de, para, estado, respondido) values ($1, $2, 'aceptada', now())`, [personas[a], personas[b]]));
const mia = (c, i, l) => q(
  `update perfiles set cancion_perfil = $1::jsonb, cancion_perfil_inicio = $2, cancion_perfil_largo = $3 where id = auth.uid()`,
  [c === null ? null : JSON.stringify(c), i, l]);

for (const u of ['dona', 'normal', 'ana', 'beto', 'prueba', 'mode', 'nino', 'artista', 'privado'])
  await nuevaPersona(u);
await comoAdmin(() => q(`update perfiles set fecha_nacimiento = date '1990-01-01', perfil_publico = true where id <> $1`,
  [personas.nino]));
await comoAdmin(() => q(`update perfiles set fecha_nacimiento = (now() - interval '12 years')::date, perfil_publico = true
  where id = $1`, [personas.nino]));
await titulo('dona', 'donador_caudal');
await titulo('nino', 'donador_caudal');
await titulo('privado', 'donador_caudal');
await titulo('mode', 'moderador_caudal');
// canciones de la Comunidad: una publicada y una en revisión
const subida = await comoAdmin(async () => (await q(
  `insert into canciones_subidas (user_id, titulo, artista, duracion, ruta, portada, estado)
   values ($1::uuid, 'Canción del barrio', 'Los Artistas', 200, $1::text || '/a.mp3', $1::text || '/a.jpg', 'publicada') returning id`,
  [personas.artista]))[0].id);
const pendiente = await comoAdmin(async () => (await q(
  `insert into canciones_subidas (user_id, titulo, duracion, ruta, portada, estado)
   values ($1::uuid, 'Aún no', 100, $1::text || '/b.mp3', $1::text || '/b.jpg', 'pendiente') returning id`, [personas.artista]))[0].id);

const yt = { video_id: 'dQw4w9WgXcQ', titulo: 'Una canción', artista: 'Alguien', miniatura: 'https://i.ytimg.com/x.jpg', sobra: 'x' };

// ================================================================ guardar
console.log('Guardar');
let g = await guardado('normal');
comprobar('todos empiezan sin canción, desde 0 y 20 s', g.c === null && g.i === 0 && g.l === 20, JSON.stringify(g));

await como('dona');
await mia(yt, 42, 25);
g = await guardado('dona');
comprobar('el donador guarda una canción de YouTube (solo sus claves)',
  g.c && g.c.video_id === 'dQw4w9WgXcQ' && g.c.titulo === 'Una canción' && !('sobra' in g.c) && g.i === 42 && g.l === 25,
  JSON.stringify(g));
await mia(yt, 42, 90);
comprobar('el tramo nunca pasa de 30 s', (await guardado('dona')).l === 30);
await mia(yt, -10, 1);
g = await guardado('dona');
comprobar('el inicio no baja de 0 y el tramo no baja de 5 s', g.i === 0 && g.l === 5, JSON.stringify(g));
await mia({ titulo: 'Mi archivo', archivo: 'C:/musica/x.mp3' }, 10, 20);
comprobar('un archivo del teléfono (sin video ni Comunidad) se descarta y queda la de antes',
  (await guardado('dona')).c.video_id === 'dQw4w9WgXcQ');
await mia({ video_id: 'no vale!!', titulo: 'x' }, 10, 20);
comprobar('un video_id raro se descarta', (await guardado('dona')).c.video_id === 'dQw4w9WgXcQ');
await mia({ subida_id: pendiente, titulo: 'x' }, 10, 20);
comprobar('una canción de la Comunidad sin publicar se descarta', (await guardado('dona')).c.video_id === 'dQw4w9WgXcQ');
await mia({ subida_id: subida, titulo: 'Título falso', artista: 'Otro' }, 30, 30);
g = await guardado('dona');
comprobar('una canción publicada de la Comunidad se guarda con su título de verdad',
  g.c && g.c.subida_id === subida && g.c.titulo === 'Canción del barrio' && g.c.artista === 'Los Artistas' && !('video_id' in g.c),
  JSON.stringify(g));
await mia({ subida_id: subida }, 500, 30);
g = await guardado('dona');
comprobar('en la Comunidad el tramo empieza dentro de la canción', g.i === 170, JSON.stringify(g));
await mia(null, 0, 20);
comprobar('null la quita', (await guardado('dona')).c === null);
await mia(yt, 15, 20);
let mio = await uno(`select mi_cancion_perfil()`);
comprobar('mi_cancion_perfil dice lo guardado y que puede', mio && mio.cancion.video_id === yt.video_id && mio.inicio === 15
  && mio.largo === 20 && mio.puede === true, JSON.stringify(mio));

await como('normal');
await mia(yt, 10, 20);
g = await guardado('normal');
comprobar('sin beneficios no se escribe', g.c === null && g.i === 0 && g.l === 20, JSON.stringify(g));
mio = await uno(`select mi_cancion_perfil()`);
comprobar('mi_cancion_perfil de quien no dona: no puede', mio && mio.cancion === null && mio.puede === false, JSON.stringify(mio));
await q(`update perfiles set nombre = 'Normal Dos' where id = auth.uid()`);
comprobar('y el resto del perfil se guarda igual',
  (await comoAdmin(() => uno(`select nombre from perfiles where id = $1`, [personas.normal]))) === 'Normal Dos');

await titulo('prueba', 'invitado_caudal', new Date(Date.now() + 3 * 864e5).toISOString());
await como('prueba');
await mia(yt, 5, 10);
comprobar('con un pase de prueba vigente también se puede', (await guardado('prueba')).c?.video_id === yt.video_id);
await como('mode');
await mia(yt, 5, 10);
comprobar('el título de moderador también cuenta (es_premium)', (await guardado('mode')).c?.video_id === yt.video_id);
for (const u of ['nino', 'privado']) { await como(u); await mia(yt, 60, 30); }
await comoAdmin(() => q(`update perfiles set perfil_publico = false where id = $1`, [personas.privado]));

// la restricción: aunque se apague el disparador, nada raro entra
await admin();
let fallo = '';
try {
  await q(`alter table perfiles disable trigger perfil_cancion_validar`);
  try { await q(`update perfiles set cancion_perfil_largo = 45 where id = $1`, [personas.dona]); } catch (e) { fallo = e.message; }
  comprobar('sin el disparador, la restricción rechaza un tramo de más de 30 s', /perfil_cancion_forma/.test(fallo), fallo);
  fallo = '';
  try { await q(`update perfiles set cancion_perfil = '{"archivo": "x.mp3"}' where id = $1`, [personas.dona]); } catch (e) { fallo = e.message; }
  comprobar('y una canción sin video ni Comunidad', /perfil_cancion_forma/.test(fallo), fallo);
} finally {
  await q(`alter table perfiles enable trigger perfil_cancion_validar`);
}

// ================================================================ quién la oye
console.log('Quién la oye');
await como('ana');
let v = await uno(`select cancion_perfil_donador('dona')`);
comprobar('quien visita un perfil público la recibe con su tramo',
  v && v.cancion.video_id === yt.video_id && v.inicio === 15 && v.largo === 20, JSON.stringify(v));
comprobar('el usuario se limpia (mayúsculas y espacios)', (await uno(`select cancion_perfil_donador('  DONA ')`))?.inicio === 15);
comprobar('un usuario que no existe: null', (await uno(`select cancion_perfil_donador('nadie')`)) === null);
comprobar('sin canción: null', (await uno(`select cancion_perfil_donador('normal')`)) === null);
await como('dona');
comprobar('la persona oye la suya', (await uno(`select cancion_perfil_donador('dona')`))?.largo === 20);

// perfil privado: solo amigos
await como('ana');
comprobar('en un perfil privado, quien no es amigo no la oye', (await uno(`select cancion_perfil_donador('privado')`)) === null);
await amistad('privado', 'ana');
comprobar('sus amigos sí', (await uno(`select cancion_perfil_donador('privado')`))?.largo === 30);
// un menor con perfil público: solo amigos (como el fondo animado)
comprobar('la de un menor no la oye quien no es su amigo', (await uno(`select cancion_perfil_donador('nino')`)) === null);
await amistad('nino', 'beto');
await como('beto');
comprobar('la de un menor sí la oyen sus amigos', (await uno(`select cancion_perfil_donador('nino')`))?.largo === 30);

// bloqueos
await como('dona');
await q(`select bloquear($1)`, [personas.ana]);
await como('ana');
comprobar('con bloqueo (lo bloquearon) no la oye', (await uno(`select cancion_perfil_donador('dona')`)) === null);
await como('dona');
await q(`select desbloquear($1)`, [personas.ana]);
await como('ana');
await q(`select bloquear($1)`, [personas.dona]);
comprobar('con bloqueo (bloqueó él) tampoco', (await uno(`select cancion_perfil_donador('dona')`)) === null);
await q(`select desbloquear($1)`, [personas.dona]);
comprobar('al desbloquear se vuelve a oír', (await uno(`select cancion_perfil_donador('dona')`))?.inicio === 15);

// beneficios vencidos: lo guardado se conserva pero no suena; vuelve al volver a donar
await titulo('dona', 'donador_caudal', new Date(Date.now() - 864e5).toISOString());
comprobar('sin beneficios vigentes no suena', (await uno(`select cancion_perfil_donador('dona')`)) === null);
await como('dona');
await mia({ video_id: 'otroVideo1', titulo: 'Otra' }, 3, 9);
g = await guardado('dona');
comprobar('y no se puede cambiar, pero se conserva', g.c.video_id === yt.video_id && g.i === 15 && g.l === 20, JSON.stringify(g));
await titulo('dona', 'donador_caudal', null);
await como('ana');
comprobar('al volver a donar, vuelve a sonar', (await uno(`select cancion_perfil_donador('dona')`))?.cancion?.video_id === yt.video_id);

// la Comunidad: llega lista para sonar, desaparece si la retiran y respeta el bloqueo con su autor
await como('dona');
await mia({ subida_id: subida }, 20, 30);
await como('ana');
v = await uno(`select cancion_perfil_donador('dona')`);
comprobar('la de la Comunidad llega con su audio, su portada y quién la subió',
  v && v.cancion.subida_id === subida && v.cancion.audio.endsWith('/a.mp3') && v.cancion.portada.endsWith('/a.jpg')
  && v.cancion.duracion === 200 && v.cancion.subido_por === 'artista', JSON.stringify(v));
await como('artista');
await q(`select bloquear($1)`, [personas.ana]);
await como('ana');
comprobar('con bloqueo con quien subió la canción, no suena', (await uno(`select cancion_perfil_donador('dona')`)) === null);
await como('artista');
await q(`select desbloquear($1)`, [personas.ana]);
await comoAdmin(() => q(`update canciones_subidas set estado = 'retirada' where id = $1`, [subida]));
await como('ana');
comprobar('si la retiran de la Comunidad, deja de sonar', (await uno(`select cancion_perfil_donador('dona')`)) === null);
await comoAdmin(() => q(`update canciones_subidas set estado = 'publicada' where id = $1`, [subida]));
await como('dona');
await q(`update perfiles set bio = 'otra bio' where id = auth.uid()`);
comprobar('guardar otra cosa del perfil no toca la canción', (await guardado('dona')).c?.subida_id === subida);

// sin sesión
await anonimo();
fallo = '';
try { await q(`select cancion_perfil_donador('dona')`); } catch (e) { fallo = e.message; }
comprobar('anon no puede llamarla', /permission denied/.test(fallo), fallo);

// ================================================================ permisos
console.log('Permisos');
await admin();
for (const f of ['cancion_perfil_limpia(jsonb)', 'perfil_cancion_validar()']) {
  comprobar('nadie de fuera llama ' + f,
    (await uno(`select has_function_privilege('authenticated', 'public.${f}', 'execute')`)) === false
    && (await uno(`select has_function_privilege('anon', 'public.${f}', 'execute')`)) === false);
}
for (const f of ['cancion_perfil_donador(text)', 'mi_cancion_perfil()']) {
  comprobar(f + ': solo con sesión',
    (await uno(`select has_function_privilege('anon', 'public.${f}', 'execute')`)) === false
    && (await uno(`select has_function_privilege('authenticated', 'public.${f}', 'execute')`)) === true);
}
comprobar('un solo disparador (idempotente)',
  Number(await uno(`select count(*) from pg_trigger where tgname = 'perfil_cancion_validar'`)) === 1);
comprobar('una sola restricción', Number(await uno(`select count(*) from pg_constraint where conname = 'perfil_cancion_forma'`)) === 1);
// volver a aplicar no cambia nada de lo guardado
const antes = await guardado('dona');
await db.exec(sql('cancion_perfil_donador.sql'));
comprobar('volver a aplicar el archivo conserva lo guardado', JSON.stringify(await guardado('dona')) === JSON.stringify(antes));

console.log(`\n${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
