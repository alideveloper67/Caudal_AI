// Pruebas de supabase/adivina_dificultad.sql (dificultades, opciones engañosas y cambio de canción de
// «Adivina la canción») sobre PGlite.
//
//   node supabase/pruebas/adivina_dificultad.prueba.mjs
//
// Carga lo de antes, juegos_musicales.sql y este DOS veces; al final, con datos dentro, vuelve a pegar
// juegos_musicales.sql y este (el orden que se usa en Supabase) y comprueba que no se pierde nada.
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
  'juegos_musicales.sql', 'juegos_musicales.sql']) {
  await db.exec(sql(f));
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
  await db.query(`update public.perfiles set fecha_nacimiento = '1990-05-05'::date where id = $1`, [r.rows[0].id]);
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

// ================================================================ datos
// ana y beto son amigos; los demás escuchan. Karol G y Bad Bunny tienen varias canciones (con subidas
// repetidas: «(Letra)», «Live», «Official Video»); Queen tiene la misma canción remasterizada; 14 de
// rock y 14 de pop con una canción cada uno.
for (const u of ['ana', 'beto', 'fan', 'nadie', 'oyente1', 'oyente2', 'oyente3']) await nuevaPersona(u);
await admin();
await q(`insert into amistades (de, para, estado, respondido) values ($1, $2, 'aceptada', now())`, [personas.ana, personas.beto]);

let nv = 0;
const vid = () => ('v' + String(nv++).padStart(10, '0'));
const canciones = [];
const agregar = (titulo, artista, duracion = 200, extra = {}) => {
  const c = { video_id: vid(), titulo, artista, artistas: [{ nombre: artista, id: '' }], duracion, ...extra };
  canciones.push(c);
  return c;
};
['Provenza', 'Provenza (Letra)', 'Bichota', 'Tusa', 'Mamiii', 'Si Antes Te Hubiera Conocido']
  .forEach((t) => agregar(t, 'Karol G', 210, { genero: 'reggaeton' }));
['Tití Me Preguntó', 'Tití Me Preguntó (Live)', 'Monaco', 'Callaita', 'Yonaguni']
  .forEach((t) => agregar(t, 'Bad Bunny', 220, { genero: 'reggaeton' }));
agregar('Bohemian Rhapsody', 'Queen', 354);
agregar('Bohemian Rhapsody (Remastered 2011)', 'Queen', 355);
agregar('Bohemian Rhapsody - Official Video', 'QueenVEVO', 356);
const rock = ['Soda Stereo', 'Nirvana', 'Metallica', 'Caifanes', 'Mana', 'Oasis', 'Radiohead', 'Green Day',
  'Linkin Park', 'Pearl Jam', 'Bon Jovi', 'Iron Maiden', 'Slipknot', 'AC/DC'];
const pop = ['Taylor Swift', 'Dua Lipa', 'Ed Sheeran', 'Adele', 'Shakira', 'Harry Styles', 'Bruno Mars', 'Rihanna',
  'Lady Gaga', 'Katy Perry', 'Coldplay', 'Billie Eilish', 'Camilo', 'Morat'];
rock.forEach((a, i) => agregar('Tema rock ' + String.fromCharCode(97 + i) + ' fuerte', a, 240, { genero: 'rock' }));
pop.forEach((a, i) => agregar('Cancion pop ' + String.fromCharCode(97 + i) + ' suave', a, 180, { genero: 'pop' }));
agregar('Sin duracion', 'Nadie Conocido', 0);
const oyentes = ['beto', 'fan', 'nadie', 'oyente1', 'oyente2', 'oyente3'];
for (const [i, c] of canciones.entries()) {
  for (const u of oyentes.slice(0, 2 + (i % 4))) {
    await q(`insert into escuchas (user_id, clave, datos, fecha) values ($1, $2, $3::jsonb, now() - interval '1 day')`,
      [personas[u], 'yt:' + c.video_id, JSON.stringify(c)]);
  }
}

// ================================================================ instalación
console.log('Instalación');
await db.exec(sql('adivina_dificultad.sql'));
await db.exec(sql('adivina_dificultad.sql'));
comprobar('una sola adivina_crear (sin dos candidatas para PostgREST)',
  Number(await uno(`select count(*) from pg_proc where proname = 'adivina_crear'`)) === 1);
comprobar('el catálogo se llenó con las escuchas', Number(await uno(`select count(*) from juegos_catalogo`)) === canciones.length,
  String(await uno(`select count(*) from juegos_catalogo`)));
comprobar('la marca quedó en la última escucha',
  Number(await uno(`select ultima_escucha from juegos_catalogo_marca`)) === Number(await uno(`select max(id) from escuchas`)));

// ================================================================ comparar canciones
console.log('Comparar canciones');
const unoA = (t, p) => comoAdmin(() => uno(t, p));
const tb = (t) => unoA(`select adivina_titulo_base($1)`, [t]);
const ab = (t) => unoA(`select adivina_artista_base($1)`, [t]);
const par = (x, y) => unoA(`select adivina_parecidas(adivina_titulo_base($1), adivina_titulo_base($2))`, [x, y]);
comprobar('sin «(Letra)»', (await tb('Provenza (Letra)')) === 'provenza');
comprobar('sin «Lyrics», «Official Video» ni «feat.»', (await tb('Tusa feat. Nicki Minaj - Official Video Lyrics')) === 'tusa', await tb('Tusa feat. Nicki Minaj - Official Video Lyrics'));
comprobar('sin tildes', (await tb('Tití Me Preguntó (Live)')) === 'titi me pregunto');
comprobar('remasterizada = la misma', await par('Bohemian Rhapsody', 'Bohemian Rhapsody (Remastered 2011)'));
comprobar('«Artista - Título» = la misma', await par('Adele - Hello', 'Hello (Live at the BBC)'));
comprobar('títulos distintos no se confunden', !(await par('Tusa', 'Bichota')));
comprobar('una palabra corta no se come a otra', !(await par('Yo', 'Yo Perreo Sola')));
comprobar('títulos en coreano no quedan vacíos', (await tb('다이너마이트')).length > 0);
comprobar('artista: el primero de una colaboración', (await ab('Karol G, Nicki Minaj')) === 'karol g');
comprobar('artista: sin VEVO ni «- Topic»', (await ab('QueenVEVO')) === 'queen' && (await ab('Queen - Topic')) === 'queen');

// ================================================================ dificultades
console.log('Dificultades');
const pregunta = (id, n) => comoAdmin(() => uno(`select preguntas -> ($2::int - 1) from juegos_adivina where id = $1`, [id, n]));
const preguntas = (id) => comoAdmin(() => uno(`select preguntas from juegos_adivina where id = $1`, [id]));
const artistaDe = Object.fromEntries(canciones.map((c) => [c.titulo, c.artista]));
const generoDe = Object.fromEntries(canciones.map((c) => [c.titulo, c.genero ?? null]));
const tbs = {};
for (const c of canciones) tbs[c.titulo] = await tb(c.titulo);

async function revisarOpciones(nombre, ps, dif) {
  let repetidas = 0, versiones = 0, artistasRepetidos = 0, mismoArtista = 0, conMismo = 0, generoBien = 0, generoTotal = 0;
  for (const p of ps) {
    const ops = p.opciones;
    const claves = ops.map((o) => o.titulo + '|' + o.artista);
    if (new Set(claves).size !== 4) repetidas++;
    const bases = await Promise.all(ops.map((o) => tb(o.titulo)));
    for (let i = 0; i < 4; i++) for (let j = i + 1; j < 4; j++) {
      if (await unoA(`select adivina_parecidas($1, $2)`, [bases[i], bases[j]])) versiones++;
    }
    const correcta = ops[p.correcta];
    const falsas = ops.filter((_, i) => i !== p.correcta);
    if (correcta.titulo !== p.cancion.titulo) repetidas++;
    if (dif === 'facil') {
      const arts = await Promise.all(ops.map((o) => ab(o.artista)));
      if (new Set(arts).size !== 4) artistasRepetidos++;
    } else {
      const a = p.cancion.artista;
      // cuántas canciones distintas tiene ese artista además de esta
      const otras = new Set(canciones.filter((c) => c.artista.replace('VEVO', '') === a.replace('VEVO', '')
        && !(tbs[c.titulo] === tbs[p.cancion.titulo] || tbs[c.titulo].includes(tbs[p.cancion.titulo]) || tbs[p.cancion.titulo].includes(tbs[c.titulo])))
        .map((c) => tbs[c.titulo])).size;
      if (otras >= 3) {
        conMismo++;
        if (falsas.every((f) => artistaDe[f.titulo] === a)) mismoArtista++;
      } else if (generoDe[p.cancion.titulo] === 'rock') {
        generoTotal++;
        if (falsas.filter((f) => generoDe[f.titulo] === 'rock').length >= 2) generoBien++;
      }
    }
  }
  comprobar(`${nombre}: 4 opciones distintas y la correcta es la canción`, repetidas === 0, String(repetidas));
  comprobar(`${nombre}: nunca dos versiones de la misma canción`, versiones === 0, String(versiones));
  if (dif === 'facil') comprobar(`${nombre}: cada opción de un artista distinto`, artistasRepetidos === 0, String(artistasRepetidos));
  else {
    comprobar(`${nombre}: con artista de 4+ canciones, las 3 falsas son suyas`, mismoArtista === conMismo, `${mismoArtista}/${conMismo}`);
    comprobar(`${nombre}: si no, parecidas (mismo género)`, generoTotal === 0 || generoBien / generoTotal >= 0.8, `${generoBien}/${generoTotal}`);
  }
  return { conMismo, generoTotal };
}

await como('ana');
await falla('una dificultad que no existe', () => q(`select adivina_crear('solo', 'popular', null, null, null, 'extrema')`), /dificultad/);
const reglas = { facil: { frag: 12, min: 10, max: 17 }, normal: { frag: 8 }, dificil: { frag: 5 } };
const todas = { facil: [], normal: [], dificil: [] };
for (const dif of ['facil', 'normal', 'dificil']) {
  for (let k = 0; k < 4; k++) {
    const p = await uno(`select adivina_crear('solo', 'popular', null, null, null, $1)`, [dif]);
    comprobar(`${dif}: la partida dice su dificultad`, p.dificultad === dif && p.dificultad_nombre === { facil: 'Fácil', normal: 'Normal', dificil: 'Difícil' }[dif]
      && p.fragmento_s === reglas[dif].frag, JSON.stringify(p).slice(0, 160));
    todas[dif].push(...(await preguntas(p.id)));
    if (k === 0) {
      const t = await uno(`select adivina_pregunta($1)`, [p.id]);
      comprobar(`${dif}: la pregunta suena ${reglas[dif].frag} s`, t.fragmento_s === reglas[dif].frag && t.dificultad === dif, JSON.stringify(t));
    }
  }
  const ps = todas[dif];
  const malInicio = ps.filter((x) => {
    const d = x.cancion.duracion, i = x.inicio;
    if (d < 60) return i !== 0;
    if (x.fragmento_s !== reglas[dif].frag) return true;
    if (dif === 'facil') return i < 10 || i > 17 || i + 12 > d;
    if (dif === 'dificil') return i < 10 || i < Math.floor(d * 0.30) || i > Math.floor(d * 0.45) || i > d - 25;
    return i < Math.floor(d * 0.25) || i > Math.floor(d * 0.60) || i > d - 15;
  });
  comprobar(`${dif}: el fragmento empieza donde toca`, malInicio.length === 0, JSON.stringify(malInicio.slice(0, 2)));
  comprobar(`${dif}: el momento queda anotado`, ps.every((x) => x.momento === (x.cancion.duracion < 60 ? 'comienzo'
    : { facil: 'estrofa', normal: 'medio', dificil: 'estribillo' }[dif])));
  comprobar(`${dif}: 10 canciones distintas por partida`, ps.length === 40);
  comprobar(`${dif}: la de sin duración casi nunca sale`, ps.filter((x) => x.cancion.duracion === 0).length === 0);
  const r = await revisarOpciones(dif, ps, dif);
  if (dif !== 'facil') comprobar(`${dif}: hubo preguntas de Karol G o Bad Bunny para revisar`, r.conMismo > 0, String(r.conMismo));
}
{
  // dentro de una partida tampoco salen dos versiones de la misma canción como preguntas
  let dobles = 0;
  for (const dif of ['facil', 'normal', 'dificil']) {
    for (let k = 0; k < 4; k++) {
      const ps = todas[dif].slice(k * 10, k * 10 + 10);
      const b = ps.map((x) => tbs[x.cancion.titulo]);
      for (let i = 0; i < 10; i++) for (let j = i + 1; j < 10; j++) {
        if (await unoA(`select adivina_parecidas($1, $2)`, [b[i], b[j]])) dobles++;
      }
    }
  }
  comprobar('las 10 preguntas de una partida son canciones distintas', dobles === 0, String(dobles));
}

// ================================================================ la llamada de las apps ya publicadas
console.log('Apps ya publicadas');
let vieja = await uno(`select adivina_crear(p_modo => 'solo', p_fuente => 'popular', p_genero => null, p_rival => null, p_grupo => null)`);
comprobar('la llamada vieja (5 parámetros con nombre) sigue creando partidas normales', vieja.dificultad === 'normal' && vieja.total === 10);
vieja = await uno(`select adivina_crear('solo', 'genero', 'rock')`);
comprobar('y la de 3 sin nombre también', vieja.dificultad === 'normal' && vieja.genero === 'rock');
{
  const t = await uno(`select adivina_pregunta($1)`, [vieja.id]);
  comprobar('la pregunta sigue trayendo lo que lee la app vieja', t.n === 1 && t.pista.video_id && Number.isInteger(t.inicio)
    && t.fragmento_s === 8 && t.limite_ms === 15000);
  const ps = await preguntas(vieja.id);
  const generos = await comoAdmin(() => Promise.all(ps.map((x) => uno(`select genero from juegos_catalogo where vid = $1`, [x.cancion.video_id]))));
  comprobar('de género: todas de rock', generos.every((g) => g === 'rock'), JSON.stringify(ps.map((x) => x.cancion.titulo)));
}

// ================================================================ puntos
console.log('Puntos');
const correctaDe = async (id, n) => {
  const yo = personas[quienSoy];
  const cambio = await comoAdmin(async () => (await q(`select cambio from juegos_adivina_turnos where partida = $1 and user_id = $2 and n = $3`, [id, yo, n]))[0]?.cambio);
  return cambio ? Number(cambio.correcta) : Number((await pregunta(id, n)).correcta);
};
async function jugar(id, { bien = true } = {}) {
  const pts = [];
  for (;;) {
    const p = await uno(`select adivina_pregunta($1)`, [id]);
    if (p.fin) return { fin: p, pts };
    await uno(`select adivina_opciones($1, $2)`, [id, p.n]);
    const c = await correctaDe(id, p.n);
    const r = await uno(`select adivina_responder($1, $2, $3)`, [id, p.n, bien ? c : (c + 1) % 4]);
    pts.push(r);
    if (r.fin) return { fin: r, pts };
  }
}
const totales = {};
for (const dif of ['facil', 'normal', 'dificil']) {
  const p = await uno(`select adivina_crear('solo', 'popular', null, null, null, $1)`, [dif]);
  const { pts } = await jugar(p.id);
  let bien = true;
  for (const r of pts) {
    const base = await unoA(`select adivina_puntos($1, $2)`, [r.ms, r.racha]);
    const esperado = Math.round(base * { facil: 0.75, normal: 1, dificil: 1.5 }[dif]);
    if (r.puntos !== esperado) bien = false;
  }
  comprobar(`${dif}: cada acierto vale ×${{ facil: '0,75', normal: '1', dificil: '1,5' }[dif]}`, bien, JSON.stringify(pts.slice(0, 2)));
  const fin = await uno(`select adivina_partida($1)`, [p.id]);
  totales[dif] = fin.yo.puntos;
  comprobar(`${dif}: la partida suma lo de cada respuesta`, fin.yo.puntos === pts.reduce((s, r) => s + r.puntos, 0) && fin.yo.terminado);
}
comprobar('difícil da más que normal y normal más que fácil', totales.dificil > totales.normal && totales.normal > totales.facil, JSON.stringify(totales));
{
  const rk = await uno(`select adivina_ranking('global')`);
  comprobar('el ranking sigue sumando', rk.filas.some((f) => f.persona.yo && f.puntos > 0), JSON.stringify(rk.filas));
  comprobar('y las insignias siguen saliendo', rk.insignias.some((i) => i.clave === 'adivina_primera') && rk.insignias.some((i) => i.clave === 'adivina_perfecta'));
  const mias = await uno(`select adivina_mias()`);
  comprobar('mis partidas traen la dificultad', mias.recientes.every((x) => ['facil', 'normal', 'dificil'].includes(x.dificultad)));
}

// ================================================================ duelo: la misma dificultad para los dos
console.log('Duelo');
const d = await uno(`select adivina_crear('duelo', 'popular', null, $1::uuid, null, 'dificil')`, [personas.beto]);
comprobar('duelo difícil creado', d.modo === 'duelo' && d.dificultad === 'dificil');
await como('beto');
{
  const mias = await uno(`select adivina_mias()`);
  const reto = mias.pendientes.find((x) => x.id === d.id);
  comprobar('el reto le llega con su dificultad', reto && reto.dificultad === 'dificil' && reto.dificultad_nombre === 'Difícil');
  const t = await uno(`select adivina_pregunta($1)`, [d.id]);
  comprobar('el rival oye lo mismo: 5 s del estribillo', t.fragmento_s === 5 && t.dificultad === 'dificil' && t.momento === 'estribillo');
  const p1 = await pregunta(d.id, 1);
  comprobar('y la misma canción', t.pista.video_id === p1.cancion.video_id);
}

// ================================================================ cambiar una canción que no suena
console.log('Cambiar una canción que no suena');
{
  const original = (await pregunta(d.id, 1)).cancion;
  const c1 = await uno(`select adivina_cambiar($1, 1)`, [d.id]);
  const enPartida = (await preguntas(d.id)).map((x) => x.cancion.video_id);
  comprobar('trae otra canción que no está en la partida', c1.n === 1 && c1.cambiada === true && !enPartida.includes(c1.pista.video_id)
    && c1.fragmento_s === 5 && c1.dificultad === 'dificil', JSON.stringify(c1));
  const otraVez = await uno(`select adivina_pregunta($1)`, [d.id]);
  comprobar('pedir la pregunta de nuevo da la cambiada', otraVez.n === 1 && otraVez.pista.video_id === c1.pista.video_id);
  const o = await uno(`select adivina_opciones($1, 1)`, [d.id]);
  // (la que se cambió puede salir como opción falsa en Difícil: es del mismo artista y no se llegó a oír)
  comprobar('las opciones son las de la cambiada', o.opciones.some((x) => x.titulo === c1.pista.titulo) && original.video_id !== c1.pista.video_id);
  await falla('ya vistas las opciones, no se cambia', () => q(`select adivina_cambiar($1, 1)`, [d.id]), /viste las opciones/);
  const c = await correctaDe(d.id, 1);
  const r = await uno(`select adivina_responder($1, 1, $2)`, [d.id, c]);
  comprobar('se responde con la correcta de la cambiada', r.correcta === true && r.cancion.video_id === c1.pista.video_id);
  for (const n of [2, 3]) {
    await uno(`select adivina_pregunta($1)`, [d.id]);
    await uno(`select adivina_cambiar($1, $2)`, [d.id, n]);
    await uno(`select adivina_opciones($1, $2)`, [d.id, n]);
    await uno(`select adivina_responder($1, $2, $3)`, [d.id, n, await correctaDe(d.id, n)]);
  }
  const t4 = await uno(`select adivina_pregunta($1)`, [d.id]);
  comprobar('tras 3 cambios ya no se ofrece', t4.n === 4 && t4.puede_cambiar === false);
  await falla('ni se deja un cuarto', () => q(`select adivina_cambiar($1, 4)`, [d.id]), /3 canciones/);
  const j = await uno(`select adivina_partida($1)`, [d.id]);
  comprobar('mis respuestas muestran la canción que oí', j.respuestas[0].cancion.video_id === c1.pista.video_id && j.yo.cambios === 3);
  comprobar('cambiar no cuenta como fallo', j.yo.aciertos === 3 && j.yo.respondidas === 3);
  await jugar(d.id);
  await como('ana');
  const ta = await uno(`select adivina_pregunta($1)`, [d.id]);
  comprobar('a la otra persona le sigue tocando la original', ta.pista.video_id === original.video_id);
  await falla('no se cambia la pregunta de otra persona sin haberla pedido', () => q(`select adivina_cambiar($1, 2)`, [d.id]), /escucha el fragmento/);
  await jugar(d.id);
  const fin = await uno(`select adivina_partida($1)`, [d.id]);
  comprobar('el duelo se resuelve como siempre', fin.resuelto === true && ['ganaste', 'perdiste', 'empate'].includes(fin.resultado));
}

// ================================================================ grupo
console.log('Grupo');
{
  await admin();
  const grupo = await uno(`insert into grupos (nombre, dueno) values ('Los del barrio', $1) returning id`, [personas.fan]);
  for (const u of ['fan', 'ana', 'nadie']) {
    await q(`insert into grupo_miembros (grupo, user_id, rol) values ($1, $2, $3)`, [grupo, personas[u], u === 'fan' ? 'dueno' : 'miembro']);
  }
  await como('fan');
  const g = await uno(`select adivina_crear('grupo', 'popular', null, null, $1::uuid, 'facil')`, [grupo]);
  comprobar('partida de grupo fácil', g.modo === 'grupo' && g.dificultad === 'facil');
  await como('nadie');
  const t = await uno(`select adivina_pregunta($1)`, [g.id]);
  comprobar('el grupo entero juega fácil (12 s)', t.fragmento_s === 12 && t.dificultad === 'facil');
}

// ================================================================ permisos
console.log('Permisos');
await como('ana');
await falla('las tablas nuevas no se leen', () => q(`select * from juegos_catalogo`), /permission denied/i);
await falla('ni la caché', () => q(`select * from juegos_banco_cache`), /permission denied/i);
await falla('las ayudas internas no se llaman', () => q(`select adivina_armar_dificultad('popular', null, null, 10, 'facil')`), /permission denied/i);
await falla('ni la del catálogo', () => q(`select adivina_catalogo_al_dia(10)`), /permission denied/i);
await anonimo();
await falla('sin cuenta no se crea', () => q(`select adivina_crear('solo')`), /permission denied|Entra con tu cuenta/i);
await falla('ni se cambia', () => q(`select adivina_cambiar(1, 1)`), /permission denied|Entra con tu cuenta/i);

// ================================================================ catálogo al día y rapidez
console.log('Catálogo al día');
await admin();
{
  const nueva = { video_id: 'nuevo000001', titulo: 'Estreno de hoy', artista: 'Karol G', duracion: 190 };
  await q(`insert into escuchas (user_id, clave, datos) values ($1, 'yt:nuevo000001', $2::jsonb)`, [personas.fan, JSON.stringify(nueva)]);
  await como('ana');
  await uno(`select adivina_crear('solo', 'popular', null, null, null, 'normal')`);
  await admin();
  comprobar('lo escuchado después entra solo al catálogo', Number(await uno(`select count(*) from juegos_catalogo where vid = 'nuevo000001'`)) === 1);
  comprobar('con su artista limpio', (await uno(`select artista_base from juegos_catalogo where vid = 'nuevo000001'`)) === 'karol g');
  comprobar('el género se guardó una sola vez por canción', Number(await uno(`select count(*) from juegos_catalogo where genero_listo`)) > 30);
  comprobar('la lista de populares quedó en caché', Number(await uno(`select count(*) from juegos_banco_cache where clave = 'top800'`)) === 1);
}

// ================================================================ idempotencia con datos
console.log('Idempotencia');
await admin();
const cuenta = () => uno(`select (select count(*) from juegos_adivina) + (select count(*) from juegos_adivina_turnos)
  + (select count(*) from juegos_catalogo) + (select count(*) from juegos_insignias)`);
const antes = await cuenta();
const difAntes = await uno(`select count(*) from juegos_adivina where dificultad = 'dificil'`);
await db.exec(sql('juegos_musicales.sql'));
await db.exec(sql('adivina_dificultad.sql'));
comprobar('pegar los dos otra vez no borra nada', Number(antes) === Number(await cuenta()) && Number(antes) > 0);
comprobar('ni las dificultades', Number(difAntes) === Number(await uno(`select count(*) from juegos_adivina where dificultad = 'dificil'`)) && Number(difAntes) > 0);
comprobar('sigue habiendo una sola adivina_crear', Number(await uno(`select count(*) from pg_proc where proname = 'adivina_crear'`)) === 1);
await como('ana');
const tras = await uno(`select adivina_crear(p_modo => 'solo', p_fuente => 'popular', p_genero => null, p_rival => null, p_grupo => null)`);
comprobar('y la llamada vieja sigue respondiendo', tras.dificultad === 'normal');
await falla('los permisos siguen cerrados', () => q(`select * from juegos_catalogo`), /permission denied/i);

console.log(`adivina_dificultad: ${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
