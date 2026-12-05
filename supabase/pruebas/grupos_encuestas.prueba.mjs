// Pruebas de supabase/grupos_encuestas.sql sobre PGlite (Postgres sin servidor).
//
//   node supabase/pruebas/grupos_encuestas.prueba.mjs
//
// Carga esquema.sql + social.sql + grupos.sql + grupos_encuestas.sql (el último dos veces: debe poder
// repetirse) y prueba: crear (canciones y texto, validaciones, tope diario, silenciados), el texto que
// leen las apps viejas, votar (una / varias, cambiar, quitar), solo miembros, cierre por tiempo y a mano
// (quién puede), ganadora y empate, anónima de verdad, menores sin nombre, bloqueos, ocultas y borrado.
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
await db.exec(`
create schema realtime;
create table realtime.enviados (n serial, payload jsonb, evento text, tema text, privado boolean);
create function realtime.send(payload jsonb, event text, topic text, private boolean default true)
returns void language sql as $$ insert into realtime.enviados (payload, evento, tema, privado) values ($1, $2, $3, $4) $$;
grant usage on schema realtime to anon, authenticated;
grant select, insert, update, delete on storage.objects to authenticated;
`);
await db.exec(sql('esquema.sql'));
await db.exec(sql('social.sql'));
await db.exec(sql('grupos.sql'));
await db.exec(sql('grupos_encuestas.sql'));
await db.exec(sql('grupos_encuestas.sql')); // repetible
await db.exec(sql('grupos.sql'));            // volver a pegar grupos.sql después no rompe las encuestas
await db.exec(sql('grupos_encuestas.sql'));

const personas = {};
async function nuevaPersona(usuario, nacimiento = '1995-05-05') {
  const r = await db.query(
    `insert into auth.users (id, email, raw_user_meta_data)
     values (gen_random_uuid(), $1, jsonb_build_object('usuario', $2::text, 'nombre', $2::text)) returning id`,
    [usuario + '@prueba.test', usuario]);
  personas[usuario] = r.rows[0].id;
  if (nacimiento) await db.query(`update perfiles set fecha_nacimiento = $2::date where id = $1`, [personas[usuario], nacimiento]);
}

let ok = 0, mal = 0;
function comprobar(nombre, cond, detalle = '') {
  if (cond) ok++; else { mal++; console.log('  FALLA: ' + nombre + (detalle ? '  -> ' + detalle : '')); }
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
async function volver() { if (quienSoy === '__admin') await admin(); else if (quienSoy === '__anon') await anonimo(); else await como(quienSoy); }
async function q(t, p = []) { return (await db.query(t, p)).rows; }
function valor(v) {
  if (v === null || v === undefined) return v;
  if (Array.isArray(v) && v.every((x) => typeof x === 'number')) return v; // int[] / bigint[] van tal cual
  return typeof v === 'object' ? JSON.stringify(v) : v;
}
async function rpc(nombre, args = {}) {
  const claves = Object.keys(args);
  const r = await db.query(`select public.${nombre}(${claves.map((k, i) => `${k} => $${i + 1}`).join(', ')}) as r`,
    claves.map((k) => valor(args[k])));
  return r.rows.length === 1 ? r.rows[0].r : r.rows.map((x) => x.r);
}
async function lista(nombre, args = {}) {
  const claves = Object.keys(args);
  const r = await db.query(`select * from public.${nombre}(${claves.map((k, i) => `${k} => $${i + 1}`).join(', ')}) as r`,
    claves.map((k) => valor(args[k])));
  return r.rows.map((x) => x.r);
}
async function falla(nombre, fn, patron) {
  try { await fn(); comprobar(nombre, false, 'no falló'); }
  catch (e) { comprobar(nombre, patron ? patron.test(String(e.message)) : true, String(e.message)); }
  await volver();
}

for (const u of ['ana', 'beto', 'carla', 'dani', 'eva', 'fuera']) await nuevaPersona(u);
await nuevaPersona('nina', '2012-03-03');   // menor de edad
await nuevaPersona('sinfecha', null);      // no se sabe si es mayor

const despacito = { video_id: 'kJQP7kiw5Fk', titulo: 'Despacito', artista: 'Luis Fonsi', miniatura: 'https://i.ytimg.com/vi/kJQP7kiw5Fk/hq.jpg', duracion: '282', extra: 'x' };
const gasolina = { video_id: 'CCF1_jI8Prk', titulo: 'Gasolina', artista: 'Daddy Yankee', miniatura: 'https://malo.com/x.jpg' };
const tusa = { video_id: 'tbneQDc2H3I', titulo: 'Tusa', artista: 'Karol G' };

// ================================================================ preparar el grupo
await como('ana');
const g = await rpc('grupo_crear', { p_nombre: 'Reggaetón Lima', p_tipo: 'abierto' });
for (const u of ['beto', 'carla', 'dani', 'eva', 'nina', 'sinfecha']) { await como(u); await rpc('grupo_unirse', { p_grupo: g.id }); }

// ================================================================ crear
await anonimo();
await falla('sin cuenta no se crea', () => rpc('grupo_encuesta_crear', { p_grupo: g.id, p_pregunta: '¿Cuál?', p_opciones: [{ texto: 'a' }, { texto: 'b' }] }), /permission denied|entra con tu cuenta/);
await como('fuera');
await falla('quien no está en el grupo no crea', () => rpc('grupo_encuesta_crear', { p_grupo: g.id, p_pregunta: '¿Cuál?', p_opciones: [{ texto: 'a' }, { texto: 'b' }] }), /no estás en este grupo/);

await como('beto');
const e1 = await rpc('grupo_encuesta_crear', {
  p_grupo: g.id, p_pregunta: '  ¿Cuál ponemos?  ',
  p_opciones: [{ pista: despacito }, { pista: gasolina }, { texto: '  Ninguna, salsa  ' }],
  p_varias: false, p_anonima: false, p_horas: 24,
});
comprobar('crea: vuelve el mensaje con la encuesta dentro', e1.id && e1.encuesta && e1.encuesta.mensaje === e1.id && e1.mio === true, JSON.stringify(e1).slice(0, 300));
comprobar('pregunta limpia', e1.encuesta.pregunta === '¿Cuál ponemos?');
comprobar('3 opciones numeradas 0..2', e1.encuesta.opciones.map((o) => o.n).join() === '0,1,2');
comprobar('la canción va limpia (sin campos extra)', e1.encuesta.opciones[0].pista.video_id === 'kJQP7kiw5Fk' && !('extra' in e1.encuesta.opciones[0].pista) && e1.encuesta.opciones[0].pista.duracion === 282);
comprobar('NO se cuela una imagen cualquiera como carátula', e1.encuesta.opciones[1].pista.miniatura === '');
comprobar('opción de texto limpia', e1.encuesta.opciones[2].texto === 'Ninguna, salsa' && e1.encuesta.opciones[2].pista === null);
comprobar('cierra en 24 h', Math.abs(new Date(e1.encuesta.cierra) - Date.now() - 24 * 3600e3) < 120e3, e1.encuesta.cierra);
comprobar('abierta, sin votos, quien la creó puede cerrarla', e1.encuesta.abierta === true && e1.encuesta.votantes === 0 && e1.encuesta.puedo_cerrar === true && e1.encuesta.mia === true);
// lo que ve una app vieja: un mensaje de texto normal y entendible
comprobar('app vieja: texto con la marca y la pregunta', e1.texto.startsWith('📊 Encuesta: ¿Cuál ponemos?'), e1.texto);
comprobar('app vieja: las opciones se leen', e1.texto.includes('1. ♪ Despacito — Luis Fonsi') && e1.texto.includes('3. Ninguna, salsa'), e1.texto);
comprobar('app vieja: pide actualizar', e1.texto.endsWith('Actualiza Caudal para votar.'));
comprobar('app vieja: sin pista ni audio (es texto)', e1.pista === null && e1.audio === null);
await como('carla');
const vistos = await lista('grupo_mensajes', { p_grupo: g.id });
comprobar('grupo_mensajes (lo que usan las viejas) la trae como texto', vistos.some((x) => x.id === e1.id && x.texto.startsWith('📊 Encuesta:')));
comprobar('mis_grupos: la vista previa es la encuesta', (await lista('mis_grupos'))[0].ultimo_mensaje.texto.startsWith('📊 Encuesta:'));
comprobar('aviso de Realtime «nuevo» con solo el número', await (async () => {
  await admin(); const r = await q(`select * from realtime.enviados where tema = $1 order by n desc limit 1`, ['grupo-' + g.id]);
  await como('carla'); return r.length && r[0].evento === 'nuevo' && Object.keys(r[0].payload).join() === 'id' && r[0].payload.id == e1.id;
})());

await como('beto');
await falla('pregunta corta', () => rpc('grupo_encuesta_crear', { p_grupo: g.id, p_pregunta: 'ab', p_opciones: [{ texto: 'a' }, { texto: 'b' }] }), /muy corta/);
await falla('una sola opción', () => rpc('grupo_encuesta_crear', { p_grupo: g.id, p_pregunta: '¿Cuál?', p_opciones: [{ texto: 'a' }] }), /2 a 6/);
await falla('siete opciones', () => rpc('grupo_encuesta_crear', { p_grupo: g.id, p_pregunta: '¿Cuál?', p_opciones: [1, 2, 3, 4, 5, 6, 7].map((n) => ({ texto: 'op' + n })) }), /2 a 6/);
await falla('opciones repetidas (texto, sin importar mayúsculas)', () => rpc('grupo_encuesta_crear', { p_grupo: g.id, p_pregunta: '¿Cuál?', p_opciones: [{ texto: 'Salsa' }, { texto: 'salsa' }] }), /iguales/);
await falla('opciones repetidas (misma canción)', () => rpc('grupo_encuesta_crear', { p_grupo: g.id, p_pregunta: '¿Cuál?', p_opciones: [{ pista: despacito }, { pista: { ...despacito, titulo: 'otra' } }] }), /iguales/);
await falla('opción vacía', () => rpc('grupo_encuesta_crear', { p_grupo: g.id, p_pregunta: '¿Cuál?', p_opciones: [{ texto: '   ' }, { texto: 'b' }] }), /canción o un texto/);
await falla('canción con id raro', () => rpc('grupo_encuesta_crear', { p_grupo: g.id, p_pregunta: '¿Cuál?', p_opciones: [{ pista: { video_id: '<script>' } }, { texto: 'b' }] }), /no se puede compartir/);
await falla('cierre que no es de la lista', () => rpc('grupo_encuesta_crear', { p_grupo: g.id, p_pregunta: '¿Cuál?', p_opciones: [{ texto: 'a' }, { texto: 'b' }], p_horas: 5 }), /1 hora, 24 horas, 3 días o nunca/);
await falla('nadie lee las tablas directo', () => q('select * from public.grupo_encuestas'), /permission denied/);
await falla('nadie vota directo en la tabla', () => q(`insert into public.grupo_encuesta_votos (encuesta, opcion, user_id) values ($1, 0, auth.uid())`, [e1.id]), /permission denied/);
await falla('las ayudas internas no se llaman desde la app', () => q(`select public.grupo_encuesta_visible($1)`, [e1.id]), /permission denied/);

// sin cierre y de varias respuestas, anónima
const e2 = await rpc('grupo_encuesta_crear', {
  p_grupo: g.id, p_pregunta: '¿Qué escuchamos el viernes?',
  p_opciones: [{ pista: despacito }, { pista: tusa }, { pista: gasolina }, { texto: 'Cumbia' }],
  p_varias: true, p_anonima: true, p_horas: 0,
});
comprobar('sin cierre: cierra = null', e2.encuesta.cierra === null && e2.encuesta.varias === true && e2.encuesta.anonima === true);
// 1 hora
const e3 = await rpc('grupo_encuesta_crear', { p_grupo: g.id, p_pregunta: '¿Rock o pop?', p_opciones: [{ texto: 'Rock' }, { texto: 'Pop' }], p_horas: 1 });
comprobar('1 hora', Math.abs(new Date(e3.encuesta.cierra) - Date.now() - 3600e3) < 120e3);

// ================================================================ votar
await como('fuera');
await falla('quien no está en el grupo no vota', () => rpc('grupo_encuesta_votar', { p_encuesta: e1.id, p_opciones: [0] }), /no estás en este grupo/);
await falla('quien no está no ve las encuestas', () => lista('grupo_encuestas_ver', { p_grupo: g.id, p_mensajes: [e1.id] }), /no estás en este grupo/);

await como('carla');
let r = await rpc('grupo_encuesta_votar', { p_encuesta: e1.id, p_opciones: [0] });
comprobar('carla vota Despacito', r.opciones[0].votos === 1 && r.opciones[0].mio === true && r.he_votado === true && r.votantes === 1);
comprobar('con nombres: sale carla', r.opciones[0].votantes.length === 1 && r.opciones[0].votantes[0].usuario === 'carla' && r.opciones[0].sin_nombre === 0);
await falla('una sola opción: no se eligen dos', () => rpc('grupo_encuesta_votar', { p_encuesta: e1.id, p_opciones: [0, 1] }), /una sola opción/);
await falla('opción que no existe', () => rpc('grupo_encuesta_votar', { p_encuesta: e1.id, p_opciones: [5] }), /no existe/);
await falla('opción negativa', () => rpc('grupo_encuesta_votar', { p_encuesta: e1.id, p_opciones: [-1] }), /no existe/);
r = await rpc('grupo_encuesta_votar', { p_encuesta: e1.id, p_opciones: [1] });
comprobar('cambiar el voto: no se duplica', r.opciones[0].votos === 0 && r.opciones[1].votos === 1 && r.votantes === 1);
r = await rpc('grupo_encuesta_votar', { p_encuesta: e1.id, p_opciones: [1, 1] });
comprobar('el mismo número dos veces cuenta una', r.opciones[1].votos === 1);
r = await rpc('grupo_encuesta_votar', { p_encuesta: e1.id, p_opciones: [] });
comprobar('quitar el voto', r.votantes === 0 && r.he_votado === false);
await rpc('grupo_encuesta_votar', { p_encuesta: e1.id, p_opciones: [0] });
comprobar('aviso de Realtime «encuesta» al votar', await (async () => {
  await admin(); const x = await q(`select * from realtime.enviados where tema = $1 order by n desc limit 1`, ['grupo-' + g.id]);
  await como('carla'); return x[0].evento === 'encuesta' && x[0].payload.id == e1.id;
})());
for (const [u, op] of [['ana', 0], ['dani', 1], ['eva', 0], ['nina', 0], ['sinfecha', 1]]) { await como(u); await rpc('grupo_encuesta_votar', { p_encuesta: e1.id, p_opciones: [op] }); }

await como('beto');
let [v1] = await lista('grupo_encuestas_ver', { p_grupo: g.id, p_mensajes: [e1.id] });
comprobar('cuenta bien: 4 a Despacito, 2 a Gasolina, 6 personas', v1.opciones[0].votos === 4 && v1.opciones[1].votos === 2 && v1.votantes === 6, JSON.stringify(v1.opciones.map((o) => o.votos)));
const nombres0 = v1.opciones[0].votantes.map((x) => x.usuario);
comprobar('el menor NO sale con nombre, pero cuenta', !nombres0.includes('nina') && v1.opciones[0].sin_nombre === 1, nombres0.join());
comprobar('quien no tiene fecha tampoco sale con nombre', !v1.opciones[1].votantes.some((x) => x.usuario === 'sinfecha') && v1.opciones[1].sin_nombre === 1);
comprobar('de quien votó solo se da id/usuario/nombre/foto', Object.keys(v1.opciones[0].votantes[0]).sort().join() === 'foto_url,id,nombre,usuario');
comprobar('abierta: todavía no hay ganadora', v1.opciones.every((o) => o.ganadora === false));
comprobar('beto no votó: he_votado falso y nada mío', v1.he_votado === false && v1.opciones.every((o) => !o.mio));

// varias respuestas y anónima
await como('carla');
r = await rpc('grupo_encuesta_votar', { p_encuesta: e2.id, p_opciones: [0, 1, 3] });
comprobar('varias: se eligen tres', r.opciones[0].votos === 1 && r.opciones[1].votos === 1 && r.opciones[3].votos === 1 && r.votantes === 1);
comprobar('anónima: no sale nadie con nombre', r.opciones.every((o) => o.votantes.length === 0) && r.opciones[0].sin_nombre === 1);
comprobar('anónima: yo sí sé lo que voté', r.opciones[0].mio === true && r.opciones[2].mio === false);
await como('ana');  // dueña del grupo
[v1] = await lista('grupo_encuestas_ver', { p_grupo: g.id, p_mensajes: [e2.id] });
comprobar('anónima también para quien modera', v1.opciones.every((o) => o.votantes.length === 0) && JSON.stringify(v1).indexOf(personas.carla) === -1);

// ================================================================ bloqueos
await como('eva'); await rpc('bloquear', { p_otro: personas.carla });
[v1] = await lista('grupo_encuestas_ver', { p_grupo: g.id, p_mensajes: [e1.id] });
comprobar('eva no ve a carla en la lista de quién votó (la bloqueó)', !v1.opciones[0].votantes.some((x) => x.usuario === 'carla') && v1.opciones[0].votos === 4);
await como('carla');
const ec = await rpc('grupo_encuesta_crear', { p_grupo: g.id, p_pregunta: '¿Me bloqueaste?', p_opciones: [{ texto: 'Sí' }, { texto: 'No' }] });
await como('eva');
comprobar('eva no ve la encuesta de quien bloqueó', (await lista('grupo_encuestas_ver', { p_grupo: g.id, p_mensajes: [ec.id] })).length === 0);
await falla('ni puede votarla', () => rpc('grupo_encuesta_votar', { p_encuesta: ec.id, p_opciones: [0] }), /no existe/);
await como('carla');
await falla('ni quien fue bloqueado... al revés tampoco se cuela: carla no ve la de eva', async () => {
  await como('eva'); const ee = await rpc('grupo_encuesta_crear', { p_grupo: g.id, p_pregunta: '¿Y tú?', p_opciones: [{ texto: 'a' }, { texto: 'b' }] });
  await como('carla'); await rpc('grupo_encuesta_votar', { p_encuesta: ee.id, p_opciones: [0] });
}, /no existe/);

// ================================================================ cerrar
await como('dani');
await falla('un miembro cualquiera no cierra la encuesta ajena', () => rpc('grupo_encuesta_cerrar', { p_encuesta: e1.id }), /quien hizo la encuesta o quien modera/);
[v1] = await lista('grupo_encuestas_ver', { p_grupo: g.id, p_mensajes: [e1.id] });
comprobar('y no se le ofrece', v1.puedo_cerrar === false);
await como('beto');
r = await rpc('grupo_encuesta_cerrar', { p_encuesta: e1.id });
comprobar('quien la creó la cierra', r.abierta === false && r.cerrada_en !== null);
comprobar('cerrada: ganadora Despacito (4 votos) y solo ella', r.opciones[0].ganadora === true && r.opciones.filter((o) => o.ganadora).length === 1);
comprobar('cerrada: ya no se ofrece cerrar', r.puedo_cerrar === false);
r = await rpc('grupo_encuesta_cerrar', { p_encuesta: e1.id });
comprobar('cerrar dos veces no rompe nada', r.abierta === false);
await como('dani');
await falla('después del cierre no se vota', () => rpc('grupo_encuesta_votar', { p_encuesta: e1.id, p_opciones: [1] }), /ya cerró/);
await falla('ni se quita el voto', () => rpc('grupo_encuesta_votar', { p_encuesta: e1.id, p_opciones: [] }), /ya cerró/);

// la dueña del grupo cierra la de otro; empate = dos ganadoras
await como('dani'); await rpc('grupo_encuesta_votar', { p_encuesta: e3.id, p_opciones: [0] });
await como('eva'); await rpc('grupo_encuesta_votar', { p_encuesta: e3.id, p_opciones: [1] });
await como('ana');
r = await rpc('grupo_encuesta_cerrar', { p_encuesta: e3.id });
comprobar('quien modera el grupo cierra la de otro', r.abierta === false);
comprobar('empate: las dos son ganadoras', r.opciones.every((o) => o.ganadora === true));
// cerrada sin votos: no hay ganadora
await como('beto');
const e4 = await rpc('grupo_encuesta_crear', { p_grupo: g.id, p_pregunta: '¿Nadie vota?', p_opciones: [{ texto: 'a' }, { texto: 'b' }] });
r = await rpc('grupo_encuesta_cerrar', { p_encuesta: e4.id });
comprobar('sin votos: ninguna ganadora', r.opciones.every((o) => o.ganadora === false));

// cierre por tiempo
await admin();
await q(`update grupo_encuestas set cierra = now() - interval '1 minute' where mensaje = $1`, [e2.id]);
await como('dani');
await falla('pasada la hora de cierre no se vota', () => rpc('grupo_encuesta_votar', { p_encuesta: e2.id, p_opciones: [0] }), /ya cerró/);
[v1] = await lista('grupo_encuestas_ver', { p_grupo: g.id, p_mensajes: [e2.id] });
comprobar('cerrada por tiempo: cerrada_en = la hora de cierre y con ganadora', v1.abierta === false && v1.cerrada_en !== null && v1.opciones.filter((o) => o.ganadora).length === 3);

// ================================================================ ver varias a la vez, solo las del grupo
await como('ana');
const otro = await rpc('grupo_crear', { p_nombre: 'Otro grupo', p_tipo: 'privado' });
const eo = await rpc('grupo_encuesta_crear', { p_grupo: otro.id, p_pregunta: '¿Secreto?', p_opciones: [{ texto: 'a' }, { texto: 'b' }] });
await como('beto');
let varias = await lista('grupo_encuestas_ver', { p_grupo: g.id, p_mensajes: [e1.id, e2.id, e3.id, eo.id, 999999] });
comprobar('ver: trae las del grupo, ignora las de otro grupo y las que no existen', varias.map((x) => x.mensaje).join() === [e1.id, e2.id, e3.id].join(), varias.map((x) => x.mensaje).join());
await falla('no se vota una encuesta de un grupo donde no estás', () => rpc('grupo_encuesta_votar', { p_encuesta: eo.id, p_opciones: [0] }), /no estás en este grupo/);
comprobar('un mensaje de texto que imita la marca no es encuesta', await (async () => {
  const falso = await rpc('grupo_enviar', { p_grupo: g.id, p_texto: '📊 Encuesta: ¿falsa?' });
  return (await lista('grupo_encuestas_ver', { p_grupo: g.id, p_mensajes: [falso.id] })).length === 0;
})());

// ================================================================ ocultas por reportes
await como('dani');
const e5 = await rpc('grupo_encuesta_crear', { p_grupo: g.id, p_pregunta: '¿Algo feo?', p_opciones: [{ texto: 'a' }, { texto: 'b' }] });
for (const u of ['carla', 'beto', 'nina']) { await como(u); await rpc('grupo_reportar', { p_mensaje: e5.id, p_motivo: 'feo' }); }
await como('carla');
comprobar('oculta por reportes: los demás no la ven', (await lista('grupo_encuestas_ver', { p_grupo: g.id, p_mensajes: [e5.id] })).length === 0);
await falla('ni la votan', () => rpc('grupo_encuesta_votar', { p_encuesta: e5.id, p_opciones: [0] }), /no existe/);
await como('ana');
comprobar('quien modera sí la ve (para decidir)', (await lista('grupo_encuestas_ver', { p_grupo: g.id, p_mensajes: [e5.id] })).length === 1);
await falla('pero no se vota mientras está oculta', () => rpc('grupo_encuesta_votar', { p_encuesta: e5.id, p_opciones: [0] }), /oculta/);

// ================================================================ silenciados, grupo cerrado, tope del día, spam
await como('ana');
await rpc('grupo_silenciar', { p_grupo: g.id, p_usuario: personas.dani, p_minutos: 30 });
await como('dani');
await falla('silenciado no crea encuestas', () => rpc('grupo_encuesta_crear', { p_grupo: g.id, p_pregunta: '¿Hola?', p_opciones: [{ texto: 'a' }, { texto: 'b' }] }), /silenció/);
await como('ana');
await rpc('grupo_silenciar', { p_grupo: g.id, p_usuario: personas.dani, p_minutos: 0 });

await como('eva');
await admin();
await q(`update grupo_mensajes set creado = creado - interval '1 minute'`);
await como('eva');
// eva ya hizo 1 hoy; con 9 más llega a 10 (el freno de mensajes se esquiva corriendo el reloj)
for (let i = 0; i < 9; i++) {
  await rpc('grupo_encuesta_crear', { p_grupo: g.id, p_pregunta: '¿Encuesta ' + i + '?', p_opciones: [{ texto: 'a' }, { texto: 'b' }] });
  if (i % 7 === 6) { await admin(); await q(`update grupo_mensajes set creado = creado - interval '1 minute' where autor = $1`, [personas.eva]); await como('eva'); }
}
await falla('11.ª encuesta del día se frena', () => rpc('grupo_encuesta_crear', { p_grupo: g.id, p_pregunta: '¿Otra más?', p_opciones: [{ texto: 'a' }, { texto: 'b' }] }), /10 encuestas hoy/);
await admin();
await q(`update grupo_encuestas set creado = creado - interval '25 hours' where autor = $1`, [personas.eva]);
await q(`update grupo_mensajes set creado = creado - interval '1 minute' where autor = $1`, [personas.eva]);
await como('eva');
comprobar('al día siguiente vuelve a poder', !!(await rpc('grupo_encuesta_crear', { p_grupo: g.id, p_pregunta: '¿Nuevo día?', p_opciones: [{ texto: 'a' }, { texto: 'b' }] })).encuesta);

await como('carla');
await admin(); await q(`update grupo_mensajes set creado = creado - interval '1 minute' where autor = $1`, [personas.carla]); await como('carla');
for (let i = 0; i < 8; i++) await rpc('grupo_enviar', { p_grupo: g.id, p_texto: 'spam ' + i });
await falla('las encuestas cuentan en el freno de spam', () => rpc('grupo_encuesta_crear', { p_grupo: g.id, p_pregunta: '¿Spam?', p_opciones: [{ texto: 'a' }, { texto: 'b' }] }), /muy rápido/);

// borrar el mensaje se lleva la encuesta y sus votos
await como('beto');
await rpc('grupo_mensaje_accion', { p_mensaje: e1.id, p_accion: 'borrar' });
await admin();
comprobar('borrar el mensaje borra la encuesta y sus votos',
  (await q(`select 1 from grupo_encuestas where mensaje = $1 union all select 1 from grupo_encuesta_votos where encuesta = $1`, [e1.id])).length === 0);

// grupo cerrado por la moderación de Caudal: no se crea ni se vota
await q(`insert into public.moderadores (user_id) values ($1)`, [personas.fuera]);
await como('fuera');
await rpc('grupo_cerrar', { p_grupo: g.id });
await como('beto');
await falla('grupo cerrado: no se crean encuestas', () => rpc('grupo_encuesta_crear', { p_grupo: g.id, p_pregunta: '¿Hola?', p_opciones: [{ texto: 'a' }, { texto: 'b' }] }), /cerrado/);
await falla('grupo cerrado: no se vota', () => rpc('grupo_encuesta_votar', { p_encuesta: e4.id, p_opciones: [0] }), /cerrado/);

// salir del grupo: ya no se vota
await como('dani');
await rpc('grupo_salir', { p_grupo: g.id });
await falla('quien salió del grupo ya no vota', () => rpc('grupo_encuesta_votar', { p_encuesta: e2.id, p_opciones: [0] }), /no estás en este grupo/);

// borrar la cuenta se lleva sus votos
await admin();
await q(`delete from auth.users where id = $1`, [personas.carla]);
comprobar('cuenta borrada: sin votos suyos', (await q(`select 1 from grupo_encuesta_votos where user_id = $1`, [personas.carla])).length === 0);

console.log(`\n${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
