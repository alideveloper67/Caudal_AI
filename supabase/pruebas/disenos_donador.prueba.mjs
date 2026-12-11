// Pruebas de supabase/disenos_donador.sql y supabase/historias_destacadas.sql sobre PGlite.
//
//   node supabase/pruebas/disenos_donador.prueba.mjs
//
// Carga todo lo que va antes y ejecuta cada archivo nuevo DOS veces (se puede repetir sin romper).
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
  'donadores_extra.sql', 'donadores_beneficios.sql',
  'logros.sql', 'cumpleanos.sql', 'perfil_publico_defecto.sql', 'perfil_social.sql', 'grupos.sql',
  'notificaciones_dispositivo.sql', 'notificaciones_v2.sql', 'historias.sql', 'likes_respuestas.sql',
  'mascotas_propias.sql', 'retos_dj.sql', 'etiquetas_y_respuestas.sql', 'moderadores_modulos.sql',
  'disenos_historias_notas.sql', 'titulo_moderador.sql',
  'disenos_donador.sql', 'disenos_donador.sql', 'historias_destacadas.sql', 'historias_destacadas.sql']) {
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
async function comoAdmin(fn) { const yo = quienSoy; await admin(); try { return await fn(); } finally { quienSoy = yo; await volver(); } }
const cancion = (id) => JSON.stringify({ video_id: id, titulo: 'Canción ' + id, artista: 'Artista', miniatura: 'https://i.ytimg.com/vi/' + id + '/hq.jpg' });
const amistad = (a, b) => q(`insert into amistades (de, para, estado, respondido) values ($1, $2, 'aceptada', now())`,
  [personas[a], personas[b]]);
const titulo = (u, clave, vence = null) => q(
  `insert into titulos_especiales (user_id, titulo, nombre, vence) values ($1, $2, 'Título', $3)
   on conflict (user_id, titulo) do update set vence = excluded.vence`, [personas[u], clave, vence]);
const quitarTitulo = (u, clave) => q(`delete from titulos_especiales where user_id = $1 and titulo = $2`, [personas[u], clave]);
const publico = (u, si) => q(`update perfiles set perfil_publico = $2 where id = $1`, [personas[u], si]);

// dona: donadora · ana: sin beneficios · mod: moderador de Caudal · prue: código de prueba vigente
// vieja: código vencido · beto: amigo de dona · fan: extraño mayor · nene: menor amigo de dona
// chico: menor extraño · malo: bloqueado · nina: donadora menor · r1..r3: quienes reportan · revi: moderador
for (const u of ['dona', 'ana', 'mod', 'prue', 'vieja', 'beto', 'fan', 'malo', 'r1', 'r2', 'r3', 'revi', 'aliceo']) await nuevaPersona(u);
await nuevaPersona('nene', `(current_date - interval '14 years')::date`);
await nuevaPersona('chico', `(current_date - interval '15 years')::date`);
await nuevaPersona('nina', `(current_date - interval '16 years')::date`);
await admin();
await titulo('dona', 'donador_caudal');
await titulo('mod', 'moderador_caudal');
await titulo('prue', 'invitado_caudal', new Date(Date.now() + 86400000).toISOString());
await titulo('vieja', 'invitado_caudal', new Date(Date.now() - 86400000).toISOString());
await titulo('nina', 'donador_caudal');
await titulo('aliceo', 'fundador_caudal');
for (const u of ['beto', 'nene', 'malo']) await amistad('dona', u);
await amistad('nina', 'beto');
await amistad('ana', 'beto');
for (const u of ['dona', 'ana', 'fan', 'beto', 'r1', 'r2', 'r3']) await publico(u, true);
await q(`insert into bloqueos (quien, a) values ($1, $2)`, [personas.malo, personas.dona]);

// ================================================================ listas
console.log('Listas');
await como('ana');
const he = await uno(`select historia_estilos()`);
comprobar('las 17 de siempre, en su orden, y luego las 6 exclusivas', he.length === 23 && he[0] === 'portada' && he[16] === 'ondas'
  && JSON.stringify(he.slice(17)) === JSON.stringify(['aurora_boreal', 'cosmos', 'fuego_liquido', 'disco_oro', 'lluvia_neon', 'prisma']), JSON.stringify(he));
const ne = await uno(`select nota_estilos()`);
comprobar('las 10 notas de siempre y las 4 exclusivas', ne.length === 14 && ne[0] === 'clasica' && ne[9] === 'minimal'
  && JSON.stringify(ne.slice(10)) === JSON.stringify(['aurora_boreal', 'cosmos', 'oro', 'prisma']), JSON.stringify(ne));
await falla('el respaldo es interno', () => q(`select diseno_donador_respaldo('cosmos', false)`), /permission denied/i);

// ================================================================ historias
console.log('Diseños exclusivos: historias');
await como('ana');
let h = await uno(`select publicar_historia($1::jsonb, 0, 'x', null, 'cosmos')`, [cancion('aaaaaaaaaa1')]);
comprobar('sin beneficios, la galaxia cae a medianoche', h.estilo === 'medianoche', h.estilo);
h = await uno(`select publicar_historia($1::jsonb, 0, 'x', null, 'AURORA_BOREAL')`, [cancion('aaaaaaaaaa2')]);
comprobar('sin beneficios, la aurora boreal cae a aurora', h.estilo === 'aurora', h.estilo);
for (const [pide, cae] of [['fuego_liquido', 'atardecer'], ['disco_oro', 'vinilo'], ['lluvia_neon', 'neon'], ['prisma', 'holograma']]) {
  await admin(); await q(`delete from historias where user_id = $1`, [personas.ana]); await q(`delete from historias_dia`); await como('ana');
  h = await uno(`select publicar_historia($1::jsonb, 0, '', null, $2)`, [cancion('aaaaaaaaaa3'), pide]);
  comprobar(`sin beneficios, ${pide} cae a ${cae}`, h.estilo === cae, h.estilo);
}
h = await uno(`select publicar_historia($1::jsonb, 0, '', null, 'vinilo')`, [cancion('aaaaaaaaaa4')]);
comprobar('los diseños de siempre siguen para todos', h.estilo === 'vinilo');
h = await uno(`select publicar_historia($1::jsonb, 0, '', null, 'inventado')`, [cancion('aaaaaaaaaa5')]);
comprobar('uno desconocido sigue cayendo a la carátula', h.estilo === 'portada');
h = await uno(`select publicar_historia($1::jsonb, 5, 'como antes')`, [cancion('aaaaaaaaaa6')]);
comprobar('la firma de siempre (sin diseño ni etiquetas) sigue funcionando', h.estilo === 'portada' && h.inicio === 5);

await como('dona');
const hd = await uno(`select publicar_historia($1::jsonb, 0, 'Mi galaxia', null, 'cosmos', '[[0,"hola"]]'::jsonb, array['beto'])`, [cancion('ddddddddd01')]);
comprobar('una donadora publica con la galaxia (y etiquetas)', hd.estilo === 'cosmos' && hd.etiquetas.length === 1, JSON.stringify(hd));
for (const [u, e] of [['mod', 'prisma'], ['prue', 'disco_oro'], ['aliceo', 'lluvia_neon']]) {
  await como(u);
  const x = await uno(`select publicar_historia(p_cancion => $1::jsonb, p_estilo => $2)`, [cancion('mmmmmmmmm01'), e]);
  comprobar(`${u} (con beneficios) usa ${e}`, x.estilo === e, x.estilo);
}
await como('vieja');
h = await uno(`select publicar_historia($1::jsonb, 0, '', null, 'fuego_liquido')`, [cancion('vvvvvvvvv01')]);
comprobar('con el código de prueba vencido no hay exclusivo', h.estilo === 'atardecer', h.estilo);

// ================================================================ notas
console.log('Diseños exclusivos: notas');
await como('ana');
let n = await uno(`select publicar_nota($1::jsonb, 'hola', null, 'oro')`, [cancion('nnnnnnnnn01')]);
comprobar('sin beneficios, la nota de oro cae a vinilo', n.estilo === 'vinilo', n.estilo);
n = await uno(`select publicar_nota($1::jsonb, 'hola', null, 'prisma')`, [cancion('nnnnnnnnn01')]);
comprobar('sin beneficios, prisma cae a holograma', n.estilo === 'holograma', n.estilo);
n = await uno(`select publicar_nota($1::jsonb, 'como antes')`, [cancion('nnnnnnnnn01')]);
comprobar('la firma de siempre de la nota sigue funcionando', n.estilo === 'clasica');
n = await uno(`select publicar_nota($1::jsonb, 'x', array['beto'])`, [cancion('nnnnnnnnn01')]);
comprobar('la firma con etiquetas sigue funcionando', n.estilo === 'clasica' && n.etiquetas.length === 1, JSON.stringify(n));
n = await uno(`select publicar_nota($1::jsonb, 'x', null, 'neon')`, [cancion('nnnnnnnnn01')]);
comprobar('los diseños de nota de siempre siguen para todos', n.estilo === 'neon');
await como('dona');
n = await uno(`select publicar_nota(p_cancion => $1::jsonb, p_texto => 'Brillo', p_estilo => 'AURORA_BOREAL')`, [cancion('nnnnnnnnn02')]);
comprobar('una donadora publica su nota con aurora boreal', n.estilo === 'aurora_boreal', n.estilo);

// si deja de donar, lo publicado no cambia
await admin();
await quitarTitulo('dona', 'donador_caudal');
await como('beto');
const deDona = await uno(`select historias_de('dona')`);
comprobar('si deja de donar, su historia sigue con su diseño', deDona.historias.some((x) => x.estilo === 'cosmos'), JSON.stringify(deDona).slice(0, 300));
const notaDona = await uno(`select nota_de('dona')`);
comprobar('y su nota también', notaDona && notaDona.estilo === 'aurora_boreal', JSON.stringify(notaDona));
await como('dona');
h = await uno(`select publicar_historia($1::jsonb, 0, '', null, 'cosmos')`, [cancion('ddddddddd02')]);
comprobar('pero ya no puede publicar exclusivos nuevos', h.estilo === 'medianoche', h.estilo);
await admin();
await titulo('dona', 'donador_caudal');

await anonimo();
await falla('sin sesión no se publica', () => q(`select publicar_historia($1::jsonb, 0, '', null, 'cosmos')`, [cancion('xxxxxxxxx01')]), /permission denied/i);
await falla('sin sesión no se publica una nota', () => q(`select publicar_nota($1::jsonb, '', null, 'oro')`, [cancion('xxxxxxxxx01')]), /permission denied/i);

// ================================================================ destacadas
console.log('Historias destacadas');
await admin();
await q(`delete from historias_dia`);
await como('dona');
const h1 = await uno(`select publicar_historia($1::jsonb, 30, 'Primera', '🔥', 'cosmos', '[[0,"la la"]]'::jsonb, array['beto'])`, [cancion('ddddddddd11')]);
const h2 = await uno(`select publicar_historia($1::jsonb, 0, 'Segunda', null, 'vinilo')`, [cancion('ddddddddd12')]);
await como('ana');
const hAna = await uno(`select publicar_historia($1::jsonb, 0, 'De Ana')`, [cancion('aaaaaaaaa11')]);
await falla('sin beneficios no se crea una destacada', () => q(`select destacadas_crear('Viajes', $1)`, [hAna.id]), /donador/);

await como('dona');
await falla('sin nombre no', () => q(`select destacadas_crear('   ', null)`), /nombre/);
await falla('con una historia ajena no', () => q(`select destacadas_crear('Robada', $1)`, [hAna.id]), /no es tuya/);
let mias = await uno(`select destacadas_crear('  Verano   2026 ', $1)`, [h1.id]);
comprobar('crear una destacada con su primera historia', mias.colecciones.length === 1 && mias.colecciones[0].nombre === 'Verano 2026'
  && mias.colecciones[0].total === 1 && mias.creada === mias.colecciones[0].id, JSON.stringify(mias).slice(0, 400));
const col = mias.colecciones[0].id;
const it1 = mias.colecciones[0].historias[0];
comprobar('la historia destacada guarda lo necesario y no caduca', it1.historia === h1.id && it1.estilo === 'cosmos' && it1.inicio === 30
  && it1.texto === 'Primera' && it1.emoji === '🔥' && it1.letra.length === 1 && it1.vence === null && it1.destacada === true, JSON.stringify(it1));
comprobar('no copia las etiquetas', Array.isArray(it1.etiquetas) && it1.etiquetas.length === 0);
mias = await uno(`select destacadas_anadir($1, $2)`, [col, h1.id]);
comprobar('añadir la misma dos veces no la repite', mias.colecciones[0].total === 1);
mias = await uno(`select destacadas_anadir($1, $2)`, [col, h2.id]);
comprobar('añadir otra', mias.colecciones[0].total === 2 && mias.colecciones[0].portada.historia === h1.id);
await falla('añadir una historia ajena no', () => q(`select destacadas_anadir($1, $2)`, [col, hAna.id]), /no es tuya/);
await como('ana');
await falla('nadie toca una colección ajena', () => q(`select destacadas_quitar($1, $2)`, [col, it1.id]), /ya no está/);
await como('dona');
mias = await uno(`select destacadas_renombrar($1, 'Verano')`, [col]);
comprobar('renombrar', mias.colecciones[0].nombre === 'Verano');
const it2 = mias.colecciones[0].historias.find((x) => x.historia === h2.id);
mias = await uno(`select destacadas_portada($1, $2)`, [col, it2.id]);
comprobar('elegir la portada', mias.colecciones[0].portada.id === it2.id);
await falla('una portada de otra colección no', () => q(`select destacadas_portada($1, 999999)`, [col]), /no está/);

// caducidad: la original se borra y la destacada sigue
await admin();
await q(`update historias set vence = now() - interval '3 days', creado = now() - interval '4 days' where id = $1`, [h1.id]);
await como('dona');
await uno(`select publicar_historia($1::jsonb, 0, 'empuja la limpieza')`, [cancion('ddddddddd13')]);
comprobar('la original caducada se borró', (await comoAdmin(() => uno(`select count(*)::int from historias where id = $1`, [h1.id]))) === 0);
await como('beto');
let deB = await uno(`select destacadas_de('dona')`);
comprobar('pero la destacada sigue (no caduca)', deB && deB.colecciones.length === 1 && deB.colecciones[0].historias.some((x) => x.historia === h1.id),
  JSON.stringify(deB).slice(0, 300));
comprobar('un amigo la ve sin datos internos', deB.es_mio === false && deB.activas === true && !('retiradas' in deB.colecciones[0]));
await como('dona');
await uno(`select borrar_historia($1)`, [h2.id]);
await como('beto');
deB = await uno(`select destacadas_de('@dona')`);
comprobar('borrar la historia original no la quita de la destacada', deB.colecciones[0].total === 2);

// quién las ve
console.log('Quién las ve');
await como('fan');
let deF = await uno(`select destacadas_de('dona')`);
comprobar('perfil público de mayor: un extraño las ve', deF && deF.colecciones.length === 1);
await como('chico');
comprobar('un menor extraño también (como sus historias)', (await uno(`select destacadas_de('dona')`))?.colecciones.length === 1);
await como('malo');
comprobar('con bloqueo, nada', (await uno(`select destacadas_de('dona')`)) === null);
await como('nene');
comprobar('un menor amigo las ve', (await uno(`select destacadas_de('dona')`))?.colecciones.length === 1);
await admin(); await publico('dona', false);
await como('fan');
comprobar('perfil privado: un extraño no', (await uno(`select destacadas_de('dona')`)) === null);
await como('beto');
comprobar('perfil privado: un amigo sí', (await uno(`select destacadas_de('dona')`))?.colecciones.length === 1);
await admin(); await publico('dona', true);
// la donadora menor
await como('nina');
const hN = await uno(`select publicar_historia($1::jsonb, 0, 'Nina')`, [cancion('nnnnnnnnn11')]);
await uno(`select destacadas_crear('Lo mío', $1)`, [hN.id]);
await como('fan');
comprobar('lo de una menor no lo ve un extraño', (await uno(`select destacadas_de('nina')`)) === null);
await como('beto');
comprobar('lo de una menor lo ve su amigo', (await uno(`select destacadas_de('nina')`))?.colecciones.length === 1);
await anonimo();
await falla('sin sesión no se leen', () => q(`select destacadas_de('dona')`), /permission denied/i);
await falla('sin sesión no se crean', () => q(`select destacadas_crear('x', null)`), /permission denied/i);
await como('fan');
await falla('las tablas no se leen directamente', () => q(`select * from destacadas_historias`), /permission denied/i);
await falla('ni se escriben', () => q(`insert into destacadas (user_id, nombre) values (auth.uid(), 'x')`), /permission denied/i);
await falla('las ayudas internas no se llaman', () => q(`select destacadas_grupo($1)`, [personas.dona]), /permission denied/i);
comprobar('una cuenta sin destacadas: lista vacía', (await uno(`select destacadas_de('ana')`))?.colecciones.length === 0);
comprobar('una cuenta que no existe: nada', (await uno(`select destacadas_de('nadie')`)) === null);

// si deja de donar
console.log('Si deja de donar');
await admin(); await quitarTitulo('dona', 'donador_caudal');
await como('beto');
deB = await uno(`select destacadas_de('dona')`);
comprobar('sin beneficios, los demás no ven sus destacadas', deB.activas === false && deB.colecciones.length === 0, JSON.stringify(deB));
await como('dona');
mias = await uno(`select destacadas_de('dona')`);
comprobar('ella sí (ocultas, no borradas)', mias.activas === false && mias.colecciones.length === 1 && mias.colecciones[0].total === 2);
await falla('sin beneficios no añade', () => q(`select destacadas_anadir($1, $2)`, [col, h1.id]), /donador/);
await falla('ni renombra', () => q(`select destacadas_renombrar($1, 'Otra')`, [col]), /donador/);
await admin(); await titulo('dona', 'donador_caudal');
await como('beto');
comprobar('si vuelve a donar, vuelven solas', (await uno(`select destacadas_de('dona')`)).colecciones.length === 1);
await admin(); await quitarTitulo('dona', 'donador_caudal'); await titulo('dona', 'moderador_caudal');
await como('beto');
comprobar('el título de moderador también cuenta', (await uno(`select destacadas_de('dona')`)).colecciones.length === 1);
await admin(); await quitarTitulo('dona', 'moderador_caudal'); await titulo('dona', 'donador_caudal');

// moderación
console.log('Moderación');
await como('dona');
mias = await uno(`select destacadas_de('dona')`);
const itR = mias.colecciones[0].historias.find((x) => x.historia === h1.id);
await falla('no se reporta lo propio', () => q(`select destacadas_reportar($1, 'x')`, [itR.id]), /propia/);
for (const u of ['r1', 'r2']) { await como(u); await uno(`select destacadas_reportar($1, 'feo')`, [itR.id]); }
await como('r2');
await uno(`select destacadas_reportar($1, 'otra vez')`, [itR.id]);
await como('beto');
comprobar('con 2 reportes (uno repetido) sigue visible', (await uno(`select destacadas_de('dona')`)).colecciones[0].total === 2);
await como('r3');
await uno(`select destacadas_reportar($1, '')`, [itR.id]);
await como('beto');
deB = await uno(`select destacadas_de('dona')`);
comprobar('con 3 reportes de personas distintas se oculta', deB.colecciones[0].total === 1 && !deB.colecciones[0].historias.some((x) => x.id === itR.id));
await como('dona');
mias = await uno(`select destacadas_de('dona')`);
comprobar('su dueña ve cuántas tiene retiradas', mias.colecciones[0].retiradas === 1 && mias.colecciones[0].total === 1);
await como('beto');
await falla('una persona cualquiera no revisa', () => q(`select destacadas_reportadas()`), /permiso/);
await admin();
await q(`insert into moderadores (user_id, modulos) values ($1, array['revision'])`, [personas.revi]);
await como('revi');
const rep = await uno(`select destacadas_reportadas()`);
comprobar('el moderador ve lo reportado', rep.length === 1 && rep[0].id === itR.id && rep[0].reportes === 3 && rep[0].retirada === true
  && rep[0].motivos.includes('feo'), JSON.stringify(rep));
await uno(`select destacadas_moderar($1, false)`, [itR.id]);
await como('beto');
comprobar('si el moderador la deja, vuelve', (await uno(`select destacadas_de('dona')`)).colecciones[0].total === 2);
for (const u of ['r1', 'r2', 'r3']) { await como(u); await uno(`select destacadas_reportar($1, 'feo')`, [itR.id]); }
await como('beto');
comprobar('ya revisada, los reportes no la ocultan', (await uno(`select destacadas_de('dona')`)).colecciones[0].total === 2);
await como('aliceo');
await uno(`select destacadas_moderar($1, true)`, [itR.id]);
await como('beto');
deB = await uno(`select destacadas_de('dona')`);
comprobar('retirada por moderación, no aparece', deB.colecciones[0].total === 1 && !deB.colecciones[0].historias.some((x) => x.id === itR.id));
comprobar('y no hace de portada', deB.colecciones[0].portada.id !== itR.id);
await como('r1');
await falla('lo retirado no se reporta', () => q(`select destacadas_reportar($1, '')`, [itR.id]), /ya no está/);

// topes
console.log('Topes');
await admin();
const muchas = await q(`insert into historias (user_id, cancion, estilo) select $1, $2::jsonb, 'portada' from generate_series(1, 55) returning id`,
  [personas.dona, cancion('ttttttttt01')]);
await como('dona');
const grande = (await uno(`select destacadas_crear('Muchas', null)`)).creada;
let err = null;
for (const r of muchas) {
  try { await q(`select destacadas_anadir($1, $2)`, [grande, r.id]); } catch (e) { err = e.message; break; }
}
await volver();
mias = await uno(`select destacadas_de('dona')`);
comprobar('50 historias por destacada como mucho', mias.colecciones.find((c) => c.id === grande).total === 50 && /50/.test(err || ''), err);
for (let i = 3; i <= 10; i++) await uno(`select destacadas_crear($1, null)`, ['Col ' + i]);
await falla('10 destacadas como mucho', () => q(`select destacadas_crear('Once', null)`), /10 destacadas/);
await como('beto');
deB = await uno(`select destacadas_de('dona')`);
comprobar('las vacías no se enseñan a los demás', deB.colecciones.length === 2, deB.colecciones.map((c) => c.nombre).join(','));

// quitar y borrar (también sin beneficios)
await admin(); await quitarTitulo('dona', 'donador_caudal');
await como('dona');
mias = await uno(`select destacadas_quitar($1, $2)`, [col, it2.id]);
const c1 = mias.colecciones.find((c) => c.id === col);
comprobar('quitar la de portada (sin beneficios también)', c1.total === 0 && c1.portada === null, JSON.stringify(c1));
mias = await uno(`select destacadas_borrar($1)`, [col]);
comprobar('borrar una destacada', !mias.colecciones.some((c) => c.id === col) && mias.colecciones.length === 9);
mias = await uno(`select destacadas_borrar($1)`, [col]);
comprobar('borrar dos veces no rompe', mias.colecciones.length === 9);

// idempotencia: volver a pegar los archivos no pierde nada
await admin();
await db.exec(sql('disenos_donador.sql'));
await db.exec(sql('historias_destacadas.sql'));
await titulo('dona', 'donador_caudal');
await como('beto');
deB = await uno(`select destacadas_de('dona')`);
comprobar('pegar otra vez los archivos no borra nada', deB.colecciones.length === 1 && deB.colecciones[0].total === 50);

console.log(`\n${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
