// Pruebas de supabase/logros_sociales.sql (logros que salen del servidor: amigos, historias vistas,
// días seguidos compartiendo, reacciones a la nota, encuestas, mural) sobre PGlite.
//
//   node supabase/pruebas/logros_sociales.prueba.mjs
//
// Carga todo lo que va antes y ejecuta logros_sociales.sql DOS veces (se puede repetir sin romper).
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
  'logros.sql', 'cumpleanos.sql', 'perfil_publico_defecto.sql', 'perfil_social.sql', 'historias.sql',
  'grupos.sql', 'grupos_encuestas.sql', 'chat_musical.sql', 'logros_sociales.sql', 'logros_sociales.sql']) {
  await db.exec(sql(f));
}

let ok = 0, mal = 0;
function comprobar(nombre, cond, detalle = '') {
  if (cond) ok++; else { mal++; console.log('  FALLA: ' + nombre + (detalle ? '  -> ' + detalle : '')); }
}
const personas = {};
async function nuevaPersona(usuario, nacimiento = '1992-04-04') {
  const r = await db.query(
    `insert into auth.users (id, email, raw_user_meta_data)
     values (gen_random_uuid(), $1, jsonb_build_object('usuario', $2::text, 'nombre', $2::text)) returning id`,
    [usuario + '@prueba.test', usuario]);
  personas[usuario] = r.rows[0].id;
  if (nacimiento) await db.query(`update perfiles set fecha_nacimiento = $2::date where id = $1`, [personas[usuario], nacimiento]);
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
async function uno(t, p = []) { const r = await q(t, p); return r.length ? Object.values(r[0])[0] : undefined; }
async function falla(nombre, fn, patron) {
  try { await fn(); comprobar(nombre, false, 'no falló'); }
  catch (e) { comprobar(nombre, patron ? patron.test(String(e.message)) : true, String(e.message)); }
  await volver();
}
const amistad = (a, b) => q(`insert into amistades (de, para, estado, respondido) values ($1, $2, 'aceptada', now())`,
  [personas[a], personas[b]]);
async function socialesDe(u) {
  await admin();
  return (await q(`select * from logros_sociales where user_id = $1`, [personas[u]]))[0] || null;
}
async function desbloqueadosNube(u) {
  await admin();
  return (await uno(`select desbloqueados from logros where user_id = $1`, [personas[u]])) || {};
}
const cancion = (id, titulo = 'Tema ' + id) => JSON.stringify({ video_id: id, titulo, artista: 'Grupo', miniatura: 'https://i.ytimg.com/vi/' + id + '/hq.jpg' });

// ana: la protagonista · beto..: amigos · fan01..fan55: público para las historias (amigos de ana)
await nuevaPersona('ana');
for (const u of ['beto', 'caro', 'dani', 'eva', 'mala']) await nuevaPersona(u);
await nuevaPersona('menor', '2013-02-02');
await admin();
await q(`update perfiles set perfil_publico = true where usuario = 'ana'`);

// ================================================================ 0. lo básico
console.log('Tabla y permisos');
comprobar('la tabla tiene seguridad por filas', (await uno(`select relrowsecurity from pg_class where relname = 'logros_sociales'`)) === true);
await como('ana');
await falla('nadie lee la tabla directo', () => q(`select * from logros_sociales`), /permission|permiso/i);
await falla('nadie escribe la tabla directo', () => q(`insert into logros_sociales (user_id, desbloqueados) values (auth.uid(), '{"soc_amigo_1": 1}')`), /permission|permiso/i);
await falla('lo interno no se llama desde la app (subir)', () => q(`select logros_sociales_subir(auth.uid(), 'amigos', 999)`), /permission|permiso/i);
await falla('lo interno no se llama desde la app (otorgar)', () => q(`select logros_sociales_otorgar(auth.uid())`), /permission|permiso/i);
await falla('lo interno no se llama desde la app (compartió)', () => q(`select logros_sociales_compartio(auth.uid(), now())`), /permission|permiso/i);
await anonimo();
await falla('sin sesión no se revisa', () => q(`select logros_sociales_revisar()`), /permission|permiso|inicia/i);

// ================================================================ 1. nadie se los inventa
console.log('Inventar logros');
await como('ana');
let r = await uno(`select logros_guardar(p_contadores => '{"segundos": 10}'::jsonb, p_desbloqueados => '{"soc_amigos_10": 1700000000, "soc_historia_50": 1, "primera_nota": 1700000000}'::jsonb, p_vitrina => array['soc_amigos_10', 'primera_nota'])`);
comprobar('un soc_ mandado por la app no queda', !('soc_amigos_10' in r.desbloqueados) && !('soc_historia_50' in r.desbloqueados), JSON.stringify(r.desbloqueados));
comprobar('lo de siempre sí queda', r.desbloqueados.primera_nota === 1700000000);
comprobar('la vitrina no luce un soc_ inventado', JSON.stringify(r.vitrina) === '["primera_nota"]', JSON.stringify(r.vitrina));
await falla('no se cambia la tabla de logros a mano', () => q(`update logros set desbloqueados = '{"soc_amigo_1": 1}' where user_id = auth.uid()`), /permission|permiso/i);

// ================================================================ 2. amigos
console.log('Amigos');
await admin();
await amistad('ana', 'beto');
let s = await socialesDe('ana');
comprobar('el primer amigo cuenta solo', s && s.contadores.amigos === 1, JSON.stringify(s));
comprobar('«Primer amigo» se consigue', s && 'soc_amigo_1' in s.desbloqueados);
comprobar('también para el otro', 'soc_amigo_1' in (await socialesDe('beto')).desbloqueados);
let d = await desbloqueadosNube('ana');
comprobar('aparece en la tabla de logros (la de las apps)', 'soc_amigo_1' in d && d.primera_nota === 1700000000, JSON.stringify(d));
// la app vuelve a mandar sus logros sin el soc_: el del servidor se queda igual (con su fecha)
await como('ana');
r = await uno(`select logros_guardar(p_desbloqueados => '{"primera_nota": 1700000000}'::jsonb)`);
comprobar('una app vieja no borra el logro social', 'soc_amigo_1' in r.desbloqueados);
const fechaReal = r.desbloqueados.soc_amigo_1;
r = await uno(`select logros_guardar(p_desbloqueados => '{"soc_amigo_1": 1000}'::jsonb, p_vitrina => array['soc_amigo_1'])`);
comprobar('ni cambia su fecha', r.desbloqueados.soc_amigo_1 === fechaReal, `${r.desbloqueados.soc_amigo_1} vs ${fechaReal}`);
comprobar('un logro social conseguido sí se puede lucir', JSON.stringify(r.vitrina) === '["soc_amigo_1"]', JSON.stringify(r.vitrina));
await como('caro');
r = await uno(`select logros_de('ana')`);
comprobar('se ve en el perfil (vitrina pública)', r && JSON.stringify(r.vitrina) === '["soc_amigo_1"]' && r.total >= 2, JSON.stringify(r));

// una solicitud pendiente no cuenta; al aceptarla, sí
await admin();
await q(`insert into amistades (de, para) values ($1, $2)`, [personas.caro, personas.ana]);
comprobar('pendiente no suma', (await socialesDe('ana')).contadores.amigos === 1);
await como('ana');
const sol = await uno(`select id from amistades where de = $1 and para = $2`, [personas.caro, personas.ana]);
await q(`select responder_solicitud($1, true)`, [sol]);
comprobar('aceptada suma', (await socialesDe('ana')).contadores.amigos === 2);

// 10 amigos (con un bloqueo de por medio no cuenta)
await admin();
for (let i = 1; i <= 8; i++) { await nuevaPersona('amigo' + i); await amistad('ana', 'amigo' + i); }
s = await socialesDe('ana');
comprobar('con 10 amigos: «Círculo musical»', s.contadores.amigos === 10 && 'soc_amigos_10' in s.desbloqueados, JSON.stringify(s.contadores));
await admin();
await nuevaPersona('bloq');
await q(`insert into bloqueos (quien, a) values ($1, $2)`, [personas.bloq, personas.dani]);
await q(`insert into amistades (de, para, estado, respondido) values ($1, $2, 'aceptada', now())`, [personas.dani, personas.bloq]);
comprobar('una amistad con bloqueo no cuenta', ((await socialesDe('dani'))?.contadores?.amigos ?? 0) === 0);

// ================================================================ 3. historias
console.log('Historias');
await como('ana');
const h = await uno(`select publicar_historia($1::jsonb)`, [cancion('hhhhhhhhhh1')]);
s = await socialesDe('ana');
comprobar('primera historia: «En el aire»', s.contadores.historias === 1 && 'soc_historia_1' in s.desbloqueados);
comprobar('publicar cuenta como compartir hoy', s.dias_compartir.length === 1);
// 10 amigos la ven (amigo1..8, beto, caro)
for (const u of ['beto', 'caro', 'amigo1', 'amigo2', 'amigo3', 'amigo4', 'amigo5', 'amigo6', 'amigo7', 'amigo8']) {
  await como(u); await q(`select ver_historia($1)`, [h.id]);
}
s = await socialesDe('ana');
comprobar('vista por 10: «Primer público»', s.contadores.historia_vistas === 10 && 'soc_historia_10' in s.desbloqueados, JSON.stringify(s.contadores));
// verla dos veces no suma
await como('beto'); await q(`select ver_historia($1)`, [h.id]);
comprobar('verla dos veces no suma', (await socialesDe('ana')).contadores.historia_vistas === 10);
// quien no la puede ver (privada para extraños no aplica: ana es pública) -> mala la ve y cuenta; luego bloquea
await como('mala'); await q(`select ver_historia($1)`, [h.id]);
comprobar('una persona con sesión que puede verla (perfil público) cuenta', (await socialesDe('ana')).contadores.historia_vistas === 11);
// el dueño mirándose no cuenta
await como('ana'); await q(`select ver_historia($1)`, [h.id]);
comprobar('mirarse a sí mismo no cuenta', (await socialesDe('ana')).contadores.historia_vistas === 11);
// la historia caduca y se borra: lo conseguido se queda
await admin();
await q(`delete from historias where id = $1`, [h.id]);
s = await socialesDe('ana');
comprobar('al caducar la historia el logro se queda', 'soc_historia_10' in s.desbloqueados && s.contadores.historia_vistas === 11);
// 50 vistas
await como('ana');
const h2 = await uno(`select publicar_historia($1::jsonb)`, [cancion('hhhhhhhhhh2')]);
await admin();
const fans = [];
for (let i = 0; i < 49; i++) { const u = 'fan' + String(i).padStart(2, '0'); fans.push(u); await nuevaPersona(u); }
// bloqueo: una fan bloqueada no cuenta
await q(`insert into bloqueos (quien, a) values ($1, $2)`, [personas.ana, personas.fan00]);
for (const u of fans) { await como(u); await q(`select ver_historia($1)`, [h2.id]); }
s = await socialesDe('ana');
comprobar('49 vistas, una con bloqueo: aún no son 50', s.contadores.historia_vistas === 48 && !('soc_historia_50' in s.desbloqueados), JSON.stringify(s.contadores));
await como('beto'); await q(`select ver_historia($1)`, [h2.id]);
await como('caro'); await q(`select ver_historia($1)`, [h2.id]);
s = await socialesDe('ana');
comprobar('50 vistas: «Escenario lleno»', s.contadores.historia_vistas === 50 && 'soc_historia_50' in s.desbloqueados, JSON.stringify(s.contadores));
await admin();
await q(`delete from bloqueos where quien = $1 and a = $2`, [personas.ana, personas.fan00]);

// ================================================================ 4. notas
console.log('Notas');
await como('ana');
const nota = await uno(`select publicar_nota($1::jsonb, 'hola')`, [cancion('nnnnnnnnnn1')]);
const reaccionan = ['beto', 'caro', 'amigo1', 'amigo2', 'amigo3', 'amigo4', 'amigo5', 'amigo6', 'amigo7', 'amigo8'];
await admin();
for (let i = 0; i < 10; i++) { await amistad('ana', fans[i + 1]); reaccionan.push(fans[i + 1]); }
for (const u of reaccionan.slice(0, 19)) { await como(u); await q(`select reaccionar_nota($1, '🔥')`, [nota.id]); }
s = await socialesDe('ana');
comprobar('19 reacciones: aún no', s.contadores.nota_reacciones === 19 && !('soc_nota_20' in s.desbloqueados), JSON.stringify(s.contadores));
// cambiar el emoji no suma
await como('beto'); await q(`select reaccionar_nota($1, '💖')`, [nota.id]);
comprobar('cambiar el emoji no suma', (await socialesDe('ana')).contadores.nota_reacciones === 19);
await como(reaccionan[19]); await q(`select reaccionar_nota($1, '🎶')`, [nota.id]);
s = await socialesDe('ana');
comprobar('20 reacciones: «Nota aplaudida»', s.contadores.nota_reacciones === 20 && 'soc_nota_20' in s.desbloqueados);
await como('mala');
await falla('quien no es amigo no reacciona (y no suma)', () => q(`select reaccionar_nota($1, '🔥')`, [nota.id]), /amigos/);
comprobar('sigue en 20', (await socialesDe('ana')).contadores.nota_reacciones === 20);

// ================================================================ 5. encuestas
console.log('Encuestas');
await como('beto');
const g = await uno(`select grupo_crear(p_nombre => 'Los de siempre', p_tipo => 'abierto')`);
s = await socialesDe('beto');
comprobar('sin encuesta no hay logro', !s || !('soc_encuesta_1' in s.desbloqueados));
await uno(`select grupo_encuesta_crear(p_grupo => $1, p_pregunta => '¿Cuál ponemos?', p_opciones => '[{"texto":"Salsa"},{"texto":"Rock"}]'::jsonb)`, [g.id]);
s = await socialesDe('beto');
comprobar('primera encuesta: «Primera encuesta»', s.contadores.encuestas === 1 && 'soc_encuesta_1' in s.desbloqueados, JSON.stringify(s));
await como('dani');
await falla('quien no está en el grupo no crea encuestas (ni logros)', () => uno(`select grupo_encuesta_crear(p_grupo => $1, p_pregunta => '¿Cuál?', p_opciones => '[{"texto":"a"},{"texto":"b"}]'::jsonb)`, [g.id]), /no estás/);
comprobar('dani sigue sin encuestas', !((await socialesDe('dani'))?.desbloqueados || {}).soc_encuesta_1);

// ================================================================ 6. mural
console.log('Mural');
const dedican = ['beto', 'caro', 'amigo1', 'amigo2'];
for (const u of dedican) { await como(u); await q(`select dejar_en_mural('ana', $1::jsonb, 'para ti')`, [cancion('mmmmmmmmmm1')]); }
await como('beto'); await q(`select dejar_en_mural('ana', $1::jsonb, 'otra')`, [cancion('mmmmmmmmmm2')]);
s = await socialesDe('ana');
comprobar('4 amigos (uno dos veces): aún no', s.contadores.mural === 4 && !('soc_mural_5' in s.desbloqueados), JSON.stringify(s.contadores));
await como('amigo3'); await q(`select dejar_en_mural('ana', $1::jsonb, '')`, [cancion('mmmmmmmmmm3')]);
s = await socialesDe('ana');
comprobar('5 amigos distintos: «Mural con cariño»', s.contadores.mural === 5 && 'soc_mural_5' in s.desbloqueados);

// ================================================================ 7. días seguidos compartiendo
console.log('Racha compartiendo');
await admin();
// eva comparte: hoy una canción por el chat, y se fingen días anteriores con datos reales
await amistad('eva', 'beto');
await como('eva');
const chat = await uno(`select abrir_chat($1)`, [personas.beto]);
await q(`insert into mensajes (chat, texto) values ($1, 'hola')`, [chat]);
comprobar('un mensaje solo de texto no es compartir', ((await socialesDe('eva'))?.dias_compartir || []).length === 0);
await como('eva');
await q(`insert into mensajes (chat, pista) values ($1, $2::jsonb)`, [chat, cancion('cccccccccc1')]);
s = await socialesDe('eva');
comprobar('una canción en el chat es compartir', s.dias_compartir.length === 1);
// días anteriores: mensajes con canción de hace 1..6 días (como si ya existieran antes de estos logros)
await admin();
for (let i = 1; i <= 6; i++) {
  await q(`insert into mensajes (chat, autor, pista, creado) values ($1, $2, $3::jsonb, now() - ($4::int || ' days')::interval)`,
    [chat, personas.eva, cancion('cccccccccc1'), i]);
}
// los disparadores ya anotaron cada día (aunque fuese «hacia atrás»)
s = await socialesDe('eva');
comprobar('7 días seguidos: «Semana compartida»', s.contadores.racha_compartir === 7 && 'soc_comparte_7' in s.desbloqueados && 'soc_comparte_3' in s.desbloqueados,
  JSON.stringify({ c: s.contadores, d: s.dias_compartir }));
await como('eva');
r = await uno(`select logros_sociales_revisar()`);
comprobar('revisar devuelve la racha en curso', r.racha_compartir_actual === 7, JSON.stringify(r));
comprobar('revisar trae todas las métricas', ['amigos', 'historias', 'historia_vistas', 'racha_compartir', 'nota_reacciones', 'encuestas', 'mural']
  .every((k) => typeof r.contadores[k] === 'number'), JSON.stringify(r.contadores));

// ================================================================ 8. lo de antes (revisar)
console.log('Repaso de lo de antes');
await admin();
// caro tenía historias con vistas y compartía antes de existir esto: se borra su fila y se repasa
await q(`delete from logros_sociales where user_id = $1`, [personas.caro]);
await q(`alter table historias disable trigger logros_sociales_historia`);
await q(`alter table historias_vistas disable trigger logros_sociales_vista`);
await q(`alter table grupo_mensajes disable trigger logros_sociales_mensaje`);
const hc = await uno(`insert into historias (user_id, cancion) values ($1, $2::jsonb) returning id`, [personas.caro, cancion('kkkkkkkkkk1')]);
for (const u of reaccionan.filter((x) => x !== 'caro').slice(0, 12)) await q(`insert into historias_vistas (historia, quien) values ($1, $2) on conflict do nothing`, [hc, personas[u]]);
await q(`insert into grupo_miembros (grupo, user_id) values ($1, $2) on conflict do nothing`, [g.id, personas.caro]).catch(() => {});
for (let i = 1; i <= 3; i++) {
  await q(`insert into grupo_mensajes (grupo, autor, pista, creado) values ($1, $2, $3::jsonb, now() - ($4::int || ' days')::interval)`,
    [g.id, personas.caro, cancion('gggggggggg1'), i]);
}
await q(`alter table historias enable trigger logros_sociales_historia`);
await q(`alter table historias_vistas enable trigger logros_sociales_vista`);
await q(`alter table grupo_mensajes enable trigger logros_sociales_mensaje`);
comprobar('sin repasar no tiene nada', (await socialesDe('caro')) === null);
await como('caro');
r = await uno(`select logros_sociales_revisar()`);
comprobar('repaso: amigos de antes', r.contadores.amigos >= 1 && 'soc_amigo_1' in r.desbloqueados, JSON.stringify(r.contadores));
comprobar('repaso: la historia vista por 12', r.contadores.historia_vistas === 12 && 'soc_historia_10' in r.desbloqueados, JSON.stringify(r.contadores));
comprobar('repaso: los días compartidos de antes (racha de 4 con hoy por la historia)', r.contadores.racha_compartir >= 3 && 'soc_comparte_3' in r.desbloqueados,
  JSON.stringify(r.contadores));
d = await desbloqueadosNube('caro');
comprobar('repaso: queda en la tabla de logros', 'soc_historia_10' in d && 'soc_comparte_3' in d, JSON.stringify(d));
await como('caro');
const r2 = await uno(`select logros_sociales_revisar()`);
comprobar('repasar dos veces no cambia las fechas', JSON.stringify(r2.desbloqueados) === JSON.stringify(r.desbloqueados));

// ================================================================ 9. privacidad en el perfil
console.log('Privacidad');
await admin();
await q(`update logros set vitrina = array['soc_amigo_1'] where user_id = $1`, [personas.menor]);
await amistad('menor', 'beto');
await como('menor');
await q(`select logros_sociales_revisar()`);
await q(`select logros_guardar(p_vitrina => array['soc_amigo_1'])`);
await como('mala');
comprobar('un extraño no ve la vitrina de un menor', (await uno(`select logros_de('menor')`)) === null);
await como('beto');
r = await uno(`select logros_de('menor')`);
comprobar('su amigo sí', r && JSON.stringify(r.vitrina) === '["soc_amigo_1"]', JSON.stringify(r));
await admin();
await q(`insert into bloqueos (quien, a) values ($1, $2)`, [personas.menor, personas.beto]);
await como('beto');
comprobar('con un bloqueo, nada', (await uno(`select logros_de('menor')`)) === null);

// ================================================================ 10. un fallo en los logros no rompe nada
console.log('Nunca rompe');
await admin();
await q(`alter table logros_sociales add constraint prueba_rompe check (false) not valid`);
await como('dani');
const hd = await uno(`select publicar_historia($1::jsonb)`, [cancion('dddddddddd1')]).catch((e) => ({ error: e.message }));
comprobar('si los logros fallan, la historia se publica igual', hd && hd.id && !hd.error, JSON.stringify(hd));
await admin();
await q(`alter table logros_sociales drop constraint prueba_rompe`);

console.log(`\n${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
