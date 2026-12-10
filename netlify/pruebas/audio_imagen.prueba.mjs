// Pruebas de /api/audio y /api/imagen sin red: node netlify/pruebas/audio_imagen.prueba.mjs
import assert from 'node:assert/strict';

const audio = await import('../functions/audio.mjs');
const imagen = await import('../functions/imagen.mjs');

let fallos = 0;
const ok = (c, m) => { if (!c) { fallos++; console.log('  FALLA:', m); } else console.log('  ok:', m); };
const req = (h) => new Request('https://caudal-musica.netlify.app/api/audio?v=dQw4w9WgXcQ', { headers: h });

// --- rangos: lo que pide <audio> (Chrome: bytes=0-, Safari: bytes=0-1, saltos al buscar)
const L = 3_000_000;
ok(JSON.stringify(audio.rango('bytes=0-1', L)) === '[0,1]', 'Safari pide 2 bytes');
ok(JSON.stringify(audio.rango('bytes=0-', L)) === JSON.stringify([0, audio.TROZO - 1]), 'bytes=0- se corta en un trozo');
ok(JSON.stringify(audio.rango(null, L)) === JSON.stringify([0, audio.TROZO - 1]), 'sin Range: el primer trozo');
ok(JSON.stringify(audio.rango('bytes=2999000-', L)) === '[2999000,2999999]', 'el final no se pasa del largo');
ok(JSON.stringify(audio.rango('bytes=-500', L)) === '[2999500,2999999]', 'los últimos N bytes');
ok(audio.rango('bytes=3000000-', L) === null, 'fuera del archivo: 416');
ok(audio.rango('bytes=5-2', L) === null, 'rango al revés: 416');
ok(audio.rango('items=0-1', L) === null, 'unidad desconocida: 416');
ok(JSON.stringify(audio.rango('bytes=100-199', L)) === '[100,199]', 'un rango exacto se respeta');

// --- quién puede usarlo
ok(audio.permitido(req({ 'sec-fetch-site': 'same-origin' })), 'la propia web (same-origin)');
ok(audio.permitido(req({ referer: 'https://caudal-musica.netlify.app/app/' })), 'Referer de Caudal');
ok(audio.permitido(req({ referer: 'https://deploy-preview-3--caudal-musica.netlify.app/app/' })), 'vista previa de Netlify');
ok(!audio.permitido(req({ referer: 'https://otra-web.com/', 'sec-fetch-site': 'cross-site' })), 'otra web: no');
ok(!audio.permitido(req({ 'sec-fetch-site': 'cross-site' })), 'navegador de otra web sin Referer: no');
ok(audio.permitido(req({})), 'sin cabeceras de navegador (curl, pruebas): sí');

// --- qué pista se elige
const datos = { streamingData: { adaptiveFormats: [
  { itag: 251, url: 'https://x/251?expire=1', mimeType: 'audio/webm; codecs="opus"', bitrate: 140000, contentLength: '3000' },
  { itag: 250, url: 'https://x/250', mimeType: 'audio/webm; codecs="opus"', bitrate: 70000, contentLength: '2000' },
  { itag: 140, url: 'https://x/140', mimeType: 'audio/mp4; codecs="mp4a.40.2"', bitrate: 130000, contentLength: '3100' },
  { itag: 140, url: 'https://x/140drc', mimeType: 'audio/mp4; codecs="mp4a.40.2"', bitrate: 131000, contentLength: '3100', isDrc: true },
  { itag: 141, url: 'https://x/doblada', mimeType: 'audio/mp4; codecs="mp4a.40.2"', bitrate: 256000, contentLength: '9', audioTrack: { audioIsDefault: false } },
  { itag: 137, url: 'https://x/video', mimeType: 'video/mp4; codecs="avc1"', bitrate: 4000000, contentLength: '99' },
] } };
ok(audio.elegirPista(datos, 'opus')?.itag === 251, 'opus: la de más calidad');
ok(audio.elegirPista(datos, 'aac')?.url === 'https://x/140', 'aac: la m4a normal (ni DRC ni doblada)');
ok(audio.elegirPista(datos, 'aac')?.mime === 'audio/mp4', 'tipo sin codecs');
ok(audio.elegirPista({ streamingData: { adaptiveFormats: [datos.streamingData.adaptiveFormats[5]] } }, 'aac') === null, 'sin pista de sonido: null');
ok(audio.elegirPista({}, 'aac') === null, 'sin streamingData: null');

// --- caducidad del enlace
const ahora = Date.UTC(2026, 11, 9);
const exp = (s) => `https://r1.googlevideo.com/videoplayback?expire=${s}&ip=1.2.3.4`;
ok(audio.caducidad(exp(ahora / 1000 + 6 * 3600), ahora) === ahora + 5 * 3600e3, 'como mucho 5 h');
ok(audio.caducidad(exp(ahora / 1000 + 3600), ahora) === ahora + 50 * 60e3, '10 min antes de que caduque');
ok(audio.caducidad('https://x/sin-expire', ahora) === ahora + 3600e3, 'sin expire: 1 h');

// --- el manejador sin red: ids malos y webs ajenas no llegan a YouTube
const r1 = await audio.default(new Request('https://x.test/api/audio?v=../../etc'));
ok(r1.status === 400, 'id no válido: 400');
const r2 = await audio.default(new Request('https://x.test/api/audio?v=dQw4w9WgXcQ', { headers: { referer: 'https://mala.com/', 'sec-fetch-site': 'cross-site' } }));
ok(r2.status === 403, 'otra web: 403');
const r3 = await audio.default(new Request('https://x.test/api/audio?v=dQw4w9WgXcQ', { method: 'POST' }));
ok(r3.status === 405, 'POST: 405');

// --- /api/imagen: qué deja pedir
for (const u of [
  'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg',
  'https://yt3.googleusercontent.com/abc=w300-h300-l90-rj',
  'https://lh3.googleusercontent.com/abc=w120',
  'https://yt3.ggpht.com/abc',
  'https://i.scdn.co/image/ab67616d0000b273',
  'https://i1.sndcdn.com/artworks-x-t500x500.jpg',
  'https://nztirmwqykbxadidpzzt.supabase.co/storage/v1/object/public/fotos/a.jpg',
  'https://v.monophonic.digital/content/baeaaaiqseb7msk/480x480.jpg',
  'http://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg',
]) ok(imagen.permitida(u), `deja ${u.slice(0, 60)}`);
for (const u of [
  'https://169.254.169.254/latest/meta-data',
  'http://127.0.0.1/content/abc/480x480.jpg',
  'https://localhost/x.jpg',
  'https://[::1]/x.jpg',
  'https://servidor.internal/content/abc/480x480.jpg',
  'https://cualquiera.com/foto.jpg',
  'https://cualquiera.com/content/abc/480x480.png',
  'file:///etc/passwd',
  'https://user:pass@i.ytimg.com/vi/x/hq.jpg',
  'https://i.ytimg.com:8443/vi/x/hq.jpg',
  'no es una url',
]) ok(!imagen.permitida(u), `no deja ${u.slice(0, 60)}`);
const r4 = await imagen.default(new Request('https://x.test/api/imagen?u=' + encodeURIComponent('https://169.254.169.254/')));
ok(r4.status === 400, 'imagen no permitida: 400 (sin pedirla)');

assert.equal(fallos, 0, `${fallos} pruebas fallaron`);
console.log('\nTodo bien.');
