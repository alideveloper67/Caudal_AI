// Pruebas de supabase/donadores_beneficios.sql (número de donador, fondo animado y fuentes) sobre PGlite.
//
//   node supabase/pruebas/donadores_beneficios.prueba.mjs
//
// Carga esquema + social + listas + listas_perfil + premium + perfil_portada + donadores_extra, crea
// donadores ANTES de aplicar el archivo (para probar el reparto de números de los que ya existían) y lo
// ejecuta DOS veces (tiene que poder pegarse de nuevo sin romper nada).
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
for (const f of ['esquema.sql', 'social.sql', 'listas.sql', 'listas_perfil.sql', 'premium.sql',
  'perfil_portada.sql', 'donadores_extra.sql']) {
  await db.exec(sql(f));
}
// como en Supabase: las funciones pueden escribir en storage.objects (la seguridad la ponen las políticas)
await db.exec(`grant select, insert, update, delete on storage.objects to authenticated`);

let ok = 0, mal = 0;
const fallos = [];
function comprobar(nombre, cond, detalle = '') {
  if (cond) ok++; else { mal++; fallos.push(nombre); console.log('  FALLA: ' + nombre + (detalle ? '  -> ' + detalle : '')); }
}
const personas = {};
async function nuevaPersona(usuario) {
  const r = await db.query(
    `insert into auth.users (id, email, raw_user_meta_data)
     values (gen_random_uuid(), $1, jsonb_build_object('usuario', $2::text, 'nombre', $2::text)) returning id`,
    [usuario + '@prueba.test', usuario]);
  personas[usuario] = r.rows[0].id;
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
const titulo = (u, clave, nombre, vence = null, creado = null) => q(
  `insert into titulos_especiales (user_id, titulo, nombre, vence, creado) values ($1, $2, $3, $4, coalesce($5, now()))
   on conflict (user_id, titulo) do update set vence = excluded.vence`, [personas[u], clave, nombre, vence, creado]);
const numeroDe = async (u) => {
  const r = await q(`select numero from numeros_donador where user_id = $1`, [personas[u]]);
  return r.length ? r[0].numero : null;
};
const fila = async (u) => {
  const quien = quienSoy;
  await db.exec('reset role');
  const r = (await q(
    `select fondo_animado, fondo_animado_url, fondo_animado_cambio, fuente_perfil from perfiles where id = $1`,
    [personas[u]]))[0];
  quienSoy = quien;
  if (quien) await volver();
  return r;
};

// viejo2 (donó en enero) y viejo1 (en marzo) existían antes del archivo; los insertamos al revés para
// comprobar que manda la fecha del título y no el orden de inserción.
for (const u of ['viejo1', 'viejo2', 'funda', 'prueba', 'normal', 'nuevo', 'otro', 'nino', 'r1', 'r2', 'r3'])
  await nuevaPersona(u);
await admin();
await titulo('viejo1', 'donador_caudal', 'Donador de Caudal', null, '2026-03-01');
await titulo('viejo2', 'donador_caudal', 'Donador de Caudal', null, '2026-01-15');
await titulo('funda', 'fundador_caudal', 'Fundador de Caudal', null, '2026-01-01');
await titulo('prueba', 'invitado_caudal', 'Donador de prueba', new Date(Date.now() + 5 * 864e5).toISOString());
await q(`update perfiles set fecha_nacimiento = date '1990-01-01', perfil_publico = true where id <> $1`, [personas.nino]);
await q(`update perfiles set fecha_nacimiento = (now() - interval '12 years')::date where id = $1`, [personas.nino]);

await db.exec(sql('donadores_beneficios.sql'));
await db.exec(sql('donadores_beneficios.sql'));

// ---- número de donador
console.log('Número de donador');
comprobar('los donadores que ya existían reciben número por la fecha de su título',
  (await numeroDe('viejo2')) === 1 && (await numeroDe('viejo1')) === 2,
  `${await numeroDe('viejo2')} ${await numeroDe('viejo1')}`);
comprobar('los fundadores no llevan número', (await numeroDe('funda')) === null);
comprobar('el pase de prueba no da número', (await numeroDe('prueba')) === null);
comprobar('quien no dona no tiene número', (await numeroDe('normal')) === null);

await titulo('nuevo', 'donador_caudal', 'Donador de Caudal');
comprobar('un donador nuevo recibe el siguiente número al darle el título', (await numeroDe('nuevo')) === 3,
  String(await numeroDe('nuevo')));
await titulo('nuevo', 'donador_caudal', 'Donador de Caudal', new Date(Date.now() + 864e5).toISOString());
comprobar('volver a darle el título no le cambia el número', (await numeroDe('nuevo')) === 3);

await db.exec(sql('donadores_beneficios.sql'));
comprobar('volver a pegar el archivo no cambia ningún número',
  (await numeroDe('viejo2')) === 1 && (await numeroDe('viejo1')) === 2 && (await numeroDe('nuevo')) === 3);
comprobar('los números son únicos',
  (await uno(`select count(*) = count(distinct numero) from numeros_donador`)) === true);

// viejo1 deja de ser donador: conserva su número y la insignia vuelve igual si vuelve a donar
await q(`update titulos_especiales set vence = now() - interval '1 day' where user_id = $1`, [personas.viejo1]);
await titulo('otro', 'donador_caudal', 'Donador de Caudal');
comprobar('quien deja de donar conserva su número (no se le da a otro)',
  (await numeroDe('viejo1')) === 2 && (await numeroDe('otro')) === 4, `${await numeroDe('otro')}`);

// una cuenta borrada: su número no se vuelve a repartir
await q(`delete from auth.users where id = $1`, [personas.otro]);
await nuevaPersona('tardio');
await titulo('tardio', 'donador_caudal', 'Donador de Caudal');
comprobar('el número de una cuenta borrada no se reutiliza', (await numeroDe('tardio')) === 5,
  String(await numeroDe('tardio')));

await como('normal');
let d = await uno(`select distintivos_donador($1::text[])`, [['viejo2', 'viejo1', 'funda', 'prueba', 'normal', 'nadie']]);
const por = Object.fromEntries(d.map((x) => [x.usuario, x]));
comprobar('la insignia de un donador trae su número', por.viejo2?.tipo === 'donador' && por.viejo2?.numero === 1,
  JSON.stringify(por.viejo2));
comprobar('el fundador sale como fundador y sin número', por.funda?.tipo === 'fundador' && por.funda?.numero === null);
comprobar('la insignia no se ve mientras no tenga beneficios', !('viejo1' in por), JSON.stringify(por.viejo1));
comprobar('ni la prueba ni quien no dona tienen insignia', !por.prueba && !('normal' in por) && !('nadie' in por));
d = await uno(`select distintivos_donador(null, $1::uuid[])`, [[personas.viejo2]]);
comprobar('también se puede pedir por id', d.length === 1 && d[0].usuario === 'viejo2' && d[0].numero === 1);
await falla('nadie lee la tabla de números directamente', () => q(`select * from numeros_donador`), /permission denied/);
await falla('nadie se asigna un número a mano', () => q(`select asignar_numero_donador($1)`, [personas.normal]),
  /permission denied/);
await falla('nadie toca la secuencia', () => q(`select nextval('numeros_donador_seq')`), /permission denied/);
await anonimo();
await falla('sin sesión no se piden distintivos', () => q(`select distintivos_donador(array['viejo2'])`),
  /permission denied/);

// ---- fuentes
console.log('Fuentes');
await como('viejo2');
await q(`update perfiles set fuente_perfil = 'Pacifico' where id = auth.uid()`);
comprobar('el donador elige una fuente de la lista', (await fila('viejo2')).fuente_perfil === 'pacifico');
await q(`update perfiles set fuente_perfil = 'comic-sans' where id = auth.uid()`);
comprobar('una fuente fuera de la lista se descarta (se queda la de antes)', (await fila('viejo2')).fuente_perfil === 'pacifico');
await como('prueba');
await q(`update perfiles set fuente_perfil = 'monoton' where id = auth.uid()`);
comprobar('con un pase de prueba también se puede', (await fila('prueba')).fuente_perfil === 'monoton');
await como('normal');
await q(`update perfiles set fuente_perfil = 'pixel' where id = auth.uid()`);
comprobar('sin beneficios no se escribe', (await fila('normal')).fuente_perfil === 'predeterminada');
await admin();
await falla('la base no acepta una fuente fuera de la lista ni saltándose el trigger', async () => {
  await db.exec(`alter table perfiles disable trigger perfil_beneficios_validar`);
  try { await q(`update perfiles set fuente_perfil = 'arial' where id = $1`, [personas.viejo2]); }
  finally { await db.exec(`alter table perfiles enable trigger perfil_beneficios_validar`); }
}, /perfil_beneficios_forma/);
await como('normal');
d = await uno(`select distintivos_donador($1::text[])`, [['viejo2', 'prueba']]);
comprobar('la fuente sale en los distintivos (también la de la prueba)',
  d.find((x) => x.usuario === 'viejo2')?.fuente === 'pacifico' && d.find((x) => x.usuario === 'prueba')?.fuente === 'monoton'
  && d.find((x) => x.usuario === 'prueba')?.tipo === null, JSON.stringify(d));

// ---- fondo animado
console.log('Fondo animado');
await como('viejo2');
await q(`update perfiles set fondo_animado = 'aurora' where id = auth.uid()`);
comprobar('el donador elige un fondo hecho por la app', (await fila('viejo2')).fondo_animado === 'aurora');
await q(`update perfiles set fondo_animado = 'fuego-raro' where id = auth.uid()`);
comprobar('un fondo fuera de la lista se descarta', (await fila('viejo2')).fondo_animado === 'aurora');
await q(`update perfiles set fondo_animado = 'propio' where id = auth.uid()`);
comprobar('«propio» sin archivo vuelve a «ninguno»', (await fila('viejo2')).fondo_animado === 'ninguno');
await q(`update perfiles set fondo_animado = 'propio', fondo_animado_url = 'otra/cosa.gif' where id = auth.uid()`);
comprobar('una ruta de archivo ajena no se acepta', (await fila('viejo2')).fondo_animado_url === null);
await q(`update perfiles set fondo_animado = 'propio', fondo_animado_url = $1, fondo_animado_cambio = '2000-01-01'
         where id = auth.uid()`, [personas.viejo2 + '/fondo_animado.gif']);
let f = await fila('viejo2');
comprobar('con su archivo, el fondo propio queda guardado', f.fondo_animado === 'propio' && f.fondo_animado_url.endsWith('/fondo_animado.gif'));
comprobar('la hora del cambio la pone el servidor', f.fondo_animado_cambio && new Date(f.fondo_animado_cambio).getFullYear() >= 2026);
await como('normal');
await q(`update perfiles set fondo_animado = 'aurora' where id = auth.uid()`);
comprobar('sin beneficios no se guarda un fondo', (await fila('normal')).fondo_animado === 'ninguno');

// el almacén: solo con beneficios se sube «fondo_animado.*»
await como('normal');
await falla('sin beneficios no se sube un fondo animado al almacén', () => q(
  `insert into storage.objects (bucket_id, name) values ('avatares', $1)`, [personas.normal + '/fondo_animado.gif']),
/row-level security/);
await q(`insert into storage.objects (bucket_id, name) values ('avatares', $1)`, [personas.normal + '/avatar.jpg']);
comprobar('la política nueva no estorba a la foto de siempre', true);
await como('viejo2');
await q(`insert into storage.objects (bucket_id, name) values ('avatares', $1)`, [personas.viejo2 + '/fondo_animado.gif']);
comprobar('el donador sí lo sube a su carpeta', true);
await falla('nadie sube a la carpeta de otro', () => q(
  `insert into storage.objects (bucket_id, name) values ('avatares', $1)`, [personas.viejo1 + '/fondo_animado.gif']),
/row-level security/);

// quién lo ve
await como('normal');
let v = await uno(`select fondo_perfil_donador('viejo2')`);
comprobar('quien visita un perfil público ve el fondo propio', v?.fondo === 'propio' && v.url.endsWith('.gif'), JSON.stringify(v));
await como('viejo2');
await q(`update perfiles set perfil_publico = false where id = auth.uid()`);
await como('normal');
comprobar('en un perfil privado, quien no es amigo no lo ve', (await uno(`select fondo_perfil_donador('viejo2')`)) === null);
await como('viejo2');
await q(`update perfiles set perfil_publico = true where id = auth.uid()`);
await q(`select bloquear($1)`, [personas.normal]);
await como('normal');
comprobar('con bloqueo no se ve', (await uno(`select fondo_perfil_donador('viejo2')`)) === null);
await como('viejo2');
await q(`select desbloquear($1)`, [personas.normal]);
comprobar('al desbloquear se vuelve a ver', true);
// un fondo de la app
await como('funda');
await q(`update perfiles set fondo_animado = 'estrellas' where id = auth.uid()`);
await como('normal');
v = await uno(`select fondo_perfil_donador('funda')`);
comprobar('un fondo de la app llega sin archivo', v?.fondo === 'estrellas' && v.url === null, JSON.stringify(v));
// viejo1 sin beneficios: lo guardado se conserva pero no se ve
await admin();
await q(`update titulos_especiales set vence = null where user_id = $1`, [personas.viejo1]);
await como('viejo1');
await q(`update perfiles set fondo_animado = 'ondas', fuente_perfil = 'vibes' where id = auth.uid()`);
await admin();
await q(`update titulos_especiales set vence = now() - interval '1 day' where user_id = $1`, [personas.viejo1]);
await como('viejo1');
await q(`update perfiles set fondo_animado = 'notas', bio = 'hola' where id = auth.uid()`);
f = await fila('viejo1');
comprobar('sin beneficios se conserva lo guardado aunque se toque el perfil', f.fondo_animado === 'ondas' && f.fuente_perfil === 'vibes');
await como('normal');
comprobar('y no se ve', (await uno(`select fondo_perfil_donador('viejo1')`)) === null);
d = await uno(`select distintivos_donador(array['viejo1'])`);
comprobar('ni su fuente', d.length === 0, JSON.stringify(d));
await como('viejo1');
const mio = await uno(`select mis_beneficios_donador()`);
comprobar('la persona sí ve lo que tiene guardado y su número reservado',
  mio.numero === 2 && mio.fondo === 'ondas' && mio.fuente === 'vibes' && mio.tipo === null, JSON.stringify(mio));

// ---- reportes
console.log('Reportes del fondo propio');
await como('viejo2');
await falla('nadie reporta su propio fondo', () => q(`select reportar_fondo_perfil('viejo2', 'x')`), /propio/);
await como('normal');
await falla('no se reporta un fondo hecho por la app', () => q(`select reportar_fondo_perfil('funda', 'x')`), /no tiene un fondo propio/);
for (const u of ['r1', 'r2']) { await como(u); await q(`select reportar_fondo_perfil('viejo2', 'feo')`); }
await como('r2');
await q(`select reportar_fondo_perfil('viejo2', 'otra vez')`);
await como('normal');
comprobar('con 2 reportes (aunque uno repita) sigue a la vista', (await uno(`select fondo_perfil_donador('viejo2')`)) !== null);
await como('r3');
await q(`select reportar_fondo_perfil('viejo2', 'feo')`);
await como('normal');
comprobar('con 3 personas distintas se oculta', (await uno(`select fondo_perfil_donador('viejo2')`)) === null);
await como('viejo2');
comprobar('el dueño lo sigue viendo y sabe que está oculto',
  (await uno(`select fondo_perfil_donador('viejo2')`))?.fondo === 'propio'
  && (await uno(`select mis_beneficios_donador()`)).oculto === true);
await como('normal');
await falla('quien no es del equipo no ve los reportes', () => q(`select fondos_reportados()`), /equipo/);
await falla('ni revisa', () => q(`select revisar_fondo_perfil('viejo2', true)`), /equipo/);
await como('funda');
const lista = await uno(`select fondos_reportados()`);
comprobar('el equipo ve el fondo reportado', lista.length === 1 && lista[0].usuario === 'viejo2' && lista[0].reportes === 3,
  JSON.stringify(lista));
await q(`select revisar_fondo_perfil('viejo2', true)`);
await como('normal');
comprobar('aprobado, vuelve a verse', (await uno(`select fondo_perfil_donador('viejo2')`))?.fondo === 'propio');
comprobar('y ese mismo archivo ya no se puede volver a reportar',
  /ya fue revisado/.test(await uno(`select reportar_fondo_perfil('viejo2', 'feo')`)));
// rechazo: aunque la persona ya no tenga beneficios, se quita
await como('viejo2');
await q(`update perfiles set fondo_animado_cambio = now() where id = auth.uid()`); // sube otro archivo
for (const u of ['r1', 'r2', 'r3']) { await como(u); await q(`select reportar_fondo_perfil('viejo2', 'feo')`); }
await admin();
await q(`update titulos_especiales set vence = now() - interval '1 day' where user_id = $1`, [personas.viejo2]);
await como('funda');
await q(`select revisar_fondo_perfil('viejo2', false)`);
f = await fila('viejo2');
comprobar('rechazado, el fondo propio se quita (aunque ya no tenga beneficios)',
  f.fondo_animado === 'ninguno' && f.fondo_animado_url === null, JSON.stringify(f));
comprobar('y los reportes se borran', (await uno(`select fondos_reportados()`)).length === 0);
await admin();
await q(`update titulos_especiales set vence = null where user_id = $1`, [personas.viejo2]);

// ---- permisos de las ayudas
console.log('Permisos');
await como('normal');
for (const fn of [`insignia_donador_de('${personas.viejo2}')`, `fondo_propio_oculto('${personas.viejo2}')`,
  `fondo_puedo_ver('${personas.viejo2}')`]) {
  await falla(`la ayuda interna ${fn.split('(')[0]} no se llama desde la app`, () => q(`select ${fn}`), /permission denied/);
}
await falla('nadie lee los reportes directamente', () => q(`select * from fondo_reportes`), /permission denied/);
await anonimo();
await falla('sin sesión no se ve ningún fondo', () => q(`select fondo_perfil_donador('funda')`), /permission denied/);

// ---- repetibilidad con datos
console.log('Repetibilidad con datos');
await admin();
const antes = JSON.stringify(await q(`select user_id, numero from numeros_donador order by numero`));
await db.exec(sql('donadores_beneficios.sql'));
await db.exec(sql('premium.sql'));
await db.exec(sql('donadores_extra.sql'));
comprobar('al pegar todo de nuevo, los números siguen iguales',
  JSON.stringify(await q(`select user_id, numero from numeros_donador order by numero`)) === antes);
comprobar('y las elecciones también', (await fila('viejo2')).fuente_perfil === 'pacifico'
  && (await fila('funda')).fondo_animado === 'estrellas');
await como('funda');
await q(`update perfiles set fuente_perfil = 'pixel' where id = auth.uid()`);
comprobar('después de volver a pegar premium.sql la fuente se sigue guardando', (await fila('funda')).fuente_perfil === 'pixel');

console.log(`\n${ok} comprobaciones pasan, ${mal} fallan.`);
if (mal) { console.log('Fallos: ' + fallos.join(' | ')); process.exit(1); }
