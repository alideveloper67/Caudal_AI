// Pruebas de supabase/perfil_social.sql (notas, presentación, racha, vitrina musical, visitas, ánimo,
// mural, perfil completo y cumpleaños) sobre PGlite.
//
//   node supabase/pruebas/perfil_social.prueba.mjs
//
// Carga todo lo que va antes y ejecuta perfil_social.sql DOS veces (se puede repetir sin romper).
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
  'logros.sql', 'cumpleanos.sql', 'perfil_publico_defecto.sql', 'perfil_social.sql', 'perfil_social.sql']) {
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
const social = (u) => uno(`select perfil_social($1)`, [u]);
const cancion = (id, titulo = 'Canción ' + id) => JSON.stringify({ video_id: id, titulo, artista: 'Artista', miniatura: 'https://i.ytimg.com/vi/' + id + '/hq.jpg', basura: 'x' });

// ana: adulta y pública (el perfil queda público solo, perfil_publico_defecto.sql)
// beto, dani, eva: amigos adultos de ana · caro: adulta, privada, no es amiga · menor: amigo menor de edad
// cumple: cumple años HOY (día de Lima) y es amiga de beto
const adulto = `'1990-05-05'::date`;
for (const [u, n] of [['ana', adulto], ['beto', adulto], ['caro', adulto], ['dani', adulto], ['eva', adulto],
  ['menor', `((now() at time zone 'America/Lima')::date - interval '15 years')::date`],
  ['cumple', `((now() at time zone 'America/Lima')::date - interval '30 years')::date`],
  ['fan', adulto]]) await nuevaPersona(u, n);
await admin();
for (const u of ['beto', 'dani', 'eva', 'menor']) await amistad('ana', u);
await amistad('beto', 'cumple');
await como('caro');
await q(`update perfiles set perfil_publico = false where id = auth.uid()`);
await admin();
comprobar('ana quedó pública (perfil por defecto)', (await uno(`select perfil_publico from perfiles where usuario = 'ana'`)) === true);
comprobar('el menor nunca es público', (await uno(`select perfil_publico from perfiles where usuario = 'menor'`)) === false);

// ================================================================ 1. notas
console.log('Notas');
await como('ana');
let nota = await uno(`select publicar_nota($1::jsonb, $2)`, [cancion('aaaaaaaaaaa', 'Primera'), '  Hoy   suena\n esto  ']);
comprobar('publicar devuelve la nota', nota && nota.cancion.video_id === 'aaaaaaaaaaa' && nota.es_mia === true, JSON.stringify(nota));
comprobar('la canción se guarda solo con sus cuatro claves', JSON.stringify(Object.keys(nota.cancion).sort()) === '["artista","miniatura","titulo","video_id"]');
comprobar('el texto queda limpio (espacios y saltos)', nota.texto === 'Hoy suena esto', nota.texto);
const notaLarga = await uno(`select publicar_nota($1::jsonb, $2)`, [cancion('bbbbbbbbbbb', 'Segunda'), 'x'.repeat(200)]);
comprobar('el texto se corta a 60 letras', notaLarga.texto.length === 60);
await admin();
comprobar('publicar otra reemplaza la anterior: solo queda una nota de ana', (await uno(`select count(*)::int from notas_perfil where user_id = $1`, [personas.ana])) === 1);
comprobar('la nota dura 24 horas', (await uno(`select round(extract(epoch from vence - creado) / 3600)::int from notas_perfil where user_id = $1`, [personas.ana])) === 24);
await como('ana');
await falla('una nota sin canción no entra', () => q(`select publicar_nota('{"titulo":"sin id"}'::jsonb, 'hola')`), /Elige una canción/);
await falla('un video_id raro no entra', () => q(`select publicar_nota('{"video_id":"<script>"}'::jsonb, '')`), /Elige una canción/);
await falla('sin sesión no se publica', async () => { await anonimo(); await q(`select publicar_nota($1::jsonb, '')`, [cancion('ccccccccccc')]); }, /permission denied/i);
await como('ana');
await falla('las tablas no se leen directamente', () => q(`select * from notas_perfil`), /permission denied/i);
await falla('ni se escriben directamente', () => q(`insert into notas_perfil (user_id, cancion) values (auth.uid(), '{}'::jsonb)`), /permission denied/i);

// quién la ve
await como('beto');
nota = await uno(`select nota_de('ana')`);
comprobar('un amigo ve la nota', nota && nota.cancion.titulo === 'Segunda' && nota.es_mia === false, JSON.stringify(nota));
comprobar('al amigo no le llegan los nombres de las reacciones', Array.isArray(nota.reacciones) && nota.reacciones.length === 0);
await como('fan');
comprobar('un extraño ve la nota de un perfil público', (await uno(`select nota_de('ana')`))?.cancion?.video_id === 'bbbbbbbbbbb');
await como('caro');
await q(`select publicar_nota($1::jsonb, 'secreta')`, [cancion('ddddddddddd')]);
await como('fan');
comprobar('la nota de un perfil privado NO la ve un extraño', (await uno(`select nota_de('caro')`)) === null);
await como('menor');
await q(`select publicar_nota($1::jsonb, 'soy menor')`, [cancion('eeeeeeeeeee')]);
await como('fan');
comprobar('la nota de un menor NO la ve un extraño', (await uno(`select nota_de('menor')`)) === null);
await como('ana');
comprobar('la nota de un menor SÍ la ve su amiga', (await uno(`select nota_de('menor')`))?.texto === 'soy menor');

// fila de notas de amigos
await como('beto');
await q(`select publicar_nota($1::jsonb, 'la de beto')`, [cancion('fffffffffff')]);
let fila = await uno(`select notas_amigos()`);
comprobar('la fila trae primero la mía', fila[0]?.usuario === 'beto' && fila[0]?.es_mia === true, JSON.stringify(fila.map((x) => x.usuario)));
comprobar('y la de mi amiga ana', fila.some((x) => x.usuario === 'ana'));
comprobar('pero no la de quien no es mi amigo (caro, menor)', !fila.some((x) => ['caro', 'menor'].includes(x.usuario)));
comprobar('cada burbuja trae foto, nombre y marco', fila.every((x) => 'foto_url' in x && 'nombre' in x && x.marco === 'ninguno'));

// reacciones
console.log('Reacciones');
const idAna = (await uno(`select nota_de('ana')`)).id;
let r = await uno(`select reaccionar_nota($1, '🔥')`, [idAna]);
comprobar('un amigo reacciona', r.mi_reaccion === '🔥' && r.total_reacciones === 1, JSON.stringify(r));
r = await uno(`select reaccionar_nota($1, '🎶')`, [idAna]);
comprobar('cambiar el emoji no suma otra reacción', r.mi_reaccion === '🎶' && r.total_reacciones === 1);
await falla('un emoji fuera de la lista no entra', () => q(`select reaccionar_nota($1, '💩')`, [idAna]), /emoji/);
await como('fan');
await falla('un extraño no reacciona (aunque vea la nota)', () => q(`select reaccionar_nota($1, '🔥')`, [idAna]), /Solo los amigos/);
await como('ana');
await falla('nadie reacciona a su propia nota', () => q(`select reaccionar_nota($1, '🔥')`, [idAna]), /propia/);
nota = await uno(`select nota_de('ana')`);
comprobar('la dueña ve quién reaccionó y con qué', nota.reacciones.length === 1 && nota.reacciones[0].usuario === 'beto' && nota.reacciones[0].emoji === '🎶', JSON.stringify(nota.reacciones));
await como('dani');
await q(`select reaccionar_nota($1, '💖')`, [idAna]);
await q(`select reaccionar_nota($1, '')`, [idAna]);
comprobar('un emoji vacío quita la reacción', (await uno(`select nota_de('ana')`)).total_reacciones === 1);
// otra nota: las reacciones se reinician
await como('ana');
await q(`select publicar_nota($1::jsonb, 'nueva')`, [cancion('ggggggggggg')]);
comprobar('una nota nueva empieza sin reacciones', (await uno(`select nota_de('ana')`)).total_reacciones === 0);
await falla('reaccionar a una nota que ya no está', async () => { await como('beto'); await q(`select reaccionar_nota($1, '🔥')`, [idAna]); }, /ya no está/);

// vencida
await admin();
await q(`update notas_perfil set vence = now() - interval '1 minute' where user_id = $1`, [personas.beto]);
await como('ana');
comprobar('una nota vencida ya no se ve', (await uno(`select nota_de('beto')`)) === null);
comprobar('ni sale en la fila', !(await uno(`select notas_amigos()`)).some((x) => x.usuario === 'beto'));
// borrar
await como('menor');
await q(`select borrar_nota()`);
await como('ana');
comprobar('borrar mi nota la quita', (await uno(`select nota_de('menor')`)) === null);
// tope diario
await como('eva');
let tope = null;
for (let i = 0; i < 21; i++) {
  try { await q(`select publicar_nota($1::jsonb, $2)`, [cancion('hhhhhhhhhh' + (i % 10)), 'v' + i]); }
  catch (e) { tope = { i, m: e.message }; await volver(); break; }
}
comprobar('como mucho 20 cambios de nota al día', tope && tope.i === 20 && /muchas veces/.test(tope.m), JSON.stringify(tope));

// ================================================================ 2, 4, 7. presentación, vitrina y ánimo
console.log('Presentación, vitrina y ánimo');
await como('ana');
let s = await uno(`select guardar_perfil_social($1::jsonb)`, [JSON.stringify({
  presentacion: { video_id: 'iiiiiiiiiii', titulo: 'Intro', artista: 'Yo', miniatura: 'm', inicio: 45.7, basura: 1 },
  animo_emoji: '😎', animo_color: '#22d3ee' })]);
comprobar('guardar devuelve el perfil social', s && s.es_mio === true, JSON.stringify(s));
comprobar('la presentación guarda el segundo de inicio', s.presentacion.inicio === 45 && s.presentacion.video_id === 'iiiiiiiiiii' && !('basura' in s.presentacion), JSON.stringify(s.presentacion));
comprobar('el ánimo se guarda con su color en mayúsculas', s.animo.emoji === '😎' && s.animo.color === '#22D3EE', JSON.stringify(s.animo));
s = await uno(`select guardar_perfil_social('{"presentacion":{"video_id":"jjjjjjjjjjj","inicio":99999}}'::jsonb)`);
comprobar('el inicio no pasa de 10 minutos', s.presentacion.inicio === 600);
s = await uno(`select guardar_perfil_social('{"animo_color":"#123456"}'::jsonb)`);
comprobar('un color fuera de la paleta toma el primero', s.animo.color === '#FF5C8A', JSON.stringify(s.animo));
s = await uno(`select guardar_perfil_social('{"animo_emoji":"💩"}'::jsonb)`);
comprobar('un emoji fuera de la lista borra el ánimo', s.animo === null);
s = await uno(`select guardar_perfil_social('{"animo_emoji":"🥳","animo_color":"#A78BFA"}'::jsonb)`);
comprobar('las claves que no llegan no se tocan', s.presentacion?.video_id === 'jjjjjjjjjjj' && s.animo.emoji === '🥳');
await q(`update perfiles set animo_emoji = 'hola', presentacion = '{"x":1}'::jsonb where id = auth.uid()`);
comprobar('escribir a mano tampoco cuela basura', (await uno(`select animo_emoji is null and presentacion is null from perfiles where id = auth.uid()`)) === true);
await q(`select guardar_perfil_social($1::jsonb)`, [JSON.stringify({ presentacion: { video_id: 'kkkkkkkkkkk', titulo: 'Intro' }, animo_emoji: '🥳' })]);

// listas para la vitrina
await admin();
const lPub = await uno(`insert into listas (user_id, nombre, publica, en_perfil) values ($1, 'Pública', true, true) returning id`, [personas.ana]);
const lPriv = await uno(`insert into listas (user_id, nombre) values ($1, 'Privada') returning id`, [personas.ana]);
const lAjena = await uno(`insert into listas (user_id, nombre, publica) values ($1, 'De beto', true) returning id`, [personas.beto]);
await q(`insert into lista_items (lista_id, user_id, clave, datos) values ($1, $2, 'yt:x1', '{"titulo":"x1","miniatura":"https://mini/1"}'::jsonb),
         ($1, $2, 'yt:x2', '{"titulo":"x2"}'::jsonb)`, [lPub, personas.ana]);
await como('ana');
s = await uno(`select guardar_perfil_social($1::jsonb)`, [JSON.stringify({ vitrina: [
  { tipo: 'lista', id: lPub }, { tipo: 'lista', id: lAjena }, { tipo: 'cancion', video_id: 'lllllllllll', titulo: 'Fija' },
  { tipo: 'lista', id: lPub }, { tipo: 'lista', id: lPriv }, { tipo: 'cancion', video_id: 'mmmmmmmmmmm' }] })]);
comprobar('la vitrina admite como mucho 3, sin repetir y sin listas ajenas',
  s.vitrina.length === 3 && s.vitrina[0].id === lPub && s.vitrina[1].video_id === 'lllllllllll' && s.vitrina[2].id === lPriv,
  JSON.stringify(s.vitrina));
comprobar('la lista de la vitrina llega con nombre, total y miniatura', s.vitrina[0].nombre === 'Pública' && s.vitrina[0].total === 2 && s.vitrina[0].miniatura === 'https://mini/1', JSON.stringify(s.vitrina[0]));
await como('beto');
let sb = await uno(`select perfil_social('ana')`);
comprobar('a otra persona no se le enseña la lista privada de la vitrina', sb.vitrina.length === 2 && !sb.vitrina.some((x) => x.id === lPriv), JSON.stringify(sb.vitrina));
comprobar('el amigo ve presentación y ánimo', sb.presentacion?.video_id === 'kkkkkkkkkkk' && sb.animo?.emoji === '🥳');
comprobar('al amigo no le llegan los pasos ni los ajustes', !('pasos' in sb) && !('ocultar_visitas' in sb));
comprobar('el amigo puede escribir en el mural', sb.puedo_escribir_mural === true);
await admin();
await q(`delete from listas where id = $1`, [lPub]);
await como('ana');
comprobar('una lista borrada desaparece sola de la vitrina', (await social('ana')).vitrina.length === 2);

// quién ve qué
await como('fan');
const sf = await social('ana');
comprobar('un extraño ve lo social de un perfil público', sf && sf.animo?.emoji === '🥳');
comprobar('pero no puede escribir en su mural', sf.puedo_escribir_mural === false);
comprobar('ni sabe si cumple años', sf.cumple_hoy === false);
comprobar('un perfil privado no enseña nada a un extraño', (await social('caro')) === null);
comprobar('un usuario que no existe da null', (await social('nadie')) === null);
await anonimo();
await falla('sin sesión no se pregunta', () => q(`select perfil_social('ana')`), /permission denied/i);

// la portada de donador como presentación (solo para quien la puede ver)
await admin();
await q(`insert into titulos_especiales (user_id, titulo, nombre) values ($1, 'donador_caudal', 'Donador de Caudal')`, [personas.dani]);
await como('dani');
await q(`update perfiles set portada_cancion = $1::jsonb where id = auth.uid()`, [cancion('nnnnnnnnnnn', 'Portada')]);
await como('ana');
const sd = await social('dani');
comprobar('sin presentación elegida, a una amiga le suena la canción de la portada', sd.presentacion?.video_id === 'nnnnnnnnnnn' && sd.presentacion.de_portada === true, JSON.stringify(sd.presentacion));
await como('fan');
comprobar('a un extraño no (la portada es solo de amigos)', (await social('dani')).presentacion === null);

// ================================================================ 3. racha
console.log('Racha');
const diaLima = async (n) => uno(`select to_char((now() at time zone 'America/Lima')::date - $1::int, 'YYYY-MM-DD')`, [n]);
const dias = [await diaLima(0), await diaLima(1), await diaLima(2), await diaLima(4)];
await como('ana');
await q(`select logros_guardar(p_contadores => '{"racha_max": 9}'::jsonb, p_dias => $1::text[])`, [dias]);
s = await social('ana');
comprobar('la racha cuenta los días seguidos hasta hoy', s.racha?.actual === 3, JSON.stringify(s.racha));
comprobar('y trae el récord', s.racha.record === 9);
await como('beto');
await q(`select logros_guardar(p_dias => $1::text[])`, [[await diaLima(1), await diaLima(2)]]);
comprobar('si ayer escuchó, la racha sigue viva', (await social('beto')).racha.actual === 2);
await como('eva');
await q(`select logros_guardar(p_dias => $1::text[])`, [[await diaLima(2), await diaLima(3)]]);
comprobar('si no escuchó ni hoy ni ayer, la racha es 0', (await social('eva')).racha.actual === 0);
await q(`update perfiles set mostrar_top = false where id = auth.uid()`);
await como('ana');
comprobar('con las estadísticas ocultas, la racha no se enseña', (await social('eva')).racha === null);
await como('eva');
comprobar('pero su dueña sí la ve', (await social('eva')).racha?.actual === 0);

// ================================================================ 6. visitas y escuchas
console.log('Visitas');
await como('ana');
comprobar('visitar mi propio perfil no cuenta', (await uno(`select registrar_visita_perfil('ana')`)) === false);
await como('beto');
comprobar('una visita cuenta', (await uno(`select registrar_visita_perfil('ana')`)) === true);
comprobar('repetida enseguida, no', (await uno(`select registrar_visita_perfil('ana')`)) === false);
comprobar('escuchar la nota cuenta', (await uno(`select registrar_escucha_perfil('ana', 'nota')`)) === true);
comprobar('escuchar la presentación cuenta aparte', (await uno(`select registrar_escucha_perfil('ana', 'presentacion')`)) === true);
comprobar('algo que no es nota ni presentación, no', (await uno(`select registrar_escucha_perfil('ana', 'otra')`)) === false);
await como('fan');
await q(`select registrar_visita_perfil('ana')`);
await como('eva');
await q(`update perfiles set ocultar_visitas = true where id = auth.uid()`);
await q(`select registrar_visita_perfil('ana')`);
await como('dani');
await q(`select registrar_visita_perfil('ana')`);
await q(`select reaccionar_nota((select (nota_de('ana') ->> 'id')::bigint), '😍')`);
await como('fan');
comprobar('un extraño no puede dar play a la nota de un privado', (await uno(`select registrar_escucha_perfil('caro', 'nota')`)) === false);
// beto vuelve pasadas 7 horas
await admin();
await q(`update actividad_perfil set creado = creado - interval '7 hours' where quien = $1 and tipo = 'visita'`, [personas.beto]);
await como('beto');
comprobar('pasadas 6 horas la visita vuelve a contar', (await uno(`select registrar_visita_perfil('ana')`)) === true);
await como('ana');
let act = await uno(`select actividad_mi_perfil(7)`);
comprobar('cuenta personas distintas que visitaron (beto, fan, eva, dani)', act.visitas === 4, JSON.stringify(act));
comprobar('cuenta quién escuchó', act.escuchas === 1);
// beto y dani reaccionaron (dani dos veces, a notas distintas): cuentan personas, no reacciones
comprobar('cuenta a cuántas personas les gustó la nota', act.reacciones === 2, JSON.stringify(act));
const nombres = act.personas.map((x) => x.usuario);
comprobar('los nombres son solo de amigos (fan no sale)', !nombres.includes('fan'), JSON.stringify(nombres));
comprobar('eva escondió sus visitas: no sale', !nombres.includes('eva'));
comprobar('beto sale con lo que hizo', act.personas.find((x) => x.usuario === 'beto')?.tipos?.includes('play_nota'));
comprobar('dani sale (reaccionó y visitó)', nombres.includes('dani'));
await como('beto');
comprobar('nadie lee la actividad de otro perfil: solo la suya', (await uno(`select actividad_mi_perfil(7)`)).visitas === 0);
// cuando eva vuelve a mostrar sus visitas, aparece
await como('eva');
await q(`update perfiles set ocultar_visitas = false where id = auth.uid()`);
await como('ana');
comprobar('al volver a mostrar sus visitas, eva aparece', (await uno(`select actividad_mi_perfil(7)`)).personas.some((x) => x.usuario === 'eva'));
// bloqueo
await como('ana');
await q(`select bloquear($1)`, [personas.dani]);
act = await uno(`select actividad_mi_perfil(7)`);
comprobar('alguien bloqueado no cuenta ni sale', act.visitas === 3 && !act.personas.some((x) => x.usuario === 'dani'), JSON.stringify(act));
await como('dani');
comprobar('ni puede registrar visitas', (await uno(`select registrar_visita_perfil('ana')`)) === false);
comprobar('ni ve lo social de quien lo bloqueó', (await social('ana')) === null);
comprobar('ni sus notas', (await uno(`select nota_de('ana')`)) === null);

// ================================================================ 8. mural
console.log('Mural');
await como('beto');
let m = await uno(`select dejar_en_mural('ana', $1::jsonb, $2)`, [cancion('ooooooooooo', 'Para ti'), ' Esta me\nrecuerda a ti ']);
comprobar('un amigo deja una canción', m && m.id > 0, JSON.stringify(m));
let mural = await uno(`select mural_de('ana')`);
comprobar('el amigo la ve en el mural', mural.entradas.length === 1 && mural.entradas[0].mensaje === 'Esta me recuerda a ti' && mural.entradas[0].es_mia, JSON.stringify(mural));
comprobar('y puede borrar la suya', mural.entradas[0].puedo_borrar === true);
await como('fan');
await falla('un extraño no escribe en el mural', () => q(`select dejar_en_mural('ana', $1::jsonb, 'hola')`, [cancion('ppppppppppp')]), /Solo sus amigos/);
mural = await uno(`select mural_de('ana')`);
comprobar('pero sí lo ve (perfil público), sin poder borrar', mural.entradas.length === 1 && mural.entradas[0].puedo_borrar === false && mural.puedo_escribir === false);
comprobar('el mural de un privado no lo ve un extraño', (await uno(`select mural_de('caro')`)) === null);
await como('ana');
await falla('nadie se escribe a sí mismo', () => q(`select dejar_en_mural('ana', $1::jsonb, '')`, [cancion('ppppppppppp')]), /a ti mismo/);
await como('menor');
await q(`select dejar_en_mural('ana', $1::jsonb, 'del menor')`, [cancion('qqqqqqqqqqq')]);
await como('fan');
comprobar('lo que escribe un menor no lo ve un extraño', !(await uno(`select mural_de('ana')`)).entradas.some((x) => x.mensaje === 'del menor'));
await como('ana');
comprobar('la dueña sí lo ve', (await uno(`select mural_de('ana')`)).entradas.some((x) => x.mensaje === 'del menor'));
await como('beto');
await falla('sin canción no se deja nada', () => q(`select dejar_en_mural('ana', '{}'::jsonb, 'hola')`), /Elige una canción/);
let topeMural = null;
for (let i = 0; i < 5; i++) {
  try { await q(`select dejar_en_mural('ana', $1::jsonb, $2)`, [cancion('rrrrrrrrrr' + i), 'm' + i]); }
  catch (e) { topeMural = { i, m: e.message }; await volver(); break; }
}
comprobar('como mucho 5 canciones al día en el mismo mural', topeMural && topeMural.i === 4 && /varias/.test(topeMural.m), JSON.stringify(topeMural));
// borrar: la dueña cualquiera, otro no
await como('ana');
mural = await uno(`select mural_de('ana')`);
const deMenor = mural.entradas.find((x) => x.mensaje === 'del menor').id;
const deBeto = mural.entradas.find((x) => x.mensaje === 'm0').id;
comprobar('la dueña puede borrar cualquiera', mural.entradas.every((x) => x.puedo_borrar));
await como('eva');
comprobar('otra persona no borra lo ajeno', (await uno(`select borrar_de_mural($1)`, [deBeto])) === false);
await como('ana');
comprobar('la dueña borra una ajena', (await uno(`select borrar_de_mural($1)`, [deMenor])) === true);
// reportes
for (const u of ['eva', 'fan', 'menor']) {
  await como(u);
  await q(`select reportar_mural($1, 'feo')`, [deBeto]);
}
await como('ana');
comprobar('con 3 reportes la canción se oculta', !(await uno(`select mural_de('ana')`)).entradas.some((x) => x.id === deBeto));
await como('beto');
await falla('nadie reporta lo suyo', () => q(`select reportar_mural((select ((mural_de('ana') -> 'entradas' -> 0 ->> 'id'))::bigint), '')`), /escribiste tú/);
// cerrar el mural
await como('ana');
await q(`select guardar_perfil_social('{"mural_abierto": false}'::jsonb)`);
await como('beto');
await falla('con el mural cerrado nadie escribe', () => q(`select dejar_en_mural('ana', $1::jsonb, 'x')`, [cancion('sssssssssss')]), /cerrado/);
mural = await uno(`select mural_de('ana')`);
comprobar('y los demás no ven nada', mural.abierto === false && mural.entradas.length === 0);
await como('ana');
comprobar('la dueña sigue viendo lo suyo', (await uno(`select mural_de('ana')`)).entradas.length > 0);
await q(`select guardar_perfil_social('{"mural_abierto": true}'::jsonb)`);
// bloqueos en el mural
await como('eva');
await q(`select dejar_en_mural('ana', $1::jsonb, 'de eva')`, [cancion('ttttttttttt')]);
await como('ana');
await q(`select bloquear($1)`, [personas.eva]);
comprobar('lo de alguien bloqueado desaparece del mural', !(await uno(`select mural_de('ana')`)).entradas.some((x) => x.mensaje === 'de eva'));
await como('beto');
comprobar('también para los demás', !(await uno(`select mural_de('ana')`)).entradas.some((x) => x.mensaje === 'de eva'));
await como('ana');
await q(`select desbloquear($1)`, [personas.eva]);
await como('beto');
await q(`select bloquear($1)`, [personas.menor]);
await como('ana');
await q(`select dejar_en_mural('beto', $1::jsonb, 'de ana')`, [cancion('uuuuuuuuuuu')]);
await como('menor');
comprobar('un perfil con quien hay bloqueo no se ve', (await uno(`select mural_de('beto')`)) === null);

// ================================================================ 11. cumpleaños
console.log('Cumpleaños');
await como('beto');
let sc = await social('cumple');
comprobar('un amigo sabe que hoy cumple', sc.cumple_hoy === true, JSON.stringify(sc));
comprobar('nunca llega la fecha', !JSON.stringify(sc).includes('fecha') && !JSON.stringify(sc).includes(String(new Date().getFullYear() - 30)));
m = await uno(`select dejar_en_mural('cumple', $1::jsonb, '¡Feliz cumple!')`, [cancion('vvvvvvvvvvv')]);
comprobar('lo que se deja hoy queda como saludo de cumpleaños', m.de_cumple === true);
comprobar('y así sale en el mural', (await uno(`select mural_de('cumple')`)).entradas[0].de_cumple === true);
await como('fan');
const scf = await social('cumple');
comprobar('un extraño no sabe que cumple', scf === null || scf.cumple_hoy === false);
await como('cumple');
comprobar('la persona sabe que cumple', (await social('cumple')).cumple_hoy === true);
await como('beto');
comprobar('quien no cumple hoy no sale de cumpleaños', (await social('beto')).cumple_hoy === false);

// ================================================================ 10. perfil completo
console.log('Perfil completo');
await como('fan');
let rc = await uno(`select revisar_perfil_completo()`);
comprobar('un perfil nuevo no está completo', rc.completo === false && Object.values(rc.pasos).every((v) => v === false), JSON.stringify(rc));
await q(`update perfiles set perfil_completo = now(), nota_alguna_vez = true where id = auth.uid()`);
comprobar('las marcas no se pueden escribir a mano', (await uno(`select perfil_completo is null and not nota_alguna_vez from perfiles where id = auth.uid()`)) === true);
await q(`update perfiles set foto_url = auth.uid()::text || '/avatar.jpg', bio = 'Hola' where id = auth.uid()`);
await q(`select publicar_nota($1::jsonb, '')`, [cancion('wwwwwwwwwww')]);
await q(`select guardar_perfil_social($1::jsonb)`, [JSON.stringify({ vitrina: [{ tipo: 'cancion', video_id: 'xxxxxxxxxxx' }], animo_emoji: '🎧' })]);
rc = await uno(`select revisar_perfil_completo()`);
comprobar('a falta de un paso, no se desbloquea', rc.completo === false && rc.pasos.presentacion === false && rc.pasos.foto && rc.pasos.nota && rc.pasos.vitrina && rc.pasos.animo && rc.pasos.descripcion, JSON.stringify(rc));
s = await uno(`select guardar_perfil_social($1::jsonb)`, [JSON.stringify({ presentacion: { video_id: 'yyyyyyyyyyy' } })]);
comprobar('con todos los pasos se desbloquea el aro', s.completo === true && s.aro === true, JSON.stringify(s));
await q(`select borrar_nota()`);
await q(`update perfiles set bio = '' where id = auth.uid()`);
comprobar('una vez desbloqueado, queda para siempre', (await social('fan')).completo === true);
comprobar('la nota cuenta aunque ya haya vencido o se haya borrado', (await uno(`select revisar_perfil_completo()`)).pasos.nota === true);
s = await uno(`select guardar_perfil_social('{"usar_aro_completo": false}'::jsonb)`);
comprobar('se puede dejar de usar el aro', s.completo === true && s.aro === false);
await como('beto');
comprobar('revisar_perfil_completo solo mira el propio', (await uno(`select revisar_perfil_completo()`)).completo === false);
// los marcos de donador siguen igual
await como('fan');
await q(`update perfiles set marco = 'oro' where id = auth.uid()`);
comprobar('sin premium el marco de donador sigue sin guardarse', (await uno(`select marco from perfiles where id = auth.uid()`)) === 'ninguno');

// ================================================================ permisos y compatibilidad
console.log('Permisos');
await admin();
for (const f of ['bloqueo_entre(uuid, uuid)', 'perfil_social_visible(uuid)', 'cumple_es_hoy(uuid)', 'anotar_actividad(uuid, text)',
  'revisar_perfil_completo_de(uuid)', 'racha_en_curso(text[])', 'perfil_cancion_limpia(jsonb)', 'perfil_social_validar()']) {
  comprobar('ayuda interna cerrada: ' + f, (await uno(`select has_function_privilege('authenticated', 'public.${f}', 'execute')`)) === false);
}
for (const f of ['perfil_social(text)', 'notas_amigos()', 'mural_de(text, integer, bigint)', 'publicar_nota(jsonb, text)']) {
  comprobar('anon no llama ' + f, (await uno(`select has_function_privilege('anon', 'public.${f}', 'execute')`)) === false);
}
comprobar('ver_perfil sigue igual (no se tocó)', (await uno(`select count(*)::int from pg_proc where proname = 'ver_perfil'`)) === 1);
await como('beto');
const vp = await uno(`select ver_perfil('ana')`);
comprobar('ver_perfil sigue respondiendo como siempre', vp && vp.usuario === 'ana' && vp.publico === true);
const portada = await q(`update perfiles set bio = 'cambio desde la app vieja' where id = auth.uid() returning bio`);
comprobar('una app vieja sigue guardando su perfil', portada[0]?.bio === 'cambio desde la app vieja');
await admin();
await q(`delete from auth.users where id = $1`, [personas.beto]);
comprobar('al borrar una cuenta se va su actividad, su mural y sus notas',
  (await uno(`select (select count(*) from actividad_perfil where quien = $1 or perfil = $1)
                   + (select count(*) from mural_perfil where autor = $1 or perfil = $1)
                   + (select count(*) from notas_perfil where user_id = $1)`, [personas.beto])) == 0);

console.log(`\n${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
