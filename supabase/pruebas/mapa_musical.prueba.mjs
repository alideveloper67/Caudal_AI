// Pruebas de supabase/mapa_musical.sql (Mapa musical: lo más escuchado en tu ciudad y tu país) sobre PGlite.
//
//   node supabase/pruebas/mapa_musical.prueba.mjs
//
// Carga lo que va antes y ejecuta mapa_musical.sql DOS veces (se puede repetir sin romper); al final lo
// ejecuta otra vez con datos dentro y comprueba que no se pierde nada.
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
  'juegos_musicales.sql', 'mapa_musical.sql', 'mapa_musical.sql']) {
  await db.exec(sql(f));
}

let ok = 0, mal = 0;
function comprobar(nombre, cond, detalle = '') {
  if (cond) ok++; else { mal++; console.log('  FALLA: ' + nombre + (detalle ? '  -> ' + detalle : '')); }
}
const personas = {};
async function nuevaPersona(usuario, menor = false) {
  const r = await db.query(
    `insert into auth.users (id, email, raw_user_meta_data)
     values (gen_random_uuid(), $1, jsonb_build_object('usuario', $2::text, 'nombre', $2::text)) returning id`,
    [usuario + '@prueba.test', usuario]);
  personas[usuario] = r.rows[0].id;
  await db.query(`update public.perfiles set fecha_nacimiento = ${menor ? `(current_date - interval '15 years')::date` : `'1990-05-05'::date`} where id = $1`,
    [r.rows[0].id]);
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

const V = (pre, n) => (pre + String(n).padStart(11, '0')).slice(-11).replace(/^./, pre[0]);
const LIMA = { nombre: 'Lima', pais: 'PE', pais_nombre: 'Perú', lat: -12.04318, lon: -77.02824 };
const AREQUIPA = { nombre: 'Arequipa', pais: 'PE', pais_nombre: 'Perú', lat: -16.39889, lon: -71.535 };
const CUSCO = { nombre: 'Cusco', pais: 'PE', pais_nombre: 'Perú', lat: -13.52264, lon: -71.96734 };
const TRUJILLO = { nombre: 'Trujillo', pais: 'PE', pais_nombre: 'Perú', lat: -8.11599, lon: -79.02998 };
const PIURA = { nombre: 'Piura', pais: 'PE', pais_nombre: 'Perú', lat: -5.19449, lon: -80.63282 };

async function unirse(u, ciudad) {
  await como(u);
  const r = await uno(`select mapa_mi_ciudad($1::jsonb)`, [JSON.stringify(ciudad)]);
  // en las pruebas se adelanta la fecha del sí para que cuenten escuchas de «ayer»
  await comoAdmin(() => q(`update mapa_miembros set desde = now() - interval '3 days' where user_id = $1`, [personas[u]]));
  // y el último cambio queda «hace 11 minutos» para no chocar con el tope de uno cada 10 minutos
  await comoAdmin(() => q(`update mapa_cambios set fecha = fecha - interval '11 minutes' where user_id = $1`, [personas[u]]));
  return r;
}
async function escuchar(u, vid, { titulo = 'Tema ' + vid, artista = 'Artista ' + vid, veces = 1, hace = '1 day', clave } = {}) {
  await comoAdmin(async () => {
    for (let i = 0; i < veces; i++) {
      await q(`insert into escuchas (user_id, clave, datos, fecha) values ($1, $2, $3::jsonb, now() - $4::interval)`,
        [personas[u], clave ?? 'yt:' + vid, JSON.stringify({ video_id: vid, titulo, artista, duracion: 200 }), hace]);
    }
  });
}
const vaciar = () => comoAdmin(() => q(`delete from mapa_cache`));
const ciudades = async (pais = 'PE') => uno(`select mapa_ciudades($1)`, [pais]);
const ciudad = async (id) => uno(`select mapa_ciudad($1)`, [id]);

// ---------------------------------------------------------------- gente
// lima1..6 adultos · are1..4 adultos · cus1..4 adultos + cusm1..3 menores
// tru1..5 adultos + trum1..5 menores · piu1..5 adultos + pium1..3 menores · mirón sin ciudad
for (let i = 1; i <= 6; i++) await nuevaPersona('lima' + i);
for (let i = 1; i <= 4; i++) await nuevaPersona('are' + i);
for (let i = 1; i <= 4; i++) await nuevaPersona('cus' + i);
for (let i = 1; i <= 3; i++) await nuevaPersona('cusm' + i, true);
for (let i = 1; i <= 5; i++) await nuevaPersona('tru' + i);
for (let i = 1; i <= 5; i++) await nuevaPersona('trum' + i, true);
for (let i = 1; i <= 5; i++) await nuevaPersona('piu' + i);
for (let i = 1; i <= 3; i++) await nuevaPersona('pium' + i, true);
await nuevaPersona('miron');
await nuevaPersona('bloqueado');

// ================================================================ guardar mi ciudad
console.log('Guardar y validar');
{
  await como('lima1');
  const antes = await uno(`select mapa_mi_ciudad()`);
  comprobar('empieza apagado', antes.activo === false && antes.ciudad === null, JSON.stringify(antes));
  const r = await unirse('lima1', LIMA);
  comprobar('activo con su ciudad', r.activo === true && r.ciudad.nombre === 'Lima' && r.ciudad.pais === 'PE', JSON.stringify(r));
  comprobar('coordenadas de la ciudad redondeadas a 0,1°', Number(r.ciudad.lat) === -12 && Number(r.ciudad.lon) === -77,
    JSON.stringify(r.ciudad));
  const ex = await comoAdmin(() => q(`select lat::text, lon::text from mapa_ciudades`));
  comprobar('en la tabla tampoco hay más decimales', ex.every((x) => /^-?\d+\.\d$/.test(x.lat) && /^-?\d+\.\d$/.test(x.lon)), JSON.stringify(ex));

  // la capital escrita por otra persona (con otras coordenadas casi iguales) cae en la MISMA ciudad
  const r2 = await unirse('lima2', { ...LIMA, nombre: '  lima ', lat: -12.0464, lon: -77.0428 });
  comprobar('mismo nombre y país cerca: misma ciudad', r2.ciudad.id === r.ciudad.id, JSON.stringify(r2));
  const r3 = await unirse('lima3', { ...LIMA, nombre: 'Lima', lat: 40.7, lon: -84.1, pais: 'US', pais_nombre: 'Estados Unidos' });
  comprobar('Lima de otro país es otra ciudad', r3.ciudad.id !== r.ciudad.id);
  await unirse('lima3', LIMA);
  comprobar('la ciudad que se quedó sin nadie se borra',
    (await comoAdmin(() => uno(`select count(*)::int from mapa_ciudades where pais = 'US'`))) === 0);

  await como('miron');
  await falla('nombre con símbolos', () => q(`select mapa_mi_ciudad($1::jsonb)`, [JSON.stringify({ ...LIMA, nombre: '<script>' })]), /no es válido/);
  await falla('sin país', () => q(`select mapa_mi_ciudad($1::jsonb)`, [JSON.stringify({ ...LIMA, pais: 'Perú' })]), /país/);
  await falla('sin coordenadas', () => q(`select mapa_mi_ciudad($1::jsonb)`, [JSON.stringify({ nombre: 'Lima', pais: 'PE' })]), /coordenadas/);
  await falla('coordenadas imposibles', () => q(`select mapa_mi_ciudad($1::jsonb)`, [JSON.stringify({ ...LIMA, lat: 120 })]), /coordenadas/);
  comprobar('mirón sigue sin ciudad', (await uno(`select mapa_mi_ciudad()`)).activo === false);

  await anonimo();
  await falla('sin sesión no se puede', () => q(`select mapa_ciudades('PE')`), /permission|denied|permiso/i);
  await como('miron');
  await falla('las tablas no se leen directo', () => q(`select * from mapa_miembros`), /permission|denied/i);
  await falla('ni lo calculado', () => q(`select * from mapa_cache`), /permission|denied/i);
  await falla('las ayudas no se llaman', () => q(`select mapa_calcular(1, null, 20)`), /permission|denied/i);
}

// ================================================================ k-anonimato
console.log('k-anonimato');
{
  for (let i = 4; i <= 6; i++) await unirse('lima' + i, LIMA);
  await como('lima1');
  const idLima = (await uno(`select mapa_mi_ciudad()`)).ciudad.id;
  // los 6 escuchan «Himno» (A0); 3 escuchan «Raro» (B0); solo 2 escuchan «Secreto» (C0)
  for (let i = 1; i <= 4; i++) await escuchar('lima' + i, V('A', 0), { titulo: 'Himno', artista: 'Grupo 5' });
  for (let i = 1; i <= 3; i++) await escuchar('lima' + i, V('B', 0), { titulo: 'Raro', artista: 'Bareto', veces: 2 });
  await escuchar('lima5', V('C', 0), { titulo: 'Secreto', artista: 'Nadie conoce' });
  await escuchar('lima6', V('C', 0), { titulo: 'Secreto', artista: 'Nadie conoce', veces: 40 });
  await vaciar();

  // ahora solo hay 4+... activos: lima1..6 escucharon algo → 6 activos
  await como('miron');
  let p = await ciudades();
  const lima = p.ciudades.find((c) => c.nombre === 'Lima');
  comprobar('Lima con 6 oyentes se enseña', !!lima, JSON.stringify(p));
  comprobar('oyentes redondeados (6 → 5)', lima && lima.oyentes === 5, JSON.stringify(lima));
  comprobar('su canción top', lima && lima.cancion.titulo === 'Himno', JSON.stringify(lima && lima.cancion));
  comprobar('para el mirón no es su ciudad', lima && lima.mia === false);
  const d = await ciudad(idLima);
  const titulos = d.canciones.map((c) => c.titulo);
  comprobar('top de la ciudad', d.visible === true && titulos[0] === 'Himno' && titulos.includes('Raro'), JSON.stringify(titulos));
  comprobar('lo que escucharon solo 2 personas no sale (ni con 40 repeticiones)', !titulos.includes('Secreto'), JSON.stringify(titulos));
  comprobar('artistas con su canción', d.artistas[0].nombre === 'Grupo 5' && d.artistas[0].cancion.titulo === 'Himno', JSON.stringify(d.artistas));
  comprobar('artista de 2 personas tampoco', !d.artistas.some((a) => a.nombre === 'Nadie conoce'));
  const texto = JSON.stringify(d) + JSON.stringify(p);
  comprobar('nunca sale nadie (ni ids ni usuarios)',
    !Object.values(personas).some((id) => texto.includes(id)) && !/lima\d|"usuario"|user_id/.test(texto));

  // Arequipa: 4 personas → no existe para nadie
  for (let i = 1; i <= 4; i++) { await unirse('are' + i, AREQUIPA); await escuchar('are' + i, V('A', 0), { titulo: 'Himno', artista: 'Grupo 5' }); }
  await vaciar();
  await como('miron');
  p = await ciudades();
  comprobar('Arequipa con 4 no aparece', !p.ciudades.some((c) => c.nombre === 'Arequipa'), JSON.stringify(p.ciudades));
  await como('are1');
  const idAre = (await uno(`select mapa_mi_ciudad()`)).ciudad.id;
  await como('miron');
  const oculta = await ciudad(idAre);
  comprobar('pedirla por id no dice ni su nombre', oculta.visible === false && oculta.nombre === undefined, JSON.stringify(oculta));
  await como('are1');
  const mia = await ciudad(idAre);
  comprobar('a quien vive allí sí le dice cuál es (oculta)', mia.visible === false && mia.nombre === 'Arequipa' && !mia.canciones);
  p = await ciudades();
  comprobar('mi ciudad destacada aunque no se vea', p.mi_ciudad.nombre === 'Arequipa' && p.mi_ciudad.visible === false);
  comprobar('sin pedir país sale el mío', p.pais === 'PE' && p.pais_nombre === 'Perú');

  // la quinta persona la hace visible
  await comoAdmin(() => nuevaPersona('are5'));
  await unirse('are5', AREQUIPA);
  await escuchar('are5', V('D', 0), { titulo: 'Otra', artista: 'Otro' });
  await vaciar();
  p = await ciudades();
  comprobar('con 5 Arequipa aparece', p.ciudades.some((c) => c.nombre === 'Arequipa' && c.mia === true && c.oyentes === 5));
  comprobar('el país suma todo', p.oyentes === 10 && p.canciones[0].titulo === 'Himno', `${p.oyentes} ${JSON.stringify(p.canciones[0])}`);
  comprobar('lista de países', p.paises.length === 1 && p.paises[0].pais === 'PE' && p.paises[0].nombre === 'Perú', JSON.stringify(p.paises));

  // escuchas que no cuentan
  await escuchar('lima1', V('E', 0), { titulo: 'Viejo', artista: 'Viejo', hace: '9 days' });
  await escuchar('lima2', V('E', 0), { titulo: 'Viejo', artista: 'Viejo', hace: '9 days' });
  await escuchar('lima3', V('E', 0), { titulo: 'Viejo', artista: 'Viejo', hace: '9 days' });
  for (let i = 1; i <= 3; i++) await escuchar('lima' + i, '', { titulo: 'Mi grabación', artista: 'Yo', clave: 'archivo:/sdcard/mi_diario.mp3' });
  // antes del sí (hace 5 días; el sí fue hace 3)
  for (let i = 4; i <= 6; i++) await escuchar('lima' + i, V('F', 0), { titulo: 'Antes del sí', artista: 'Antes', hace: '5 days' });
  await vaciar();
  const d2 = await ciudad(idLima);
  const t2 = d2.canciones.map((c) => c.titulo);
  comprobar('lo de hace más de 7 días no cuenta', !t2.includes('Viejo'));
  comprobar('los archivos propios nunca', !t2.includes('Mi grabación') && !JSON.stringify(d2).includes('sdcard'));
  comprobar('lo de antes de activarlo no cuenta', !t2.includes('Antes del sí'), JSON.stringify(t2));
}

// ================================================================ menores
console.log('Menores');
{
  // Cusco: 4 mayores + 3 menores = 7 (< 10) y solo 4 mayores → no se enseña
  for (let i = 1; i <= 4; i++) { await unirse('cus' + i, CUSCO); await escuchar('cus' + i, V('G', 0), { titulo: 'Valicha', artista: 'Andino' }); }
  for (let i = 1; i <= 3; i++) { await unirse('cusm' + i, CUSCO); await escuchar('cusm' + i, V('G', 0), { titulo: 'Valicha', artista: 'Andino' }); }
  // Piura: 5 mayores + 3 menores = 8 → solo cuentan los mayores; la canción que solo oyen los menores no sale
  for (let i = 1; i <= 5; i++) { await unirse('piu' + i, PIURA); await escuchar('piu' + i, V('H', 0), { titulo: 'Tondero', artista: 'Norte' }); }
  for (let i = 1; i <= 3; i++) { await unirse('pium' + i, PIURA); await escuchar('pium' + i, V('I', 0), { titulo: 'Del cole', artista: 'Teen', veces: 3 }); }
  // Trujillo: 5 + 5 = 10 → cuentan todos
  for (let i = 1; i <= 5; i++) { await unirse('tru' + i, TRUJILLO); await escuchar('tru' + i, V('J', 0), { titulo: 'Marinera', artista: 'Norte' }); }
  for (let i = 1; i <= 5; i++) { await unirse('trum' + i, TRUJILLO); await escuchar('trum' + i, V('K', 0), { titulo: 'Del cole', artista: 'Teen', veces: 3 }); }
  await vaciar();
  await como('miron');
  const p = await ciudades();
  const nom = (n) => p.ciudades.find((c) => c.nombre === n);
  comprobar('Cusco (4 mayores + 3 menores) no se enseña', !nom('Cusco'));
  comprobar('Piura se enseña con sus 5 mayores', nom('Piura') && nom('Piura').oyentes === 5, JSON.stringify(nom('Piura')));
  const idPiura = nom('Piura').id;
  const piura = await ciudad(idPiura);
  comprobar('en Piura (grupo chico) lo de los menores no entra', !piura.canciones.some((c) => c.titulo === 'Del cole'),
    JSON.stringify(piura.canciones.map((c) => c.titulo)));
  comprobar('Trujillo (10) cuenta a todos', nom('Trujillo') && nom('Trujillo').oyentes === 10);
  const tru = await ciudad(nom('Trujillo').id);
  comprobar('en un grupo de 10 lo de los menores se suma como el de cualquiera', tru.canciones.some((c) => c.titulo === 'Del cole'));
  comprobar('el país (grande) también los suma', p.canciones.some((c) => c.titulo === 'Del cole'));
  comprobar('nada dice quién es menor', !/menor|mayor|edad/.test(JSON.stringify(p) + JSON.stringify(tru)));
  await como('cusm1');
  const yo = await uno(`select mapa_mi_ciudad()`);
  comprobar('un menor puede activarlo y ver su ciudad', yo.activo && yo.ciudad.nombre === 'Cusco');
}

// ================================================================ bloqueos
console.log('Bloqueos');
{
  // lima1 bloquea a «bloqueado»: el mapa que ve él es exactamente el mismo que el de cualquiera
  await comoAdmin(() => q(`insert into bloqueos (quien, a) values ($1, $2)`, [personas.lima1, personas.bloqueado]));
  await vaciar();
  await como('miron');
  const a = await ciudades();
  const idLima = a.ciudades.find((c) => c.nombre === 'Lima').id;
  const la = await ciudad(idLima);
  await como('bloqueado');
  const b = await ciudades();
  const lb = await ciudad(idLima);
  comprobar('el país sale igual para quien está bloqueado (no delata dónde vive quien lo bloqueó)',
    JSON.stringify({ ...a, mi_ciudad: null }) === JSON.stringify({ ...b, mi_ciudad: null }));
  comprobar('la ciudad también', JSON.stringify(la) === JSON.stringify(lb));
  comprobar('y en ninguno sale quién escuchó', !JSON.stringify(lb).includes(personas.lima1));
}

// ================================================================ quitar mi ciudad
console.log('Quitar');
{
  await como('are5');
  const r = await uno(`select mapa_mi_ciudad(null, true)`);
  comprobar('quitar deja el estado apagado', r.activo === false && r.ciudad === null);
  comprobar('su fila ya no existe', (await comoAdmin(() => uno(`select count(*)::int from mapa_miembros where user_id = $1`, [personas.are5]))) === 0);
  // sin vaciar a mano: quitar vacía lo calculado de su ciudad y su país al instante
  const p = await ciudades('PE');
  comprobar('Arequipa vuelve a 4 y desaparece al momento', !p.ciudades.some((c) => c.nombre === 'Arequipa'), JSON.stringify(p.ciudades.map((c) => c.nombre)));
  comprobar('sin ciudad, no hay ciudad mía', p.mi_ciudad === null);
  const otra = await uno(`select mapa_mi_ciudad(null, true)`);
  comprobar('quitar dos veces no falla', otra.activo === false);
  for (let i = 1; i <= 4; i++) { await como('are' + i); await uno(`select mapa_mi_ciudad(null, true)`); }
  comprobar('la ciudad vacía se borra del servidor',
    (await comoAdmin(() => uno(`select count(*)::int from mapa_ciudades where nombre = 'Arequipa'`))) === 0);
  comprobar('y lo calculado de ella también',
    (await comoAdmin(() => uno(`select count(*)::int from mapa_cache where clave like 'c:%' and substr(clave, 3)::bigint not in (select id from mapa_ciudades)`))) === 0);
  // cambiar de ciudad: deja de sumar en la otra
  await unirse('lima6', TRUJILLO);
  await vaciar();
  await como('miron');
  const p2 = await ciudades();
  comprobar('al mudarse a Trujillo, Lima baja a 5', p2.ciudades.find((c) => c.nombre === 'Lima').oyentes === 5);
  // borrar la cuenta borra la ciudad guardada
  await comoAdmin(() => q(`delete from auth.users where id = $1`, [personas.cus1]));
  comprobar('al borrar la cuenta se va su ciudad',
    (await comoAdmin(() => uno(`select count(*)::int from mapa_miembros where user_id = $1`, [personas.cus1]))) === 0);
}

// ================================================================ tope de cambios de ciudad
console.log('Tope de cambios');
{
  const envejecer = (u, t) => comoAdmin(() => q(`update mapa_cambios set fecha = fecha - $2::interval where user_id = $1`, [personas[u], t]));
  const poner = (c) => uno(`select mapa_mi_ciudad($1::jsonb)`, [JSON.stringify(c)]);
  const TACNA = { nombre: 'Tacna', pais: 'PE', pais_nombre: 'Perú', lat: -18.01, lon: -70.25 };
  await como('miron');
  comprobar('el primer sí se permite', (await poner(LIMA)).ciudad.nombre === 'Lima');
  comprobar('guardar la misma ciudad otra vez no es un cambio', (await poner(LIMA)).ciudad.nombre === 'Lima');
  await falla('cambiar enseguida no se permite', () => poner(CUSCO), /Espera unos minutos/);
  await falla('ni a una ciudad nueva', () => poner(TACNA), /Espera unos minutos/);
  comprobar('el intento rechazado no crea la ciudad',
    (await comoAdmin(() => uno(`select count(*)::int from mapa_ciudades where nombre = 'Tacna'`))) === 0);
  comprobar('quitar se permite siempre', (await uno(`select mapa_mi_ciudad(null, true)`)).activo === false);
  await falla('quitar y volver a sumarse enseguida no esquiva el tope', () => poner(LIMA), /Espera unos minutos/);
  await envejecer('miron', '11 minutes');
  comprobar('pasados 10 minutos, segundo cambio', (await poner(CUSCO)).ciudad.nombre === 'Cusco');
  await envejecer('miron', '11 minutes');
  comprobar('tercer cambio del día', (await poner(PIURA)).ciudad.nombre === 'Piura');
  await envejecer('miron', '11 minutes');
  await falla('el cuarto del día no', () => poner(TRUJILLO), /Ya cambiaste tu ciudad varias veces hoy\. Prueba mañana\./);
  comprobar('sigue en la de antes', (await uno(`select mapa_mi_ciudad()`)).ciudad.nombre === 'Piura');
  comprobar('quitar se permite aunque llegó al tope', (await uno(`select mapa_mi_ciudad(null, true)`)).activo === false);
  await falla('y volver a sumarse ese día tampoco', () => poner(LIMA), /varias veces hoy/);
  await envejecer('miron', '25 hours');
  comprobar('al día siguiente se puede otra vez', (await poner(LIMA)).ciudad.nombre === 'Lima');
  comprobar('los cambios solo guardan la hora (nunca la ciudad)',
    JSON.stringify(await comoAdmin(() => q(`select column_name from information_schema.columns where table_name = 'mapa_cambios' order by 1`)))
      === JSON.stringify([{ column_name: 'fecha' }, { column_name: 'id' }, { column_name: 'user_id' }]));
  await falla('la tabla de cambios no se lee directo', () => q(`select * from mapa_cambios`), /permission|denied/i);
  await uno(`select mapa_mi_ciudad(null, true)`);
}

// ================================================================ ciudad con pocos: su gente solo ve el nombre
console.log('Ciudad con menos de 5');
{
  const TACNA = { nombre: 'Tacna', pais: 'PE', pais_nombre: 'Perú', lat: -18.01, lon: -70.25 };
  for (let i = 1; i <= 4; i++) await comoAdmin(() => nuevaPersona('tac' + i));
  // 4 personas escuchan lo mismo varias veces: la canción pasaría el umbral de 3, pero la ciudad no llega a 5
  for (let i = 1; i <= 4; i++) {
    await unirse('tac' + i, TACNA);
    await escuchar('tac' + i, V('T', 0), { titulo: 'Solo de Tacna', artista: 'Banda Tacneña', veces: 4 });
  }
  await vaciar();
  await como('tac1');
  const id = (await uno(`select mapa_mi_ciudad()`)).ciudad.id;
  const d = await ciudad(id);
  comprobar('ve el nombre de su ciudad', d.nombre === 'Tacna' && d.mia === true && d.visible === false, JSON.stringify(d));
  comprobar('y nada más: ni top, ni artistas, ni oyentes',
    JSON.stringify(Object.keys(d).sort()) === JSON.stringify(['id', 'mia', 'nombre', 'pais', 'pais_nombre', 'visible']), JSON.stringify(d));
  const p = await ciudades();
  comprobar('su ciudad destacada, oculta y sin cifras',
    p.mi_ciudad.nombre === 'Tacna' && p.mi_ciudad.visible === false
      && JSON.stringify(Object.keys(p.mi_ciudad).sort()) === JSON.stringify(['id', 'nombre', 'pais', 'visible']), JSON.stringify(p.mi_ciudad));
  comprobar('no está en la lista de ciudades', !p.ciudades.some((c) => c.nombre === 'Tacna'));
  comprobar('lo que solo escucha Tacna no se ve en ningún lado',
    !JSON.stringify(d).includes('Solo de Tacna') && !JSON.stringify(p.ciudades).includes('Solo de Tacna'));
}
// ================================================================ idempotencia
console.log('Idempotencia');
{
  const antes = await comoAdmin(async () => ({
    c: await uno(`select count(*)::int from mapa_ciudades`),
    m: await uno(`select count(*)::int from mapa_miembros`),
  }));
  await admin();
  await db.exec(sql('mapa_musical.sql'));
  const despues = { c: await uno(`select count(*)::int from mapa_ciudades`), m: await uno(`select count(*)::int from mapa_miembros`) };
  comprobar('repetir el .sql no pierde nada', JSON.stringify(antes) === JSON.stringify(despues), JSON.stringify([antes, despues]));
  await vaciar();
  await como('miron');
  const p = await ciudades();
  comprobar('y todo sigue funcionando', p.ciudades.some((c) => c.nombre === 'Lima'));
  // la caché dura 10 minutos y es la misma para todos
  await escuchar('lima2', V('L', 0), { titulo: 'Nueva', artista: 'Nueva' });
  await como('miron');
  const p2 = await ciudades();
  comprobar('lo guardado se reutiliza (no recalcula en cada visita)', JSON.stringify(p) === JSON.stringify(p2));
}

console.log(`\n${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
