// Pruebas de supabase/etiquetas_y_respuestas.sql y supabase/moderadores_modulos.sql sobre PGlite.
//
//   node supabase/pruebas/etiquetas_y_respuestas.prueba.mjs
//
// Carga todo lo que va antes y ejecuta cada archivo nuevo DOS veces (se puede repetir sin romper).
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
  'mascotas_propias.sql', 'retos_dj.sql',
  'etiquetas_y_respuestas.sql', 'etiquetas_y_respuestas.sql', 'moderadores_modulos.sql', 'moderadores_modulos.sql', 'disenos_historias_notas.sql', 'disenos_historias_notas.sql']) {
  try { await db.exec(sql(f)); } catch (e) { console.log('Al cargar ' + f + ': ' + e.message); process.exit(2); }
}

let ok = 0, mal = 0;
function comprobar(nombre, cond, detalle = '') {
  if (cond) ok++; else { mal++; console.log('  FALLA: ' + nombre + (detalle ? '  -> ' + detalle : '')); }
}
const personas = {};
async function nuevaPersona(usuario, nacimiento = `'1990-05-05'::date`) {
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
const temaDe = (token) => 'av-' + createHash('sha256').update('caudal-aviso:' + token.toLowerCase()).digest('hex');
async function pings(token) {
  const yo = quienSoy;
  await admin();
  const n = Number(await uno(`select count(*) from realtime.enviados where tema = $1`, [temaDe(token)]));
  quienSoy = yo; await volver();
  return n;
}
const cancion = (id) => JSON.stringify({ video_id: id, titulo: 'Canción ' + id, artista: 'Artista', miniatura: 'https://i.ytimg.com/vi/' + id + '/hq.jpg' });
const amistad = (a, b) => q(`insert into amistades (de, para, estado, respondido) values ($1, $2, 'aceptada', now())`,
  [personas[a], personas[b]]);

// ana: autora · beto, caro: amigos de ana · fan: extraño · nene: menor amigo de ana · malo: amigo que bloquea
for (const u of ['ana', 'beto', 'caro', 'fan', 'malo']) await nuevaPersona(u);
await nuevaPersona('nene', `(current_date - interval '14 years')::date`);
await admin();
for (const u of ['beto', 'caro', 'nene', 'malo']) await amistad('ana', u);
const tokenBeto = randomUUID();
const tokenAna = randomUUID();
await como('beto');
await q(`select registrar_dispositivo_aviso($1::uuid)`, [tokenBeto]);
await como('ana');
await q(`select registrar_dispositivo_aviso($1::uuid)`, [tokenAna]);
// cursores de partida (la primera vez no llega nada viejo)
await anonimo();
let curBeto = (await uno(`select novedades_dispositivo_v4($1::uuid, '{}'::jsonb)`, [tokenBeto])).cursores;
comprobar('la v4 arranca el cursor de etiquetas', curBeto && curBeto.etiquetas !== undefined, JSON.stringify(curBeto));

// ================================================================ etiquetas en historias
console.log('Etiquetas en historias');
await admin();
await q(`insert into bloqueos (quien, a) values ($1, $2)`, [personas.malo, personas.ana]);
await como('ana');
const antes = await pings(tokenBeto);
const h = await uno(`select publicar_historia($1::jsonb, 10, 'Con mi gente', null, 'aurora', '[]'::jsonb,
                     array['@beto', 'caro', 'fan', 'malo', 'nene', 'ana', 'noexiste', 'BETO'])`, [cancion('hhhhhhhhhhh')]);
const etq = (h.etiquetas || []).map((e) => e.usuario).sort();
comprobar('solo se etiqueta a amigos sin bloqueo, sin repetir y nunca a una misma',
  JSON.stringify(etq) === JSON.stringify(['beto', 'caro', 'nene']), JSON.stringify(etq));
comprobar('el etiquetado recibe el aviso al instante', (await pings(tokenBeto)) === antes + 1);
const h2 = await uno(`select publicar_historia($1::jsonb, 0, 'Como antes')`, [cancion('ggggggggggg')]);
comprobar('las apps viejas publican igual (sin etiquetas)', h2 && h2.etiquetas && h2.etiquetas.length === 0, JSON.stringify(h2));
await como('fan');
const deAna = await uno(`select historias_de('ana')`);
const vistaFan = (Array.isArray(deAna) ? deAna : deAna.historias || []).find((x) => x.id === h.id);
const etqFan = vistaFan ? vistaFan.etiquetas.map((e) => e.usuario).sort() : null;
comprobar('un extraño no ve al menor etiquetado', etqFan && !etqFan.includes('nene') && etqFan.includes('beto'),
  JSON.stringify(etqFan) + ' ' + JSON.stringify(deAna).slice(0, 200));
await como('nene');
const deAnaNene = await uno(`select historias_de('ana')`);
const vistaNene = (Array.isArray(deAnaNene) ? deAnaNene : deAnaNene.historias || []).find((x) => x.id === h.id);
comprobar('el menor se ve a sí mismo etiquetado', vistaNene && vistaNene.etiquetas.some((e) => e.usuario === 'nene'));
await como('beto');
await falla('la tabla de etiquetas no se lee directamente', () => q(`select * from etiquetas`), /permission denied/i);

// ================================================================ etiquetas en notas
console.log('Etiquetas en notas');
await como('ana');
const n1 = await uno(`select publicar_nota($1::jsonb, 'Para ustedes', array['beto','caro','nene','malo','fan','x1','x2'])`,
  [cancion('nnnnnnnnnnn')]);
comprobar('la nota guarda sus etiquetas', n1.etiquetas.length === 3, JSON.stringify(n1.etiquetas));
const n2 = await uno(`select publicar_nota($1::jsonb, 'Otra')`, [cancion('mmmmmmmmmmm')]);
comprobar('al cambiar la nota, sus etiquetas se van con la vieja', n2.etiquetas.length === 0);
await uno(`select publicar_nota($1::jsonb, 'Para Beto', array['beto'])`, [cancion('ooooooooooo')]);

// ---------------------------------------------------------------- avisos de etiquetas en la v4
await anonimo();
let r = await uno(`select novedades_dispositivo_v4($1::uuid, $2::jsonb)`, [tokenBeto, JSON.stringify(curBeto)]);
const tipos = (r.etiquetas || []).map((e) => e.tipo);
comprobar('a Beto le llegan sus etiquetas (historia y notas)', tipos.filter((t) => t === 'historia').length === 1
  && tipos.filter((t) => t === 'nota').length >= 1 && r.etiquetas.every((e) => e.usuario === 'ana'), JSON.stringify(r.etiquetas));
curBeto = r.cursores;
r = await uno(`select novedades_dispositivo_v4($1::uuid, $2::jsonb)`, [tokenBeto, JSON.stringify(curBeto)]);
comprobar('una etiqueta se avisa una sola vez', r.etiquetas.length === 0);
comprobar('la v4 conserva lo de la v3', 'likes_historias' in r && 'cursores' in r && 'likes_historias' in r.cursores);

// ================================================================ mensajes: recientes y responder
console.log('Mensajes desde el aviso');
await como('ana');
const chat = await uno(`select abrir_chat($1::uuid)`, [personas.beto]);
for (const t of ['hola', '¿cómo estás?', 'mira esto']) {
  await q(`insert into mensajes (chat, autor, texto) values ($1, auth.uid(), $2)`, [chat, t]);
}
await anonimo();
r = await uno(`select novedades_dispositivo_v4($1::uuid, $2::jsonb)`, [tokenBeto, JSON.stringify(curBeto)]);
const m = (r.mensajes || []).find((x) => x.chat === chat);
comprobar('el chat trae los últimos mensajes en orden y la foto', m && m.recientes.map((x) => x.texto).join('|') === 'hola|¿cómo estás?|mira esto'
  && 'foto_url' in m && typeof m.recientes[0].ms !== 'undefined', JSON.stringify(m));
const antesAna = await pings(tokenAna);
const resp = await uno(`select responder_desde_aviso($1::uuid, 'chat', $2, '  ¡Bien! ¿y tú?  ')`, [tokenBeto, chat]);
comprobar('responder desde el aviso manda el mensaje', resp && resp.ok === true && resp.id);
await admin();
const ultimo = await q(`select autor, texto from mensajes where chat = $1 order by id desc limit 1`, [chat]);
comprobar('el mensaje sale a nombre del dueño del token', ultimo[0].autor === personas.beto && ultimo[0].texto === '¡Bien! ¿y tú?');
comprobar('y avisa al otro', (await pings(tokenAna)) === antesAna + 1);
await anonimo();
r = await uno(`select novedades_dispositivo_v4($1::uuid, $2::jsonb)`, [tokenBeto, JSON.stringify(curBeto)]);
comprobar('al responder, el chat queda leído', !(r.mensajes || []).some((x) => x.chat === chat), JSON.stringify(r.mensajes));
await falla('un token inventado no responde', () => q(`select responder_desde_aviso($1::uuid, 'chat', $2, 'hola')`, [randomUUID(), chat]), /sesión/);
await falla('a un chat ajeno no', async () => {
  await como('caro'); const otro = await uno(`select abrir_chat($1::uuid)`, [personas.ana]); await anonimo();
  await q(`select responder_desde_aviso($1::uuid, 'chat', $2, 'hola')`, [tokenBeto, otro]);
}, /ya no está/);
await falla('vacío no', () => q(`select responder_desde_aviso($1::uuid, 'chat', $2, '   ')`, [tokenBeto, chat]), /Escribe algo/);
// marcar como leído
await como('ana');
await q(`insert into mensajes (chat, autor, texto) values ($1, auth.uid(), 'otro más')`, [chat]);
await anonimo();
r = await uno(`select novedades_dispositivo_v4($1::uuid, $2::jsonb)`, [tokenBeto, JSON.stringify(curBeto)]);
comprobar('hay uno nuevo sin leer', (r.mensajes || []).some((x) => x.chat === chat));
await uno(`select leer_desde_aviso($1::uuid, 'chat', $2)`, [tokenBeto, chat]);
r = await uno(`select novedades_dispositivo_v4($1::uuid, $2::jsonb)`, [tokenBeto, JSON.stringify(curBeto)]);
comprobar('«marcar como leído» lo quita', !(r.mensajes || []).some((x) => x.chat === chat));

// grupos
await como('ana');
const g = await uno(`select grupo_crear('Los panas', 'nada', 'abierto')`);
await como('beto');
await q(`select grupo_unirse($1::uuid)`, [g.id]);
await como('ana');
await q(`select grupo_enviar($1::uuid, 'buenas grupo')`, [g.id]);
await anonimo();
r = await uno(`select novedades_dispositivo_v4($1::uuid, $2::jsonb)`, [tokenBeto, JSON.stringify(curBeto)]);
const gg = (r.grupos || []).find((x) => x.grupo === g.id);
comprobar('el grupo trae sus recientes con autor', gg && gg.recientes.length === 1 && gg.recientes[0].autor === 'Ana'
  && gg.recientes[0].texto === 'buenas grupo', JSON.stringify(gg));
const rg = await uno(`select responder_desde_aviso($1::uuid, 'grupo', $2, 'qué tal')`, [tokenBeto, g.id]);
comprobar('responder a un grupo desde el aviso', rg && rg.ok === true, JSON.stringify(rg));
r = await uno(`select novedades_dispositivo_v4($1::uuid, $2::jsonb)`, [tokenBeto, JSON.stringify(curBeto)]);
comprobar('y el grupo queda leído', !(r.grupos || []).some((x) => x.grupo === g.id));
await falla('a un grupo donde no estoy, no', async () => {
  await como('caro'); const g2 = await uno(`select grupo_crear('Solo Caro', '', 'privado')`); await anonimo();
  await q(`select responder_desde_aviso($1::uuid, 'grupo', $2, 'hola')`, [tokenBeto, g2.id]);
});

// ================================================================ moderadores por módulos
console.log('Moderadores por módulos');
await admin();
for (const u of ['aliceo', 'aliceoapp', 'mod1']) await nuevaPersona(u);
await admin();
await q(`insert into titulos_especiales (user_id, titulo, nombre) select id, 'fundador_caudal', 'Fundador de Caudal'
         from perfiles where usuario in ('aliceo', 'aliceoapp') on conflict do nothing`);
await como('aliceo');
let mi = await uno(`select mi_moderacion()`);
comprobar('un dueño tiene todos los módulos', mi.dueno === true && mi.modulos.length === 4, JSON.stringify(mi));
comprobar('y cuenta como moderador', (await uno(`select soy_moderador()`)) === true);
let lista = await uno(`select moderador_poner('@mod1', array['revision', 'grupos', 'inventado'])`);
const mod1 = lista.find((x) => x.usuario === 'mod1');
comprobar('nombrar moderador con módulos (lo inventado se ignora)', mod1 && JSON.stringify(mod1.modulos) === '["grupos","revision"]', JSON.stringify(lista));
await como('aliceoapp');
lista = await uno(`select moderadores_lista()`);
comprobar('el otro dueño también ve la lista', lista.some((x) => x.usuario === 'mod1'));
await como('mod1');
mi = await uno(`select mi_moderacion()`);
comprobar('el moderador ve solo sus módulos', mi.dueno === false && JSON.stringify(mi.modulos) === '["grupos","revision"]', JSON.stringify(mi));
comprobar('tiene grupos', (await uno(`select grupo_moderador_caudal()`)) === true);
comprobar('no tiene retos', (await uno(`select moderador_tiene('retos')`)) === false);
comprobar('revisión: cuenta pendientes', typeof (await uno(`select revision_contar()`)) === 'number');
await falla('un moderador no nombra moderadores', () => q(`select moderador_poner('beto', array['grupos'])`), /dueños/);
await falla('ni ve la lista', () => q(`select moderadores_lista()`), /dueños/);
await como('aliceo');
await uno(`select moderador_poner('mod1', array['retos'])`);
await como('mod1');
comprobar('al cambiarle los módulos pierde lo de antes', (await uno(`select grupo_moderador_caudal()`)) === false
  && (await uno(`select moderador_tiene('retos')`)) === true);
await falla('sin revisión ya no revisa', () => q(`select revision_resolver(gen_random_uuid(), true, '')`), /permiso/);
await como('aliceo');
lista = await uno(`select moderador_quitar('mod1')`);
comprobar('quitar moderador', !lista.some((x) => x.usuario === 'mod1'));
await como('mod1');
comprobar('ya no es moderador', (await uno(`select soy_moderador()`)) === false);
await falla('no existe la cuenta', async () => { await como('aliceo'); await q(`select moderador_poner('nadie', array['grupos'])`); }, /No existe/);
await como('beto');
comprobar('alguien normal no es moderador', (await uno(`select soy_moderador()`)) === false);
await anonimo();
await falla('sin sesión no se toca nada', () => q(`select moderador_poner('beto', array['grupos'])`), /permission denied/i);

// ================================================================ diseños
console.log('Diseños');
await como('ana');
let hd = await uno(`select publicar_historia($1::jsonb, 0, 'Vinilo', null, 'vinilo')`, [cancion('vvvvvvvvvvv')]);
comprobar('una historia con un diseño nuevo', hd.estilo === 'vinilo', JSON.stringify(hd.estilo));
hd = await uno(`select publicar_historia($1::jsonb, 0, 'x', null, 'inventado')`, [cancion('wwwwwwwwwww')]);
comprobar('un diseño desconocido cae a la carátula', hd.estilo === 'portada');
let nd = await uno(`select publicar_nota($1::jsonb, 'Neón', null, 'neon')`, [cancion('nnnnnnnnnnn')]);
comprobar('una nota con diseño', nd.estilo === 'neon', JSON.stringify(nd));
nd = await uno(`select publicar_nota($1::jsonb, 'Como antes')`, [cancion('nnnnnnnnnnn')]);
comprobar('la app vieja publica la nota clásica', nd.estilo === 'clasica');
nd = await uno(`select publicar_nota(p_cancion => $1::jsonb, p_texto => 'Con todo', p_etiquetas => array['beto'], p_estilo => 'fuego')`, [cancion('nnnnnnnnnnn')]);
comprobar('diseño y etiquetas juntos', nd.estilo === 'fuego' && nd.etiquetas.length === 1);
nd = await uno(`select publicar_nota($1::jsonb, 'Raro', null, 'patata')`, [cancion('nnnnnnnnnnn')]);
comprobar('un diseño de nota desconocido cae a la clásica', nd.estilo === 'clasica');

console.log(`\n${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
