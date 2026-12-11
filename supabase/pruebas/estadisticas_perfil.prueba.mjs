// Pruebas de supabase/estadisticas_perfil.sql («Su música esta semana» en el perfil) sobre PGlite.
//
//   node supabase/pruebas/estadisticas_perfil.prueba.mjs
//
// Carga lo que va antes y ejecuta estadisticas_perfil.sql DOS veces (se puede repetir sin romper); al
// final lo ejecuta otra vez con datos dentro y comprueba que no se pierde nada.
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
  'notificaciones_dispositivo.sql', 'notificaciones_v2.sql', 'historias.sql', 'likes_respuestas.sql',
  'mascotas_propias.sql', 'retos_dj.sql', 'etiquetas_y_respuestas.sql', 'moderadores_modulos.sql', 'disenos_historias_notas.sql',
  'seguidores.sql', 'juegos_musicales.sql', 'chat_musical.sql',
  'estadisticas_perfil.sql', 'estadisticas_perfil.sql']) {
  try { await db.exec(sql(f)); } catch (e) { console.log('Al cargar ' + f + ': ' + e.message); process.exit(2); }
}

let ok = 0, mal = 0;
function comprobar(nombre, cond, detalle = '') {
  if (cond) ok++; else { mal++; console.log('  FALLA: ' + nombre + (detalle ? '  -> ' + detalle : '')); }
}
const personas = {};
async function nuevaPersona(usuario, { menor = false, publico = true } = {}) {
  const r = await db.query(
    `insert into auth.users (id, email, raw_user_meta_data)
     values (gen_random_uuid(), $1, jsonb_build_object('usuario', $2::text, 'nombre', $2::text)) returning id`,
    [usuario + '@prueba.test', usuario]);
  personas[usuario] = r.rows[0].id;
  await db.query(`update public.perfiles set fecha_nacimiento = ${menor ? `(current_date - interval '15 years')::date` : `'1990-05-05'::date`},
                  perfil_publico = $2 where id = $1`, [r.rows[0].id, publico && !menor]);
  // de mayor, el perfil nace público (perfil_publico_defecto.sql): cerrarlo es «elegir»
  await db.query(`update public.perfiles set perfil_publico = $2 where id = $1`, [r.rows[0].id, publico && !menor]);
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

const amigos = (x, y) => comoAdmin(() => q(`insert into amistades (de, para, estado, respondido) values ($1, $2, 'aceptada', now())`,
  [personas[x], personas[y]]));
const seguir = (x, y) => comoAdmin(() => q(`insert into seguidores (quien, a) values ($1, $2) on conflict do nothing`, [personas[x], personas[y]]));
const bloquear = (x, y) => comoAdmin(() => q(`insert into bloqueos (quien, a) values ($1, $2) on conflict do nothing`, [personas[x], personas[y]]));
const nivel = (u, n) => comoAdmin(() => q(`update perfiles set ver_estadisticas = $2 where id = $1`, [personas[u], n]));
const olvidarCache = () => comoAdmin(() => q(`delete from estadisticas_cache`));

// Una escucha «hace N días» (día de Lima, al mediodía + k·5 minutos); las de hoy, hace (k+1)·5 minutos.
async function escucha(u, clave, datos, diasAtras, k = 0) {
  await comoAdmin(() => q(
    `insert into escuchas (user_id, clave, datos, fecha) values ($1, $2, $3::jsonb,
       case when $4::int = 0 then now() - ($5::int + 1) * interval '5 minutes'
            else ((((now() at time zone 'America/Lima')::date - $4::int) + time '12:00') + $5::int * interval '5 minutes')
                 at time zone 'America/Lima' end)`,
    [personas[u], clave, JSON.stringify(datos), diasAtras, k]));
}
const V = (n) => ('v' + String(n).padStart(10, '0'));
const bb = (n, titulo) => ({ titulo, artista: 'Bad Bunny', duracion: 200, video_id: V(n) });
const ver = async (usuario) => (await q(`select perfil_estadisticas($1) r`, [usuario]))[0].r;

// ---------------------------------------------------------------- personas
for (const u of ['ana', 'beto', 'carla', 'dani', 'eva', 'fito']) await nuevaPersona(u);
await nuevaPersona('memo', { menor: true });
await nuevaPersona('pri', { publico: false });
await amigos('ana', 'beto');
await amigos('ana', 'memo');
await amigos('beto', 'eva');
await amigos('beto', 'fito');
await amigos('beto', 'memo');
await amigos('beto', 'pri');
await seguir('carla', 'ana');

// ana: Bad Bunny hoy, ayer y anteayer (3 días seguidos), más Karol G la semana pasada y cosas que no cuentan
await escucha('ana', 'yt:' + V(1), bb(1, 'Monaco'), 0, 0);
await escucha('ana', 'yt:' + V(1), bb(1, 'Monaco'), 0, 1);
await escucha('ana', 'yt:' + V(2), bb(2, 'Tití me preguntó'), 1, 0);
await escucha('ana', 'yt:' + V(1), bb(1, 'Monaco'), 2, 0);
await escucha('ana', 'yt:' + V(3), { titulo: 'Provenza', artista: 'Karol G', duracion: '3:20' }, 9, 0);
await escucha('ana', 'yt:' + V(3), { titulo: 'Provenza', artista: 'Karol G', duracion: '3:20' }, 9, 1);
// archivos propios: nunca cuentan (aunque se llamen como algo de YouTube)
await escucha('ana', 'arch:/sdcard/Music/mi_diario_secreto.mp3', { titulo: 'mi_diario_secreto', artista: 'Yo' }, 0, 3);
await escucha('ana', 'loc:12', { titulo: 'Nota de voz', artista: 'Yo' }, 0, 4);
await escucha('ana', 'yt:corto', { titulo: 'Clave rara', artista: 'Yo' }, 0, 5);
// canciones de la Comunidad: la publicada cuenta, la retirada no
const subida = await comoAdmin(async () => (await q(
  `insert into canciones_subidas (user_id, titulo, artista, duracion, ruta, portada, estado)
   values ($1::uuid, 'Canción del barrio', 'Los Vecinos', 150, $1::text || '/a.mp3', $1::text || '/a.jpg', 'publicada') returning id`,
  [personas.fito]))[0].id);
const retirada = await comoAdmin(async () => (await q(
  `insert into canciones_subidas (user_id, titulo, artista, duracion, ruta, portada, estado)
   values ($1::uuid, 'Retirada', 'Nadie', 150, $1::text || '/b.mp3', $1::text || '/b.jpg', 'retirada') returning id`,
  [personas.fito]))[0].id);
await escucha('ana', 'sub:' + subida, { titulo: 'lo que diga la app', artista: 'x' }, 3, 0);
await escucha('ana', 'sub:' + retirada, { titulo: 'Retirada', artista: 'Nadie' }, 3, 1);

// ---------------------------------------------------------------- el dueño ve lo suyo
await como('ana');
let r = await ver('ana');
comprobar('el dueño ve sus estadísticas', r && r.es_mio === true, JSON.stringify(r));
comprobar('el dueño ve su ajuste (por defecto Amigos)', r.nivel === 'amigos' && r.menor === false, JSON.stringify([r.nivel, r.menor]));
comprobar('racha por artista: 3 días con Bad Bunny', r.racha_artista && r.racha_artista.nombre === 'Bad Bunny' && r.racha_artista.dias === 3,
  JSON.stringify(r.racha_artista));
comprobar('artista de la semana: Bad Bunny', r.artista && r.artista.nombre === 'Bad Bunny' && r.artista.veces === 4, JSON.stringify(r.artista));
comprobar('canción de la semana: Monaco (3 veces)', r.cancion && r.cancion.titulo === 'Monaco' && r.cancion.veces === 3
  && r.cancion.clave === 'yt:' + V(1), JSON.stringify(r.cancion));
comprobar('racha de días con música: 4 (hoy, ayer, anteayer y hace 3 con la Comunidad)', r.racha_dias === 4, String(r.racha_dias));
comprobar('7 días en el gráfico', Array.isArray(r.semana.dias) && r.semana.dias.length === 7);
// hoy: Monaco (200 s, pero solo 5 min hasta la siguiente = 200) ×2; ayer 200; anteayer 200; hace 3: subida 150
comprobar('minutos de la semana (aprox.)', r.semana.minutos === Math.floor((200 * 4 + 150) / 60), String(r.semana.minutos));
comprobar('minutos de la semana anterior (Karol G, «3:20» = 200 s)', r.semana.minutos_anterior === Math.floor(400 / 60),
  String(r.semana.minutos_anterior));
comprobar('escuchas de la semana: 5 (sin archivos propios ni la subida retirada)', r.semana.escuchas === 5, String(r.semana.escuchas));
comprobar('el último día del gráfico es hoy con minutos', r.semana.dias[6].minutos === Math.floor(400 / 60), JSON.stringify(r.semana.dias[6]));
comprobar('géneros: urbano primero', r.generos.length >= 1 && r.generos[0].genero === 'urbano' && r.generos[0].nombre === 'Urbano',
  JSON.stringify(r.generos));
comprobar('hora favorita con datos', r.hora && Number.isInteger(r.hora.hora) && r.hora.veces >= 3, JSON.stringify(r.hora));
const texto = JSON.stringify(r);
comprobar('ningún archivo propio sale', !/diario_secreto|Nota de voz|sdcard|arch:|loc:/.test(texto));
comprobar('la subida retirada no sale', !texto.includes(retirada));

// la Comunidad: con los datos publicados, no con los que mandó la app
await comoAdmin(() => q(`update perfiles set ver_estadisticas = 'amigos' where id = $1`, [personas.ana]));
await escucha('beto', 'sub:' + subida, { titulo: 'lo que diga la app', artista: 'x' }, 0, 0);
await como('beto');
r = await ver('beto');
comprobar('canción de la Comunidad con sus datos publicados', r.cancion && r.cancion.titulo === 'Canción del barrio'
  && r.cancion.artista === 'Los Vecinos' && r.cancion.ruta && r.cancion.subida_id === subida, JSON.stringify(r.cancion));

// solo archivos propios: nada que mostrar
await escucha('dani', 'arch:/sdcard/x.mp3', { titulo: 'x', artista: 'y' }, 0, 0);
await como('dani');
r = await ver('dani');
comprobar('con solo archivos propios no hay nada', r.semana.escuchas === 0 && r.cancion === null && r.artista === null
  && r.racha_artista === null && r.racha_dias === 0, JSON.stringify(r));

// ---------------------------------------------------------------- cada nivel
async function quienesVen(dueno) {
  const vistos = {};
  for (const u of ['beto', 'carla', 'dani']) { await como(u); vistos[u] = (await ver(dueno)) !== null; }
  await como(dueno); vistos.yo = (await ver(dueno)) !== null;
  return vistos;
}
await nivel('ana', 'amigos');
let v = await quienesVen('ana');
comprobar('Amigos: el amigo ve, el seguidor y el desconocido no, el dueño sí',
  v.beto && !v.carla && !v.dani && v.yo, JSON.stringify(v));
await nivel('ana', 'seguidores');
v = await quienesVen('ana');
comprobar('Amigos y seguidores: amigo y seguidor ven, el desconocido no', v.beto && v.carla && !v.dani && v.yo, JSON.stringify(v));
await nivel('ana', 'todos');
v = await quienesVen('ana');
comprobar('Todos: los tres ven', v.beto && v.carla && v.dani && v.yo, JSON.stringify(v));
await nivel('ana', 'nadie');
v = await quienesVen('ana');
comprobar('Nadie: solo el dueño', !v.beto && !v.carla && !v.dani && v.yo, JSON.stringify(v));

// el perfil privado manda: «Todos» no lo abre a desconocidos
await escucha('pri', 'yt:' + V(9), bb(9, 'Dakiti'), 0, 0);
await nivel('pri', 'todos');
await como('dani'); comprobar('perfil privado con Todos: el desconocido no ve', (await ver('pri')) === null);
await como('beto'); comprobar('perfil privado con Todos: el amigo sí ve', (await ver('pri')) !== null);

// ---------------------------------------------------------------- menores
await escucha('memo', 'yt:' + V(10), bb(10, 'Me porto bonito'), 0, 0);
await nivel('memo', 'todos');
await seguir('dani', 'memo'); // un seguimiento que quedó de antes (no debería existir, pero por si acaso)
await como('dani'); comprobar('menor con Todos: un desconocido (aunque lo siga) no ve', (await ver('memo')) === null);
await como('carla'); comprobar('menor con Todos: otro desconocido no ve', (await ver('memo')) === null);
await como('ana'); comprobar('menor: su amigo sí ve', (await ver('memo')) !== null);
await como('memo');
r = await ver('memo');
comprobar('el menor ve las suyas y se le dice que es menor', r && r.menor === true && r.nivel === 'todos');
await nivel('memo', 'nadie');
await como('ana'); comprobar('menor con Nadie: ni su amigo', (await ver('memo')) === null);
await nivel('memo', 'amigos');

// ---------------------------------------------------------------- bloqueos
await nivel('ana', 'todos');
await bloquear('ana', 'dani');
await como('dani'); comprobar('bloqueado por la dueña: no ve (aunque elija Todos)', (await ver('ana')) === null);
await bloquear('beto', 'ana');
await como('beto'); comprobar('quien bloqueó tampoco ve (aunque sean amigos)', (await ver('ana')) === null);
await como('ana'); comprobar('la bloqueada no ve a quien la bloqueó', (await ver('beto')) === null);
await comoAdmin(() => q(`delete from bloqueos`));

// ---------------------------------------------------------------- sonando ahora (solo amigos)
await comoAdmin(() => q(`insert into escuchando_ahora (user_id, pista, actualizado)
  values ($1, '{"clave":"yt:v0000000001","video_id":"v0000000001","titulo":"Monaco","artista":"Bad Bunny"}'::jsonb, now())`,
  [personas.ana]));
await como('beto'); r = await ver('ana');
comprobar('sonando ahora: el amigo lo ve', r.sonando && r.sonando.titulo === 'Monaco', JSON.stringify(r.sonando));
await como('dani'); r = await ver('ana');
comprobar('sonando ahora: el desconocido no (aunque vea las estadísticas)', r && r.sonando === null, JSON.stringify(r && r.sonando));
await comoAdmin(() => q(`update perfiles set mostrar_escuchando = false where id = $1`, [personas.ana]));
await como('beto'); r = await ver('ana');
comprobar('sonando ahora: con «Mostrar lo que escucho» apagado, nadie', r.sonando === null);
await comoAdmin(() => q(`update perfiles set mostrar_escuchando = true where id = $1`, [personas.ana]));
await comoAdmin(() => q(`update escuchando_ahora set actualizado = now() - interval '20 minutes'`));
await como('beto'); r = await ver('ana');
comprobar('sonando ahora: caduca a los 10 minutos', r.sonando === null);

// ---------------------------------------------------------------- caché
await como('beto');
const antes = (await ver('ana')).semana.escuchas;
await escucha('ana', 'yt:' + V(4), bb(4, 'Nueva'), 0, 6);
await como('beto');
comprobar('lo calculado se guarda un rato (caché)', (await ver('ana')).semana.escuchas === antes);
await olvidarCache();
await como('beto');
comprobar('al vencer la caché se recalcula', (await ver('ana')).semana.escuchas === antes + 1);

// ---------------------------------------------------------------- tus amigos esta semana
await escucha('eva', 'yt:' + V(20), { titulo: 'Flowers', artista: 'Miley Cyrus', duracion: 200 }, 0, 0);
await escucha('fito', 'yt:' + V(21), { titulo: 'Oye', artista: 'Fito', duracion: 200 }, 0, 0);
await nivel('fito', 'nadie');
await olvidarCache();
await como('beto');
let lista = (await q(`select estadisticas_amigos(5) r`))[0].r;
const porUsuario = Object.fromEntries(lista.map((x) => [x.usuario, x]));
comprobar('amigos: ana sale con su racha', porUsuario.ana && porUsuario.ana.tipo === 'racha' && porUsuario.ana.dias === 3
  && porUsuario.ana.artista === 'Bad Bunny', JSON.stringify(porUsuario.ana));
comprobar('amigos: eva sale con su artista', porUsuario.eva && porUsuario.eva.tipo === 'artista' && porUsuario.eva.artista === 'Miley Cyrus',
  JSON.stringify(porUsuario.eva));
comprobar('amigos: quien eligió Nadie no sale', !porUsuario.fito);
comprobar('amigos: la racha va primero', lista[0].usuario === 'ana', JSON.stringify(lista.map((x) => x.usuario)));
comprobar('amigos: el menor amigo sí sale (es su amigo)', !!porUsuario.memo);
comprobar('amigos: solo amigos (nada de desconocidos)', lista.every((x) => ['ana', 'eva', 'memo', 'pri'].includes(x.usuario)),
  JSON.stringify(lista.map((x) => x.usuario)));
await bloquear('eva', 'beto');
await como('beto');
lista = (await q(`select estadisticas_amigos(5) r`))[0].r;
comprobar('amigos: con bloqueo no sale', !lista.some((x) => x.usuario === 'eva'));
await comoAdmin(() => q(`delete from bloqueos`));
lista = (await q(`select estadisticas_amigos(1) r`))[0].r;
comprobar('amigos: respeta el límite', lista.length === 1);
await como('dani');
comprobar('sin amigos: lista vacía', (await uno(`select jsonb_array_length(estadisticas_amigos())`)) === 0);

// ---------------------------------------------------------------- el ajuste
await como('ana');
r = await uno(`select ajustar_estadisticas('seguidores')`);
comprobar('ajustar: guarda y devuelve el nivel', r.nivel === 'seguidores' && r.menor === false, JSON.stringify(r));
comprobar('mi ajuste: lo lee', (await uno(`select mi_ajuste_estadisticas()`)).nivel === 'seguidores');
await falla('ajustar: una opción rara se rechaza', () => q(`select ajustar_estadisticas('vecinos')`), /opcion no valida/);
await falla('nadie escribe a mano un nivel raro', () => q(`update perfiles set ver_estadisticas = 'vecinos' where id = auth.uid()`),
  /ver_estadisticas|check/i);

// ---------------------------------------------------------------- sin sesión y accesos directos
await anonimo();
await falla('anon: no puede pedir estadísticas', () => q(`select perfil_estadisticas('ana')`), /permission denied|permiso/i);
await falla('anon: no puede pedir las de sus amigos', () => q(`select estadisticas_amigos()`), /permission denied|permiso/i);
await falla('anon: no puede leer la caché', () => q(`select * from estadisticas_cache`), /permission denied|permiso/i);
await falla('anon: no puede cambiar el ajuste', () => q(`select ajustar_estadisticas('todos')`), /permission denied|permiso/i);
await como('dani');
await falla('con sesión: la caché no se lee directo', () => q(`select * from estadisticas_cache`), /permission denied|permiso/i);
await falla('con sesión: el cálculo interno no se llama', () => q(`select estadisticas_calcular($1)`, [personas.ana]), /permission denied|permiso/i);
await falla('con sesión: la visibilidad interna no se llama', () => q(`select estadisticas_visible($1)`, [personas.ana]), /permission denied|permiso/i);
comprobar('un usuario que no existe da null', (await ver('no_existe_nadie')) === null);
comprobar('con @ delante también vale', (await ver('@dani')) !== null);

// ---------------------------------------------------------------- se puede repetir con datos dentro
await admin();
await db.exec(sql('estadisticas_perfil.sql'));
comprobar('repetir el archivo no pierde el ajuste',
  (await uno(`select ver_estadisticas from perfiles where id = $1`, [personas.ana])) === 'seguidores');
comprobar('repetir el archivo no pierde escuchas',
  Number(await uno(`select count(*) from escuchas where user_id = $1`, [personas.ana])) >= 12);
await como('carla');
comprobar('después de repetir sigue funcionando (seguidora ve)', (await ver('ana')) !== null);

console.log(`\nestadisticas_perfil: ${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
