// Pruebas de supabase/emisoras.sql (Emisora en vivo) sobre PGlite.
//
//   node supabase/pruebas/emisoras.prueba.mjs
//
// Carga lo que va antes (y lo que ya está aplicado en la base real) y ejecuta emisoras.sql DOS veces
// (se puede repetir sin romper).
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
  'seguidores.sql', 'emisoras.sql', 'emisoras.sql']) {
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
async function comoAdmin(fn) { const yo = quienSoy; await admin(); const r = await fn(); quienSoy = yo; await volver(); return r; }
const amigos = (x, y) => comoAdmin(() =>
  q(`insert into amistades (de, para, estado, respondido) values ($1, $2, 'aceptada', now())`, [personas[x], personas[y]]));
const iniciar = (t, a) => uno(`select emisora_iniciar($1, $2)`, [t, a]);
const entrar = (id) => uno(`select emisora_entrar($1)`, [id]);
const latido = (id, pista = null, n = 0) => uno(`select emisora_latido($1, $2, $3)`, [id, pista, n]);
const oyLatido = (id) => uno(`select emisora_oyente_latido($1)`, [id]);
const enVivo = async () => (await q(`select * from emisoras_en_vivo(30)`)).map((r) => r.usuario);
const avisos = async (u) => comoAdmin(async () =>
  (await q(`select * from emisoras_avisos_para($1)`, [personas[u]])).map((r) => r.usuario));
const envejecer = (id, seg) => comoAdmin(() =>
  q(`update emisoras set latido = now() - make_interval(secs => $2) where id = $1`, [id, seg]));

// dj: adulto público. ana: amiga de dj. beto: sigue a dj. caro: desconocida. nino: menor.
// mod: moderador de grupos. mus: moderador solo de revisión. bloq: bloqueado por dj.
for (const u of ['djmax', 'ana', 'beto', 'caro', 'mod', 'mus', 'bloq', 'priv']) await nuevaPersona(u);
await nuevaPersona('nino', menor);
await nuevaPersona('nina', menor);
await admin();
await q(`update perfiles set perfil_publico = false where usuario = 'priv'`);
await q(`insert into moderadores (user_id, modulos) values ($1, array['grupos']), ($2, array['revision'])`,
  [personas.mod, personas.mus]);
await amigos('djmax', 'ana');
await amigos('nino', 'nina');
await amigos('nino', 'djmax');
await como('beto');
await q(`select seguir('djmax')`);
await como('priv');
await q(`select seguir('djmax')`);
await como('djmax');
await q(`select bloquear($1)`, [personas.bloq]);

// ---------------------------------------------------------------- iniciar y alcance
await como('djmax');
let r = await iniciar('  Viernes   de salsa ', 'amigos');
comprobar('el DJ se pone en vivo', r.estado === 'ok' && r.alcance === 'amigos' && r.canal.length === 64
  && r.emisora.titulo === 'Viernes de salsa', JSON.stringify(r));
const e1 = r.emisora_id;
comprobar('título largo rechazado', (await iniciar('x'.repeat(61), 'todos')).estado === 'titulo_largo');
comprobar('alcance raro rechazado', (await iniciar('a', 'mundo')).estado === 'alcance_no_valido');
comprobar('sigue la misma emisora', (await uno(`select emisora_latido($1, null, 0)`, [e1])).viva === true);

// solo amigos: ana sí; beto (seguidor) no; caro no
await como('ana');
r = await entrar(e1);
comprobar('la amiga entra en «Solo amigos»', r.estado === 'ok' && r.soy_locutor === false && r.canal.length === 64
  && r.mi_nombre === 'Ana', JSON.stringify(r));
comprobar('la amiga la ve en la lista', JSON.stringify(await enVivo()) === '["djmax"]');
await como('beto');
comprobar('el seguidor no entra en «Solo amigos»', (await entrar(e1)).estado === 'no_disponible');
comprobar('el seguidor no la ve', (await enVivo()).length === 0);
comprobar('sin canal para quien no puede', (await entrar(e1)).canal === undefined);

// seguidores y amigos
await como('djmax');
r = await uno(`select emisora_ajustar($1, 'Salsa brava', 'seguidores')`, [e1]);
comprobar('ajustar título y alcance', r.estado === 'ok' && r.alcance === 'seguidores' && r.titulo === 'Salsa brava');
await como('beto');
r = await entrar(e1);
comprobar('el seguidor entra en «Seguidores y amigos»', r.estado === 'ok', JSON.stringify(r));
await como('caro');
comprobar('la desconocida no entra en «Seguidores y amigos»', (await entrar(e1)).estado === 'no_disponible');

// todos
await como('djmax');
await uno(`select emisora_ajustar($1, null, 'todos')`, [e1]);
await como('caro');
r = await entrar(e1);
comprobar('la desconocida entra en «Todos»', r.estado === 'ok' && r.puedo_cerrar === false);
comprobar('la desconocida la ve en la lista', JSON.stringify(await enVivo()) === '["djmax"]');
await como('nina');
r = await entrar(e1);
comprobar('una menor puede escuchar una emisora pública', r.estado === 'ok' && /^Oyente [0-9A-F]{4}$/.test(r.mi_nombre),
  JSON.stringify(r));
await como('priv');
r = await entrar(e1);
comprobar('un perfil privado sale como «Oyente» en el chat', /^Oyente /.test(r.mi_nombre), r.mi_nombre);

// bloqueos
await como('bloq');
comprobar('el bloqueado no entra', (await entrar(e1)).estado === 'no_disponible');
comprobar('el bloqueado no la ve', (await enVivo()).length === 0);
comprobar('el bloqueado no ve el anillo', (await uno(`select emisora_de('djmax')`)) === null);
await como('caro');
comprobar('el anillo para quien puede', (await uno(`select emisora_de('@DJMAX')`)).id === e1);

// sin sesión
await anonimo();
await falla('anon no entra', () => q(`select emisora_entrar($1)`, [e1]), /permission|denied/i);
await falla('anon no ve la lista', () => q(`select * from emisoras_en_vivo(5)`), /permission|denied/i);
await falla('anon no lee la tabla', () => q(`select * from emisoras`), /permission|denied/i);
await como('caro');
await falla('authenticated no lee la tabla', () => q(`select * from emisoras`), /permission|denied/i);
await falla('authenticated no lee los oyentes', () => q(`select * from emisoras_oyentes`), /permission|denied/i);

// ---------------------------------------------------------------- oyentes y moderación del locutor
await como('djmax');
let oy = await q(`select * from emisora_oyentes($1)`, [e1]);
comprobar('el locutor ve 5 oyentes', oy.length === 5, JSON.stringify(oy));
const fila = (n) => oy.find((x) => x.nombre === n);
comprobar('ve el nombre de su amiga', !!fila('Ana') && fila('Ana').usuario === 'ana');
comprobar('ve el nombre de una adulta pública', !!fila('Caro'));
comprobar('no ve el nombre de la menor ni del privado',
  oy.filter((x) => /^Oyente /.test(x.nombre) && x.usuario === '' && x.foto_url === '').length === 2, JSON.stringify(oy));
await como('caro');
comprobar('otro no ve la lista de oyentes', (await q(`select * from emisora_oyentes($1)`, [e1])).length === 0);
const claveCaro = (await entrar(e1)).clave;
comprobar('un oyente no modera', (await uno(`select emisora_moderar_oyente($1, $2, 'expulsar')`, [e1, claveCaro])).estado === 'no_existe');

await como('djmax');
r = await uno(`select emisora_moderar_oyente($1, $2, 'silenciar')`, [e1, claveCaro]);
comprobar('silenciar', r.estado === 'ok');
await como('caro');
r = await oyLatido(e1);
comprobar('la silenciada lo sabe y sigue escuchando', r.viva === true && r.silenciado === true);
comprobar('todos reciben la lista de silenciados', (r.silenciados || []).includes(claveCaro));
await como('djmax');
await uno(`select emisora_moderar_oyente($1, $2, 'quitar_silencio')`, [e1, claveCaro]);
r = await uno(`select emisora_moderar_oyente($1, $2, 'expulsar')`, [e1, claveCaro]);
comprobar('expulsar', r.estado === 'ok');
comprobar('clave inexistente', (await uno(`select emisora_moderar_oyente($1, 'zzz', 'expulsar')`, [e1])).estado === 'no_esta');
comprobar('acción rara', (await uno(`select emisora_moderar_oyente($1, 'zzz', 'borrar')`, [e1])).estado === 'accion_no_valida');
await como('caro');
r = await oyLatido(e1);
comprobar('la expulsada se entera en su latido', r.viva === false && r.expulsado === true);
comprobar('la expulsada no vuelve a entrar', (await entrar(e1)).estado === 'expulsado');
comprobar('la expulsada no la ve en la lista', (await enVivo()).length === 0);
await q(`select emisora_salir($1)`, [e1]);
comprobar('salir no borra la expulsión', (await entrar(e1)).estado === 'expulsado');
await como('ana');
await q(`select emisora_salir($1)`, [e1]);
await como('djmax');
oy = await q(`select * from emisora_oyentes($1)`, [e1]);
comprobar('quien sale ya no está en la lista', !oy.some((x) => x.usuario === 'ana') && !oy.some((x) => x.nombre === 'Caro'));

// ---------------------------------------------------------------- latido y lo que suena
await como('djmax');
r = await latido(e1, { titulo: 'Pedro Navaja', artista: 'Rubén Blades', video_id: 'dQw4w9WgXcQ',
  miniatura: 'https://i.ytimg.com/vi/x/hq.jpg', archivo: 'C:/musica/x.mp3' }, 7);
comprobar('latido del locutor', r.viva === true);
const fl = await q(`select * from emisoras_en_vivo(10)`);
comprobar('la lista trae lo que suena, sin rutas del aparato', fl[0].pista.titulo === 'Pedro Navaja'
  && fl[0].pista.archivo === undefined && fl[0].oyentes === 7 && fl[0].es_mia === true, JSON.stringify(fl[0]));
await como('ana');
comprobar('un oyente no manda el latido del locutor', (await latido(e1, null, 99)).viva === false);

// ---------------------------------------------------------------- orden de la lista
await como('caro');
const e2 = (await iniciar('Rock de la tarde', 'todos')).emisora_id;
await como('mod');
const e3 = (await iniciar('Lo que oigo', 'todos')).emisora_id;
await como('beto');
comprobar('primero la gente que sigues', JSON.stringify(await enVivo()) === '["djmax","mod","caro"]'
  || JSON.stringify(await enVivo()) === '["djmax","caro","mod"]', JSON.stringify(await enVivo()));
const l = await q(`select usuario, cercana from emisoras_en_vivo(10)`);
comprobar('la del que sigues marcada como cercana', l[0].usuario === 'djmax' && l[0].cercana === true && l[1].cercana === false);
await como('djmax');
comprobar('el DJ no ve la de la persona que expulsó? sí la ve (la expulsión es en SU emisora)',
  (await enVivo()).includes('caro'));

// ---------------------------------------------------------------- menores
await como('nino');
r = await iniciar('Mi radio', 'todos');
comprobar('el menor queda en «Solo amigos»', r.estado === 'ok' && r.alcance === 'amigos' && r.ajustado === true, JSON.stringify(r));
const eNino = r.emisora_id;
r = await uno(`select emisora_ajustar($1, null, 'todos')`, [eNino]);
comprobar('el menor no puede abrirla al público después', r.alcance === 'amigos' && r.ajustado === true);
await admin();
await q(`update emisoras set alcance = 'todos' where id = $1`, [eNino]);   // aunque se forzara en la base…
await como('caro');
comprobar('…la del menor no sale a desconocidos', (await entrar(eNino)).estado === 'no_disponible');
comprobar('…ni en la lista', !(await enVivo()).includes('nino'));
await como('beto');
comprobar('…ni al seguidor', (await entrar(eNino)).estado === 'no_disponible');
await como('nina');
comprobar('la amiga del menor sí entra', (await entrar(eNino)).estado === 'ok');
await como('mod');
comprobar('el moderador no entra en la del menor', (await entrar(eNino)).estado === 'no_disponible');
await como('djmax');
comprobar('el amigo adulto entra', (await entrar(eNino)).estado === 'ok');

// ---------------------------------------------------------------- avisos (servidor)
comprobar('avisos de beto: la del DJ que sigue (no la del menor)', JSON.stringify(await avisos('beto')) === '["djmax"]',
  JSON.stringify(await avisos('beto')));
comprobar('avisos de nina: su amigo menor', JSON.stringify(await avisos('nina')) === '["nino"]');
comprobar('avisos del DJ: su amigo menor (no la suya)', JSON.stringify(await avisos('djmax')) === '["nino"]');
comprobar('avisos de caro: nada (no sigue a nadie)', (await avisos('caro')).length === 0);
comprobar('avisos del bloqueado: nada', (await avisos('bloq')).length === 0);
await como('caro');
await q(`select seguir('mod')`);
comprobar('avisos de caro tras seguir a mod', JSON.stringify(await avisos('caro')) === '["mod"]');
comprobar('avisos_para no es de la app',
  (await comoAdmin(() => uno(`select has_function_privilege('authenticated', 'public.emisoras_avisos_para(uuid)', 'execute')`))) === false
  && (await comoAdmin(() => uno(`select has_function_privilege('anon', 'public.emisoras_avisos_para(uuid)', 'execute')`))) === false);
const forma = await comoAdmin(() => q(`select * from emisoras_avisos_para($1)`, [personas.beto]));
comprobar('forma de los avisos', JSON.stringify(Object.keys(forma[0]).sort())
  === JSON.stringify(['emisora_id', 'empezo', 'foto_url', 'nombre', 'titulo', 'usuario']), JSON.stringify(forma[0]));

// ---------------------------------------------------------------- moderación de Caudal
await como('mus');
comprobar('un moderador sin «grupos» no cierra', (await uno(`select emisora_cerrar_moderacion($1, 'x')`, [e2])).estado === 'sin_permiso');
await como('ana');
comprobar('cualquiera no cierra', (await uno(`select emisora_cerrar_moderacion($1, 'x')`, [e2])).estado === 'sin_permiso');
await como('mod');
r = await entrar(e2);
comprobar('el moderador ve el botón de cerrar en una pública', r.estado === 'ok' && r.puedo_cerrar === true);
comprobar('el moderador no cierra una de solo amigos', (await uno(`select emisora_cerrar_moderacion($1, '')`, [eNino])).estado === 'no_existe');
r = await uno(`select emisora_cerrar_moderacion($1, 'Contenido ofensivo')`, [e2]);
comprobar('el moderador cierra una pública', r.estado === 'cerrada');
await como('caro');
r = await latido(e2);
comprobar('el locutor se entera en su latido', r.viva === false && r.motivo === 'moderacion', JSON.stringify(r));
comprobar('no puede volver a ponerse en vivo enseguida', (await iniciar('Otra', 'todos')).estado === 'moderada');
await como('beto');
comprobar('ya no sale en la lista', !(await enVivo()).includes('caro'));

// ---------------------------------------------------------------- fin por inactividad
await envejecer(e3, 60);
await como('beto');
comprobar('a los 60 s sin latido sigue en el aire', (await enVivo()).includes('mod'));
await envejecer(e3, 120);
comprobar('a los 120 s sin latido ya no se ve', !(await enVivo()).includes('mod'));
comprobar('ni en el anillo', (await uno(`select emisora_de('mod')`)) === null);
comprobar('entrar dice terminada', (await entrar(e3)).estado === 'terminada');
comprobar('ni en avisos', !(await avisos('caro')).includes('mod'));
await como('mod');
r = await latido(e3);
comprobar('el latido tardío no la revive', r.viva === false && r.motivo === 'inactividad', JSON.stringify(r));
comprobar('quedó terminada por inactividad',
  (await comoAdmin(() => uno(`select motivo_fin from emisoras where id = $1`, [e3]))) === 'inactividad');
r = await iniciar('Vuelvo', 'todos');
comprobar('puede volver a ponerse en vivo', r.estado === 'ok');

// ---------------------------------------------------------------- una por persona y terminar
await como('djmax');
r = await iniciar('Segunda', 'amigos');
comprobar('empezar otra termina la anterior', r.estado === 'ok'
  && (await comoAdmin(() => uno(`select motivo_fin from emisoras where id = $1`, [e1]))) === 'nueva');
const e4 = r.emisora_id;
await como('ana');
await falla('nadie más la termina', async () => {
  await q(`select emisora_terminar($1)`, [e4]);
  if ((await comoAdmin(() => uno(`select termino from emisoras where id = $1`, [e4]))) === null) throw new Error('sigue');
}, /sigue/);
await como('djmax');
await q(`select emisora_terminar($1)`, [e4]);
await como('ana');
comprobar('terminada por el locutor', (await entrar(e4)).estado === 'terminada');
r = await oyLatido(e4);
comprobar('el oyente se entera', r.viva === false && r.motivo === 'locutor');

// ---------------------------------------------------------------- límite de emisoras por hora
await como('ana');
let ultimo = '';
for (let i = 0; i < 13; i++) ultimo = (await iniciar('Prueba ' + i, 'amigos')).estado;
comprobar('como mucho 12 por hora', ultimo === 'limite');

// ---------------------------------------------------------------- permisos e idempotencia
await admin();
for (const f of ['emisora_iniciar(text, text)', 'emisora_latido(uuid, jsonb, integer)', 'emisora_entrar(uuid)',
  'emisoras_en_vivo(integer)', 'emisora_de(text)', 'emisora_cerrar_moderacion(uuid, text)', 'emisora_oyentes(uuid)']) {
  comprobar('anon no llama ' + f, (await uno(`select has_function_privilege('anon', 'public.${f}', 'execute')`)) === false);
  comprobar('authenticated sí llama ' + f, (await uno(`select has_function_privilege('authenticated', 'public.${f}', 'execute')`)) === true);
}
for (const f of ['emisora_visible_para(public.emisoras, uuid)', 'emisoras_cerrar_inactivas()', 'emisora_amigos(uuid, uuid)']) {
  comprobar('ayuda interna cerrada: ' + f, (await uno(`select has_function_privilege('authenticated', 'public.${f}', 'execute')`)) === false);
}
const antes = await uno(`select count(*)::int from emisoras`);
await db.exec(sql('emisoras.sql'));
comprobar('ejecutarlo otra vez no borra nada', (await uno(`select count(*)::int from emisoras`)) === antes);
await q(`delete from auth.users where id = $1`, [personas.djmax]);
comprobar('al borrar una cuenta se van sus emisoras',
  Number(await uno(`select count(*) from emisoras where locutor = $1`, [personas.djmax])) === 0);

console.log(`\n${ok} bien, ${mal} mal`);
process.exit(mal ? 1 : 0);
