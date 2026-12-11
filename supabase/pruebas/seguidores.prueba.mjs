// Pruebas de supabase/seguidores.sql (seguir sin ser amigos) sobre PGlite.
//
//   node supabase/pruebas/seguidores.prueba.mjs
//
// Carga todo lo que va antes (y lo que ya está aplicado en la base real) y ejecuta seguidores.sql DOS
// veces (se puede repetir sin romper).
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
create table realtime.enviados (n serial, payload jsonb, evento text, tema text, privado boolean);
create function realtime.send(payload jsonb, event text, topic text, private boolean default true)
returns void language sql as $$ insert into realtime.enviados (payload, evento, tema, privado) values ($1, $2, $3, $4) $$;
grant usage on schema realtime to anon, authenticated;
`);
for (const f of ['esquema.sql', 'social.sql', 'listas.sql', 'listas_perfil.sql', 'premium.sql', 'perfil_portada.sql',
  'logros.sql', 'cumpleanos.sql', 'perfil_publico_defecto.sql', 'perfil_social.sql', 'grupos.sql',
  'notificaciones_dispositivo.sql', 'notificaciones_v2.sql', 'historias.sql', 'likes_respuestas.sql',
  'mascotas_propias.sql', 'retos_dj.sql', 'etiquetas_y_respuestas.sql', 'moderadores_modulos.sql', 'disenos_historias_notas.sql',
  'seguidores.sql', 'seguidores.sql']) {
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
async function amigos(x, y) {
  const yo = quienSoy;
  await admin();
  await q(`insert into amistades (de, para, estado, respondido) values ($1, $2, 'aceptada', now())`, [personas[x], personas[y]]);
  quienSoy = yo; await volver();
}
const seguir = async (u) => await uno(`select seguir($1)`, [u]);
const dejar = async (u) => await uno(`select dejar_de_seguir($1)`, [u]);
const datos = async (u) => await uno(`select perfil_seguimiento($1)`, [u]);
const lista = async (fn, u, busq = '') => (await q(`select * from ${fn}($1, 30, 0, $2)`, [u, busq])).map((r) => r.usuario);

// dj y ana: mayores públicos (por defecto); priv: mayor privado; nino: menor; beto y caro: mayores
for (const u of ['djmax', 'ana', 'beto', 'caro', 'priv']) await nuevaPersona(u);
await nuevaPersona('nino', menor);
await admin();
await q(`update perfiles set perfil_publico = false where usuario = 'priv'`);
comprobar('dj es público por defecto', (await uno(`select perfil_publico from perfiles where usuario = 'djmax'`)) === true);
comprobar('el menor nunca es público', (await uno(`select perfil_publico from perfiles where usuario = 'nino'`)) === false);

// ---------------------------------------------------------------- seguir y contar
await como('ana');
let r = await seguir('djmax');
comprobar('ana sigue al DJ sin ser amiga', r.estado === 'siguiendo' && r.seguidores === 1, JSON.stringify(r));
r = await seguir('djmax');
comprobar('seguir dos veces no duplica', r.estado === 'siguiendo' && r.seguidores === 1, JSON.stringify(r));
r = await seguir('@DJMAX ');
comprobar('acepta @ y mayúsculas', r.estado === 'siguiendo' && r.seguidores === 1);
r = await seguir('ana');
comprobar('no se sigue a uno mismo', r.estado === 'no_disponible');
r = await seguir('nadie_existe');
comprobar('a alguien que no existe: no disponible', r.estado === 'no_disponible');
let d = await datos('djmax');
comprobar('perfil_seguimiento del DJ visto por ana', d.seguidores === 1 && d.seguidos === 0 && d.lo_sigo === true
  && d.me_sigue === false && d.puedo_seguir === true, JSON.stringify(d));
await como('beto');
await seguir('djmax');
await como('djmax');
r = await seguir('ana');
comprobar('el DJ sigue de vuelta', r.estado === 'siguiendo');
d = await datos('ana');
comprobar('ana ve que el DJ la sigue y que ella lo sigue', d.lo_sigo === true && d.me_sigue === true, JSON.stringify(d));
d = await datos('djmax');
comprobar('mi propio perfil: 2 seguidores, 1 seguido, sin poder seguirme', d.seguidores === 2 && d.seguidos === 1
  && d.lo_sigo === false && d.me_sigue === false && d.puedo_seguir === false, JSON.stringify(d));
comprobar('seguidores del DJ (los más nuevos primero)', JSON.stringify(await lista('seguidores_de', 'djmax')) === '["beto","ana"]');
comprobar('seguidos del DJ', JSON.stringify(await lista('seguidos_de', 'djmax')) === '["ana"]');
comprobar('buscador en la lista', JSON.stringify(await lista('seguidores_de', 'djmax', 'BET')) === '["beto"]');
comprobar('el buscador ignora comodines', JSON.stringify(await lista('seguidores_de', 'djmax', '%')) === '["beto","ana"]');
const fila = (await q(`select * from seguidores_de('djmax', 30, 0, '') where usuario = 'ana'`))[0];
comprobar('la fila dice lo_sigo / me_sigue desde quien mira', fila.lo_sigo === true && fila.me_sigue === true && fila.es_yo === false);
await como('caro');
const filaCaro = (await q(`select * from seguidores_de('djmax', 30, 0, '') where usuario = 'ana'`))[0];
comprobar('caro mira la lista: no sigue a ana', filaCaro.lo_sigo === false && filaCaro.me_sigue === false);
comprobar('paginar: límite 1', (await q(`select usuario from seguidores_de('djmax', 1, 1, '')`)).map((x) => x.usuario).join() === 'ana');

// ---------------------------------------------------------------- dejar de seguir
await como('beto');
r = await dejar('djmax');
comprobar('dejar de seguir', r.estado === 'no_sigues' && r.seguidores === 1, JSON.stringify(r));
r = await dejar('djmax');
comprobar('dejar de seguir dos veces no falla', r.estado === 'no_sigues' && r.seguidores === 1);
await seguir('djmax');
await dejar('djmax');
await seguir('djmax');
await admin();
comprobar('seguir/dejar/seguir: un solo aviso para la pareja en 7 días',
  Number(await uno(`select count(*) from seguidores_avisos where para = $1 and de = $2`, [personas.djmax, personas.beto])) === 1);
comprobar('aviso de ana al DJ y del DJ a ana',
  Number(await uno(`select count(*) from seguidores_avisos where (para = $1 and de = $2) or (para = $2 and de = $1)`, [personas.djmax, personas.ana])) === 2);
comprobar('los avisos nacen pendientes', (await uno(`select bool_and(not enviado) from seguidores_avisos`)) === true);

// ---------------------------------------------------------------- privados
await como('ana');
r = await seguir('priv');
comprobar('a un perfil privado sin ser amigos no se le sigue', r.estado === 'no_disponible');
comprobar('perfil_seguimiento de un privado ajeno es null', (await datos('priv')) === null);
comprobar('las listas de un privado ajeno salen vacías', (await lista('seguidores_de', 'priv')).length === 0
  && (await lista('seguidos_de', 'priv')).length === 0);
await amigos('ana', 'priv');
r = await seguir('priv');
comprobar('siendo amigos sí se sigue a un privado', r.estado === 'siguiendo' && r.seguidores === 1);
await como('priv');
await q(`select quitar_amigo($1)`, [personas.ana]);
await admin();
comprobar('al dejar de ser amigos se pierde el seguimiento al privado',
  Number(await uno(`select count(*) from seguidores where a = $1`, [personas.priv])) === 0);
// a un público se le sigue aunque dejen de ser amigos
await amigos('caro', 'djmax');
await como('caro');
await seguir('djmax');
await como('djmax');
await q(`select quitar_amigo($1)`, [personas.caro]);
await admin();
comprobar('al dejar de ser amigos de un público, se le sigue igual',
  Number(await uno(`select count(*) from seguidores where quien = $1 and a = $2`, [personas.caro, personas.djmax])) === 1);

// ---------------------------------------------------------------- menores
await como('ana');
r = await seguir('nino');
comprobar('a un menor desconocido no se le sigue', r.estado === 'no_disponible');
comprobar('perfil_seguimiento de un menor desconocido es null', (await datos('nino')) === null);
await como('nino');
r = await seguir('djmax');
comprobar('un menor puede seguir a un DJ público', r.estado === 'siguiendo');
await admin();
comprobar('el seguimiento de un menor desconocido NO genera aviso',
  Number(await uno(`select count(*) from seguidores_avisos where de = $1`, [personas.nino])) === 0);
await como('djmax');
comprobar('el DJ no ve al menor en su lista de seguidores', !(await lista('seguidores_de', 'djmax')).includes('nino'));
comprobar('pero el contador lo cuenta', (await datos('djmax')).seguidores === 4, JSON.stringify(await datos('djmax')));
await como('ana');
comprobar('ana tampoco ve al menor en la lista del DJ', !(await lista('seguidores_de', 'djmax')).includes('nino'));
await como('nino');
comprobar('el menor se ve a sí mismo en la lista', (await lista('seguidores_de', 'djmax')).includes('nino'));
comprobar('el menor ve a quién sigue', JSON.stringify(await lista('seguidos_de', 'nino')) === '["djmax"]');
await amigos('nino', 'beto');
await como('beto');
comprobar('un amigo del menor sí lo ve en la lista del DJ', (await lista('seguidores_de', 'djmax')).includes('nino'));
r = await seguir('nino');
comprobar('un amigo sí puede seguir al menor', r.estado === 'siguiendo');
await admin();
comprobar('y el aviso del amigo al menor sí se anota',
  Number(await uno(`select count(*) from seguidores_avisos where para = $1 and de = $2`, [personas.nino, personas.beto])) === 1);
await como('ana');
comprobar('un desconocido no ve los seguidores del menor', (await lista('seguidores_de', 'nino')).length === 0);
await como('nino');
await q(`select quitar_amigo($1)`, [personas.beto]);
await admin();
comprobar('al dejar de ser amigos se borra el seguimiento al menor',
  Number(await uno(`select count(*) from seguidores where a = $1`, [personas.nino])) === 0);
comprobar('pero el menor sigue siguiendo al DJ público',
  Number(await uno(`select count(*) from seguidores where quien = $1 and a = $2`, [personas.nino, personas.djmax])) === 1);

// ---------------------------------------------------------------- bloqueos
await como('ana');
comprobar('antes del bloqueo: ana sigue al DJ y el DJ a ana', (await datos('djmax')).lo_sigo === true && (await datos('djmax')).me_sigue === true);
await como('djmax');
await q(`select bloquear($1)`, [personas.ana]);
await admin();
comprobar('bloquear borra el seguimiento en los dos sentidos',
  Number(await uno(`select count(*) from seguidores where (quien = $1 and a = $2) or (quien = $2 and a = $1)`, [personas.djmax, personas.ana])) === 0);
comprobar('bloquear sigue funcionando (el bloqueo quedó)',
  Number(await uno(`select count(*) from bloqueos where quien = $1 and a = $2`, [personas.djmax, personas.ana])) === 1);
await como('ana');
r = await seguir('djmax');
comprobar('con bloqueo no se puede volver a seguir', r.estado === 'no_disponible');
comprobar('con bloqueo perfil_seguimiento es null', (await datos('djmax')) === null);
comprobar('con bloqueo las listas salen vacías', (await lista('seguidores_de', 'djmax')).length === 0);
await como('djmax');
r = await seguir('ana');
comprobar('quien bloquea tampoco puede seguir', r.estado === 'no_disponible');
// el bloqueo entre terceros oculta en la lista
await como('beto');
await q(`select bloquear($1)`, [personas.caro]);
comprobar('beto no ve a caro (bloqueada) en la lista del DJ', !(await lista('seguidores_de', 'djmax')).includes('caro'));
await como('caro');
comprobar('caro no ve a beto en la lista del DJ', !(await lista('seguidores_de', 'djmax')).includes('beto'));
comprobar('caro se ve a sí misma', (await lista('seguidores_de', 'djmax')).includes('caro'));
await como('djmax');
await q(`select desbloquear($1)`, [personas.ana]);
await como('ana');
r = await seguir('djmax');
comprobar('tras desbloquear se puede volver a seguir', r.estado === 'siguiendo');

// ---------------------------------------------------------------- tope diario
await admin();
await q(`insert into auth.users (id, email, raw_user_meta_data)
         select gen_random_uuid(), 'm' || g || '@p.test', jsonb_build_object('usuario', 'masa' || g, 'nombre', 'Masa ' || g)
         from generate_series(1, 201) g`);
await q(`update perfiles set fecha_nacimiento = '1990-01-01' where usuario like 'masa%'`);
await q(`insert into seguidores (quien, a) select $1, id from perfiles where usuario like 'masa%' and usuario <> 'masa201'`, [personas.caro]);
await como('caro');
r = await seguir('masa201');
comprobar('200 seguimientos en un día: tope', r.estado === 'limite', JSON.stringify(r));
await admin();
await q(`update seguidores set creado = now() - interval '2 days' where quien = $1`, [personas.caro]);
await como('caro');
r = await seguir('masa201');
comprobar('pasado el día se puede seguir otra vez', r.estado === 'siguiendo');

// ---------------------------------------------------------------- el chat sigue siendo de amigos
await como('ana');
await falla('seguir no abre el chat', () => q(`select abrir_chat($1)`, [personas.djmax]), /amigos/);

// ---------------------------------------------------------------- seguridad
await como('ana');
await falla('la tabla seguidores no se lee directo', () => q(`select * from seguidores`), /permission|denied/i);
await falla('la tabla seguidores no se escribe directo',
  () => q(`insert into seguidores (quien, a) values ($1, $2)`, [personas.ana, personas.priv]), /permission|denied/i);
await falla('los avisos no se leen desde la app', () => q(`select * from seguidores_avisos`), /permission|denied/i);
await falla('puedo_seguir es interna', () => q(`select puedo_seguir($1)`, [personas.djmax]), /permission|denied/i);
await anonimo();
await falla('sin sesión no se sigue', () => q(`select seguir('djmax')`), /permission|denied/i);
await admin();
for (const f of ['seguir(text)', 'dejar_de_seguir(text)', 'seguidores_de(text, integer, integer, text)',
  'seguidos_de(text, integer, integer, text)', 'perfil_seguimiento(text)']) {
  comprobar('anon no llama ' + f, (await uno(`select has_function_privilege('anon', 'public.${f}', 'execute')`)) === false);
  comprobar('authenticated sí llama ' + f, (await uno(`select has_function_privilege('authenticated', 'public.${f}', 'execute')`)) === true);
}
comprobar('ver_perfil no se tocó', (await uno(`select count(*)::int from pg_proc where proname = 'ver_perfil'`)) === 1);
await q(`delete from auth.users where id = $1`, [personas.djmax]);
comprobar('al borrar una cuenta se van sus seguimientos y avisos',
  Number(await uno(`select (select count(*) from seguidores where quien = $1 or a = $1)
                         + (select count(*) from seguidores_avisos where para = $1 or de = $1)`, [personas.djmax])) === 0);

console.log(`\n${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
