// Pruebas de supabase/novedades_v5.sql sobre PGlite: seguidores, juegos, Momento Caudal y emisoras en vivo
// en novedades_dispositivo_v5, y los pings al instante nuevos.
//
//   node supabase/pruebas/novedades_v5.prueba.mjs
//
// Carga todo lo que va antes y ejecuta el archivo nuevo DOS veces (se puede repetir sin romper).
// realtime.send se simula y anota cada ping.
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
  'novedades_v5.sql', 'novedades_v5.sql']) {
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
async function comoAdmin(fn) { const yo = quienSoy; await admin(); const r = await fn(); quienSoy = yo; await volver(); return r; }
const temaDe = (token) => 'av-' + createHash('sha256').update('caudal-aviso:' + token.toLowerCase()).digest('hex');
const pings = (token) => comoAdmin(async () => Number(await uno(`select count(*) from realtime.enviados where tema = $1`, [temaDe(token)])));
const amistad = (a, b) => comoAdmin(() => q(`insert into amistades (de, para, estado, respondido) values ($1, $2, 'aceptada', now())`,
  [personas[a], personas[b]]));

// el teléfono de ana: guarda los cursores como FuenteSondeo.kt
const tokens = {};
const cursores = {};
async function novedades(u) {
  const yo = quienSoy;
  await anonimo();
  const r = await uno(`select novedades_dispositivo_v5($1::uuid, $2::jsonb)`, [tokens[u], JSON.stringify(cursores[u] || {})]);
  if (r && r.cursores) cursores[u] = r.cursores;
  quienSoy = yo; await volver();
  return r;
}

for (const u of ['ana', 'beto', 'caro', 'dani', 'malo', 'fan']) await nuevaPersona(u);
await nuevaPersona('nene', menor);
await amistad('ana', 'beto'); await amistad('ana', 'caro'); await amistad('ana', 'malo');
for (const u of ['ana', 'beto', 'caro']) {
  await como(u);
  tokens[u] = randomUUID();
  await q(`select registrar_dispositivo_aviso($1::uuid)`, [tokens[u]]);
}
// el Momento de hoy, más tarde (que no estorbe hasta su parte)
await comoAdmin(async () => {
  await q(`select momento_hora(momento_dia_de(now()))`);
  await q(`update momento_dias set hora = now() + interval '3 hours' where dia = momento_dia_de(now())`);
});

// ================================================================ arranque
console.log('Arranque');
let r = await novedades('ana');
comprobar('la v5 responde lo de la v4 (etiquetas, mensajes)', Array.isArray(r.etiquetas) && Array.isArray(r.mensajes), JSON.stringify(r).slice(0, 200));
comprobar('y arranca sus cursores', ['seguidores', 'juegos', 'juegos_insignias', 'etiquetas'].every((k) => k in r.cursores), JSON.stringify(r.cursores));
comprobar('la primera vez no trae nada viejo', r.seguidores.length === 0 && r.juegos.retos.length === 0 && r.juegos.insignias.length === 0);
comprobar('sin emisora instalada: en_vivo vacío', Array.isArray(r.en_vivo) && r.en_vivo.length === 0);
comprobar('sin Momento activo: momento nulo', r.momento === null);
await novedades('beto');

// ================================================================ seguidores
console.log('Seguidores');
let antes = await pings(tokens.ana);
await como('dani');
await uno(`select seguir('ana')`);
comprobar('seguir manda el ping al instante', (await pings(tokens.ana)) === antes + 1);
r = await novedades('ana');
comprobar('«Dani empezó a seguirte»', r.seguidores.length === 1 && r.seguidores[0].usuario === 'dani' && r.seguidores_total === 1,
  JSON.stringify(r.seguidores));
comprobar('queda marcado como enviado', (await comoAdmin(() => uno(`select bool_and(enviado) from seguidores_avisos where para = $1`, [personas.ana]))) === true);
r = await novedades('ana');
comprobar('no se repite', r.seguidores.length === 0);
for (const u of ['beto', 'caro', 'fan']) { await como(u); await uno(`select seguir('ana')`); }
await como('fan'); await uno(`select dejar_de_seguir('ana')`);
await como('nene'); await uno(`select seguir('ana')`);
await como('malo'); await uno(`select seguir('ana')`);
await comoAdmin(() => q(`insert into bloqueos (quien, a) values ($1, $2)`, [personas.malo, personas.ana]));
r = await novedades('ana');
const nuevos = r.seguidores.map((x) => x.usuario).sort();
comprobar('agrupa a los nuevos (sin quien dejó de seguir, sin el menor desconocido, sin bloqueados)',
  JSON.stringify(nuevos) === JSON.stringify(['beto', 'caro']) && r.seguidores_total === 2, JSON.stringify(r.seguidores) + ' ' + r.seguidores_total);

// ================================================================ juegos
console.log('Juegos');
const preguntas = JSON.stringify([{ cancion: { video_id: 'aaaaaaaaaaa' }, inicio: 0, opciones: [], correcta: 0 }]);
antes = await pings(tokens.ana);
const reto = await comoAdmin(() => uno(`insert into juegos_adivina (modo, creador, rival, fuente, preguntas, vence)
  values ('duelo', $1, $2, 'popular', $3::jsonb, now() + interval '48 hours') returning id`, [personas.beto, personas.ana, preguntas]));
comprobar('un reto manda el ping al rival', (await pings(tokens.ana)) === antes + 1);
r = await novedades('ana');
comprobar('«Beto te retó a Adivina la canción»', r.juegos.retos.length === 1 && r.juegos.retos[0].usuario === 'beto'
  && Number(r.juegos.retos[0].id) === Number(reto), JSON.stringify(r.juegos));
r = await novedades('ana');
comprobar('el reto no se repite', r.juegos.retos.length === 0);
// partida de grupo
await como('beto');
const g = await uno(`select grupo_crear('Rockeros', '', 'abierto')`);
const gid = g.id || g.grupo || (g.grupo && g.grupo.id);
await comoAdmin(() => q(`insert into grupo_miembros (grupo, user_id) values ($1, $2), ($1, $3)`, [gid, personas.ana, personas.caro]));
const pAna = await pings(tokens.ana), pBeto = await pings(tokens.beto), pCaro = await pings(tokens.caro);
await comoAdmin(() => q(`insert into juegos_adivina (modo, creador, grupo, fuente, preguntas, vence)
  values ('grupo', $1, $2, 'popular', $3::jsonb, now() + interval '24 hours')`, [personas.beto, gid, preguntas]));
comprobar('partida de grupo: ping a los miembros, no a quien la creó',
  (await pings(tokens.ana)) === pAna + 1 && (await pings(tokens.caro)) === pCaro + 1 && (await pings(tokens.beto)) === pBeto,
  `${await pings(tokens.ana) - pAna} ${await pings(tokens.caro) - pCaro} ${await pings(tokens.beto) - pBeto}`);
r = await novedades('ana');
comprobar('partida nueva en tu grupo', r.juegos.grupos.length === 1 && r.juegos.grupos[0].grupo_nombre === 'Rockeros'
  && r.juegos.grupos[0].usuario === 'beto', JSON.stringify(r.juegos.grupos));
r = await novedades('beto');
comprobar('quien la creó no recibe su propia partida', r.juegos.grupos.length === 0);
// reto de alguien con bloqueo
await comoAdmin(() => q(`insert into juegos_adivina (modo, creador, rival, fuente, preguntas, vence)
  values ('duelo', $1, $2, 'popular', $3::jsonb, now() + interval '48 hours')`, [personas.malo, personas.ana, preguntas]));
r = await novedades('ana');
comprobar('un reto de alguien con bloqueo no avisa', r.juegos.retos.length === 0);
// insignias
antes = await pings(tokens.ana);
await comoAdmin(() => q(`select juego_dar_insignia($1, 'adivina:podio:1', 'adivina', 'Oído de oro', '1.º de la semana')`, [personas.ana]));
comprobar('una insignia manda el ping', (await pings(tokens.ana)) === antes + 1);
r = await novedades('ana');
comprobar('insignia ganada', r.juegos.insignias.length === 1 && r.juegos.insignias[0].titulo === 'Oído de oro', JSON.stringify(r.juegos.insignias));
r = await novedades('ana');
comprobar('la insignia no se repite', r.juegos.insignias.length === 0);
// votar el duelo de hoy (de 10:00 a 22:00 de Lima)
await comoAdmin(async () => {
  const semana = await uno(`select juego_semana_de(now())::text`);
  const canciones = JSON.stringify(Array.from({ length: 8 }, (_, i) => ({ video_id: 'v' + String(i).repeat(10), titulo: 'T' + i, artista: 'A' })));
  await q(`insert into duelos_semanas (semana, canciones) values ($1::date, $2::jsonb) on conflict do nothing`, [semana, canciones]);
  const ronda = await uno(`select r from generate_series(1, 3) r where now() >= duelos_desde($1::date, r) and now() < duelos_hasta($1::date, r)`, [semana]);
  await q(`insert into duelos_cruces (semana, ronda, pos, a, b) values ($1::date, $2, 0, 0, 1) on conflict do nothing`, [semana, ronda]);
});
// la regla, a cualquier hora del día (aviso_votar recibe el «ahora»): hoy a las 15:00 y a las 23:00 de Lima
{
  const v = await comoAdmin(async () => {
    const tarde = await uno(`select ((now() at time zone 'America/Lima')::date + time '15:00') at time zone 'America/Lima'`);
    const noche = await uno(`select ((now() at time zone 'America/Lima')::date + time '23:00') at time zone 'America/Lima'`);
    const semana = await uno(`select juego_semana_de($1::timestamptz)::text`, [tarde]);
    const ronda = await uno(`select r from generate_series(1, 3) r where $2::timestamptz >= duelos_desde($1::date, r) and $2::timestamptz < duelos_hasta($1::date, r)`, [semana, tarde]);
    await q(`insert into duelos_cruces (semana, ronda, pos, a, b) values ($1::date, $2, 1, 2, 3) on conflict do nothing`, [semana, ronda]);
    const hoyTxt = await uno(`select ($1::timestamptz at time zone 'America/Lima')::date::text`, [tarde]);
    return {
      dia: await uno(`select aviso_votar($1, $2::timestamptz, null)`, [personas.caro, tarde]),
      repetido: await uno(`select aviso_votar($1, $2::timestamptz, $3)`, [personas.caro, tarde, hoyTxt]),
      noche: await uno(`select aviso_votar($1, $2::timestamptz, null)`, [personas.caro, noche]),
    };
  });
  comprobar('de día, con duelos sin votar: «Te toca votar»', v.dia && v.dia.cuantos >= 1, JSON.stringify(v));
  comprobar('ya avisado hoy: nada', v.repetido === null);
  comprobar('de noche: nada', v.noche === null);
}
const horaLima = Number(await comoAdmin(() => uno(`select extract(hour from now() at time zone 'America/Lima')::int`)));
r = await novedades('caro');   // primera vez de caro
if (horaLima >= 10 && horaLima < 22) {
  comprobar('«Te toca votar el duelo de hoy»', r.juegos.votar && r.juegos.votar.cuantos >= 1, JSON.stringify(r.juegos.votar));
  r = await novedades('caro');
  comprobar('como mucho una vez al día', r.juegos.votar === null);
} else {
  comprobar('de noche no se avisa de votar', r.juegos.votar === null, JSON.stringify(r.juegos.votar));
  console.log('  (ahora es de noche en Lima: la v5 se probó en su versión nocturna; la de día, con aviso_votar)');
}

// ================================================================ Momento Caudal
console.log('Momento Caudal');
const p = { ana: await pings(tokens.ana), beto: await pings(tokens.beto), caro: await pings(tokens.caro) };
await comoAdmin(() => q(`update momento_dias set hora = now() - interval '20 seconds', anunciado = null where dia = momento_dia_de(now())`));
r = await novedades('ana');
comprobar('el primer teléfono que pregunta anuncia el Momento a todos',
  (await pings(tokens.ana)) === p.ana + 1 && (await pings(tokens.beto)) === p.beto + 1 && (await pings(tokens.caro)) === p.caro + 1);
comprobar('`momento` llega mientras está activo', r.momento && r.momento.a_tiempo_hasta - r.momento.empezo === 120000, JSON.stringify(r.momento));
r = await novedades('ana');
comprobar('una sola vez por día', r.momento === null);
comprobar('y el anuncio no se repite', (await pings(tokens.beto)) === p.beto + 1);
await como('beto');
await uno(`select momento_publicar('{"video_id":"bbbbbbbbbbb","titulo":"Algo"}'::jsonb, '')`);
r = await novedades('beto');
comprobar('si ya publicaste, no se te avisa', r.momento === null);
await comoAdmin(() => q(`update momento_dias set hora = now() - interval '3 hours' where dia = momento_dia_de(now())`));
delete cursores.caro.momento;
r = await novedades('caro');
comprobar('pasadas 2 h ya no se avisa', r.momento === null);

// ================================================================ emisoras en vivo
console.log('En vivo');
await comoAdmin(() => q(`create function public.emisoras_avisos_para(p_user uuid) returns jsonb language sql as $$
  select jsonb_build_array(
    jsonb_build_object('usuario', 'beto', 'nombre', 'Beto', 'foto_url', '', 'emisora_id', 'e1', 'titulo', 'Rock de viernes', 'empezo', now()),
    jsonb_build_object('usuario', 'malo', 'nombre', 'Malo', 'foto_url', '', 'emisora_id', 'e2', 'titulo', 'x', 'empezo', now()),
    jsonb_build_object('usuario', 'caro', 'nombre', 'Caro', 'titulo', 'sin id'))
$$`));
r = await novedades('ana');
comprobar('con la emisora instalada: «Beto está en vivo»', r.en_vivo.length === 1 && r.en_vivo[0].emisora_id === 'e1'
  && r.en_vivo[0].titulo === 'Rock de viernes', JSON.stringify(r.en_vivo));
await comoAdmin(async () => {
  await q(`drop function public.emisoras_avisos_para(uuid)`);
  await q(`create function public.emisoras_avisos_para(p_user uuid)
    returns table (usuario text, nombre text, foto_url text, emisora_id text, titulo text, empezo timestamptz)
    language sql as $$ select 'beto', 'Beto', '', 'e9', 'En tabla', now() $$`);
});
r = await novedades('ana');
comprobar('también si devuelve filas', r.en_vivo.length === 1 && r.en_vivo[0].emisora_id === 'e9', JSON.stringify(r.en_vivo));
await comoAdmin(async () => {
  await q(`drop function public.emisoras_avisos_para(uuid)`);
  await q(`create function public.emisoras_avisos_para(p_user uuid) returns jsonb language plpgsql as $$ begin raise exception 'roto'; end $$`);
});
r = await novedades('ana');
comprobar('si la emisora falla, el resto de avisos sigue', r && Array.isArray(r.en_vivo) && r.en_vivo.length === 0);

// ================================================================ permisos y lo de antes
console.log('Permisos');
await admin();
comprobar('anon llama a la v5 (con el token)', (await uno(`select has_function_privilege('anon', 'public.novedades_dispositivo_v5(uuid, jsonb)', 'execute')`)) === true);
for (const f of ['aviso_son_amigos(uuid, uuid)', 'aviso_en_vivo(uuid)', 'aviso_seguidor_trg()', 'aviso_juego_trg()', 'aviso_insignia_juego_trg()']) {
  comprobar('nadie de fuera llama ' + f, (await uno(`select has_function_privilege('authenticated', 'public.${f}', 'execute')`)) === false);
}
for (const v of ['novedades_dispositivo_v2', 'novedades_dispositivo_v3', 'novedades_dispositivo_v4']) {
  comprobar(v + ' sigue igual (una sola)', Number(await uno(`select count(*) from pg_proc where proname = $1`, [v])) === 1);
}
await anonimo();
comprobar('un token desconocido: null', (await uno(`select novedades_dispositivo_v5($1::uuid, '{}'::jsonb)`, [randomUUID()])) === null);

console.log(`\n${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
