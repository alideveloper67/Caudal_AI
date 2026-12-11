// Pruebas de supabase/tono_donador.sql sobre PGlite: el tono de notificación propio del donador.
//
//   node supabase/pruebas/tono_donador.prueba.mjs
//
// Carga todo lo que va antes (lo mismo que novedades_v5.prueba.mjs) y ejecuta el archivo nuevo DOS veces.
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
  'notificaciones_dispositivo.sql', 'notificaciones_v2.sql', 'historias.sql', 'likes_respuestas.sql',
  'mascotas_propias.sql', 'retos_dj.sql', 'etiquetas_y_respuestas.sql', 'moderadores_modulos.sql',
  'disenos_historias_notas.sql', 'seguidores.sql', 'juegos_musicales.sql', 'momento_caudal.sql',
  'novedades_v5.sql', 'donadores_beneficios.sql', 'tono_donador.sql', 'tono_donador.sql']) {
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
     values (gen_random_uuid(), $1, jsonb_build_object('usuario', $2::text, 'nombre', $3::text)) returning id`,
    [usuario + '@prueba.test', usuario, usuario.charAt(0).toUpperCase() + usuario.slice(1)]);
  personas[usuario] = r.rows[0].id;
  await db.query(`update public.perfiles set fecha_nacimiento = '1990-05-05' where id = $1`, [r.rows[0].id]);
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
const tonoGuardado = (u) => comoAdmin(() => uno(`select tono_aviso from perfiles where id = $1`, [personas[u]]));
const amistad = (a, b) => comoAdmin(() => q(`insert into amistades (de, para, estado, respondido) values ($1, $2, 'aceptada', now())`,
  [personas[a], personas[b]]));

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

for (const u of ['dona', 'normal', 'ana', 'prueba', 'malo']) await nuevaPersona(u);
await titulo('dona', 'donador_caudal');

// ================================================================ elegir tono
console.log('Elegir tono');
comprobar('todos empiezan con el sonido normal', (await tonoGuardado('normal')) === 'ninguno' && (await tonoGuardado('dona')) === 'ninguno');
await como('dona');
await q(`update perfiles set tono_aviso = ' Kalimba ' where id = auth.uid()`);
comprobar('el donador elige un tono de la lista', (await tonoGuardado('dona')) === 'kalimba');
await q(`update perfiles set tono_aviso = 'cancion-famosa' where id = auth.uid()`);
comprobar('un tono fuera de la lista se descarta (se queda el de antes)', (await tonoGuardado('dona')) === 'kalimba');
await q(`update perfiles set tono_aviso = null where id = auth.uid()`);
comprobar('null vuelve al sonido normal', (await tonoGuardado('dona')) === 'ninguno');
await q(`update perfiles set tono_aviso = 'gota' where id = auth.uid()`);
let mio = await uno(`select mi_tono_aviso()`);
comprobar('mi_tono_aviso dice el tono y que puede', mio && mio.tono === 'gota' && mio.puede === true, JSON.stringify(mio));

await como('normal');
await q(`update perfiles set tono_aviso = 'pixel' where id = auth.uid()`);
comprobar('sin beneficios no se escribe', (await tonoGuardado('normal')) === 'ninguno');
mio = await uno(`select mi_tono_aviso()`);
comprobar('mi_tono_aviso de quien no es donador: no puede', mio && mio.tono === 'ninguno' && mio.puede === false, JSON.stringify(mio));
await q(`update perfiles set nombre = 'Normal Dos' where id = auth.uid()`);
comprobar('y el resto del perfil se guarda igual', (await comoAdmin(() => uno(`select nombre from perfiles where id = $1`, [personas.normal]))) === 'Normal Dos');

await titulo('prueba', 'invitado_caudal', new Date(Date.now() + 3 * 864e5).toISOString());
await como('prueba');
await q(`update perfiles set tono_aviso = 'arpa' where id = auth.uid()`);
comprobar('con un pase de prueba vigente también se puede', (await tonoGuardado('prueba')) === 'arpa');

let fallo = '';
await admin();
try { await q(`update perfiles set tono_aviso = 'xx' where id = $1`, [personas.dona]); } catch (e) { fallo = e.message; }
comprobar('la restricción tampoco deja nada raro (aunque se salte el disparador, el valor se corrige)',
  (await tonoGuardado('dona')) === 'gota', fallo);
try {
  await q(`alter table perfiles disable trigger perfil_tono_validar`);
  fallo = '';
  try { await q(`update perfiles set tono_aviso = 'xx' where id = $1`, [personas.dona]); } catch (e) { fallo = e.message; }
  comprobar('sin el disparador, la restricción rechaza una clave fuera de la lista', /perfil_tono_aviso_forma/.test(fallo), fallo);
} finally {
  await q(`alter table perfiles enable trigger perfil_tono_validar`);
}

// ================================================================ la v5 trae el tono
console.log('Avisos con tono');
await amistad('dona', 'ana'); await amistad('normal', 'ana'); await amistad('malo', 'ana');
await como('ana');
tokens.ana = randomUUID();
await q(`select registrar_dispositivo_aviso($1::uuid)`, [tokens.ana]);
let r = await novedades('ana');

await como('dona');
const chatDona = await uno(`select abrir_chat($1::uuid)`, [personas.ana]);
await q(`insert into mensajes (chat, autor, texto) values ($1, auth.uid(), 'hola ana')`, [chatDona]);
await como('normal');
const chatNormal = await uno(`select abrir_chat($1::uuid)`, [personas.ana]);
await q(`insert into mensajes (chat, autor, texto) values ($1, auth.uid(), 'qué tal')`, [chatNormal]);
r = await novedades('ana');
const mDona = (r.mensajes || []).find((x) => x.chat === chatDona);
const mNormal = (r.mensajes || []).find((x) => x.chat === chatNormal);
comprobar('el chat del donador trae su tono', mDona && mDona.tono === 'gota', JSON.stringify(mDona));
comprobar('el chat de quien no es donador trae tono null', mNormal && 'tono' in mNormal && mNormal.tono === null, JSON.stringify(mNormal));
comprobar('y la v5 conserva lo de antes (recientes, foto, cursores, seguidores, juegos)',
  mDona && Array.isArray(mDona.recientes) && mDona.recientes[0].texto === 'hola ana' && 'foto_url' in mDona
  && Array.isArray(r.seguidores) && r.juegos && 'retos' in r.juegos && 'momento' in r && Array.isArray(r.en_vivo)
  && ['etiquetas', 'seguidores', 'juegos'].every((k) => k in r.cursores), JSON.stringify(r).slice(0, 300));

// el tono es el de AHORA: si deja de tener beneficios, deja de sonar (y lo guardado se conserva)
await titulo('dona', 'donador_caudal', new Date(Date.now() - 864e5).toISOString());
r = await novedades('ana');
comprobar('sin beneficios vigentes, el tono no viaja', ((r.mensajes || []).find((x) => x.chat === chatDona) || {}).tono === null);
comprobar('pero se conserva guardado', (await tonoGuardado('dona')) === 'gota');
await titulo('dona', 'donador_caudal', null);
r = await novedades('ana');
comprobar('al volver a donar, vuelve a sonar', ((r.mensajes || []).find((x) => x.chat === chatDona) || {}).tono === 'gota');

// grupos
await como('ana');
const g = await uno(`select grupo_crear('Los panas', 'nada', 'abierto')`);
for (const u of ['dona', 'normal', 'malo']) { await como(u); await q(`select grupo_unirse($1::uuid)`, [g.id]); }
await como('normal'); await q(`select grupo_enviar($1::uuid, 'primero')`, [g.id]);
await como('dona'); await q(`select grupo_enviar($1::uuid, 'segundo')`, [g.id]);
r = await novedades('ana');
let gg = (r.grupos || []).find((x) => x.grupo === g.id);
comprobar('cada reciente del grupo trae el tono de su autor',
  gg && gg.recientes.length === 2 && gg.recientes[0].tono === null && gg.recientes[1].tono === 'gota'
  && gg.recientes[1].autor === 'Dona' && gg.recientes[1].texto === 'segundo', JSON.stringify(gg));
comprobar('el grupo trae el tono del último autor', gg && gg.tono === 'gota', JSON.stringify(gg));
comprobar('y conserva lo de antes del grupo', gg && 'ultimo' in gg && 'nombre' in gg, JSON.stringify(gg));
await como('normal'); await q(`select grupo_enviar($1::uuid, 'tercero')`, [g.id]);
r = await novedades('ana');
gg = (r.grupos || []).find((x) => x.grupo === g.id);
comprobar('si el último no es donador, el grupo suena normal', gg && gg.tono === null && gg.recientes.length === 3, JSON.stringify(gg));
// con bloqueo, sus mensajes no salen en los recientes (como en la v4)
await como('malo'); await q(`select grupo_enviar($1::uuid, 'bloqueado')`, [g.id]);
await comoAdmin(() => q(`insert into bloqueos (quien, a) values ($1, $2)`, [personas.ana, personas.malo]));
r = await novedades('ana');
gg = (r.grupos || []).find((x) => x.grupo === g.id);
comprobar('con bloqueo, nada de esa persona', gg && !gg.recientes.some((x) => x.texto === 'bloqueado'), JSON.stringify(gg));

// ================================================================ permisos
console.log('Permisos');
await admin();
comprobar('anon llama a la v5', (await uno(`select has_function_privilege('anon', 'public.novedades_dispositivo_v5(uuid, jsonb)', 'execute')`)) === true);
for (const f of ['perfil_tono_validar()', 'tono_aviso_de(uuid)', 'aviso_con_tonos(jsonb, uuid)']) {
  comprobar('nadie de fuera llama ' + f, (await uno(`select has_function_privilege('authenticated', 'public.${f}', 'execute')`)) === false);
}
comprobar('mi_tono_aviso: solo con sesión', (await uno(`select has_function_privilege('anon', 'public.mi_tono_aviso()', 'execute')`)) === false
  && (await uno(`select has_function_privilege('authenticated', 'public.mi_tono_aviso()', 'execute')`)) === true);
comprobar('una sola v5', Number(await uno(`select count(*) from pg_proc where proname = 'novedades_dispositivo_v5'`)) === 1);
await anonimo();
comprobar('un token desconocido: null', (await uno(`select novedades_dispositivo_v5($1::uuid, '{}'::jsonb)`, [randomUUID()])) === null);

console.log(`\n${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
