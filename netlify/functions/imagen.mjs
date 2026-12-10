// Carátulas y fotos para la versión web de Caudal, servidas desde el propio sitio.
//
// La app web dibuja con CanvasKit, que baja cada imagen con fetch: si el sitio de
// la imagen no manda CORS, contesta 429 a esa conexión (las fotos de Google lo
// hacen) o es http:// en una página https, la imagen no sale. Esta función la
// pide sin web delante y la devuelve con caché de una semana en el CDN.
//
//   GET /api/imagen?u=<dirección https de la imagen>
//
// Solo imágenes (image/*, hasta 8 MB), solo de los sitios de música que usa
// Caudal (o una carátula de un nodo de Audius), nunca IPs ni la red interna.

const PERMITIDOS = [
  'ytimg.com', 'ggpht.com', 'googleusercontent.com', 'scdn.co', 'spotifycdn.com', 'sndcdn.com',
  'supabase.co', 'coverartarchive.org', 'archive.org', 'mzstatic.com', 'dzcdn.net', 'audius.co',
  'tenor.com', 'giphy.com', 'gravatar.com', 'lastfm.freetls.fastly.net', 'fastly.net',
];
const AUDIUS = /^\/content\/[A-Za-z0-9]+\/(150x150|480x480|1000x1000)\.jpg$/;
const MAXIMO = 8 * 1024 * 1024;
const AGENTE = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36';

/** ¿Se puede pedir esa dirección? */
export function permitida(texto) {
  let u;
  try {
    u = new URL(texto);
  } catch {
    return false;
  }
  if (u.protocol !== 'https:' && u.protocol !== 'http:') return false;
  if (u.username || u.password || (u.port && u.port !== '443' && u.port !== '80')) return false;
  const h = u.hostname.toLowerCase();
  // nada de IPs (ni la de los metadatos de la nube) ni nombres internos
  if (/^[\d.]+$/.test(h) || h.includes(':') || h === 'localhost' || !h.includes('.') || h.endsWith('.internal') ||
      h.endsWith('.local')) return false;
  if (PERMITIDOS.some((d) => h === d || h.endsWith(`.${d}`))) return true;
  return AUDIUS.test(u.pathname);
}

export default async (req) => {
  if (req.method !== 'GET' && req.method !== 'HEAD') return new Response('Solo GET', { status: 405 });
  const texto = new URL(req.url).searchParams.get('u') || '';
  if (!permitida(texto)) return new Response('Imagen no permitida', { status: 400 });
  const destino = texto.replace(/^http:\/\//, 'https://');
  let r;
  try {
    r = await fetch(destino, {
      headers: { 'user-agent': AGENTE, accept: 'image/avif,image/webp,image/*,*/*;q=0.8' },
      redirect: 'follow',
      signal: AbortSignal.timeout(8000),
    });
  } catch (e) {
    return new Response(`No se pudo bajar: ${e}`, { status: 502, headers: { 'cache-control': 'no-store' } });
  }
  const tipo = (r.headers.get('content-type') || '').toLowerCase();
  if (!r.ok) {
    // 404 sí se guarda un rato (no va a aparecer); lo demás puede ser pasajero
    return new Response(`El sitio contestó ${r.status}`, {
      status: r.status === 404 ? 404 : 502,
      headers: { 'cache-control': r.status === 404 ? 'public, max-age=3600' : 'no-store' },
    });
  }
  if (!tipo.startsWith('image/')) return new Response('No es una imagen', { status: 415, headers: { 'cache-control': 'no-store' } });
  const largo = Number(r.headers.get('content-length') || 0);
  if (largo > MAXIMO) return new Response('Imagen demasiado grande', { status: 413 });
  const cuerpo = await r.arrayBuffer();
  if (cuerpo.byteLength > MAXIMO) return new Response('Imagen demasiado grande', { status: 413 });
  return new Response(req.method === 'HEAD' ? null : cuerpo, {
    status: 200,
    headers: {
      'content-type': tipo,
      'cache-control': 'public, max-age=86400',
      'netlify-cdn-cache-control': 'public, max-age=604800, durable',
      'x-content-type-options': 'nosniff',
    },
  });
};

export const config = { path: '/api/imagen' };
