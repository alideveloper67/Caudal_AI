// El sonido de una canción de YouTube para el <audio> de la versión web de Caudal.
//
// Por qué existe: el reproductor incrustado de YouTube (un iframe) se pausa en
// cuanto el teléfono se bloquea o la pestaña pasa a segundo plano. Un <audio>
// normal sigue sonando y lleva sus controles a la pantalla de bloqueo. El
// navegador no puede pedirle a YouTube las pistas (no acepta peticiones de
// otras webs, y sus enlaces quedan atados a la conexión que los pidió), así
// que esta función hace lo mismo que el motor de la app (nucleo/innertube.dart:
// el cliente «VISIONOS», sin firma ni token) y reenvía la pista por trozos.
//
//   GET /api/audio?v=<id de 11>&f=opus|aac      (con Range: bytes=a-b, como pide <audio>)
//
// * Solo videos que YouTube deja reproducir sin cuenta: lo de pago, privado o
//   con edad no da pistas y se contesta 451 (la app vuelve al reproductor oficial).
// * Trozos de 1 MiB: cada llamada termina en poco tiempo (Netlify corta las
//   funciones largas) y el <audio> pide el siguiente solo.
// * Los enlaces de YouTube caducan y están atados a la IP que los pidió: si
//   YouTube contesta 403/404/410 se pide un enlace nuevo y se reintenta, sin que
//   el navegador lo note.

const AGENTE_VISION = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15';
const AGENTE_WEB = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36';
export const TROZO = 1024 * 1024;
const ID = /^[\w-]{11}$/;

// Lo que dura vivo el proceso (Netlify reutiliza la misma instancia un rato).
const enlaces = new Map(); // `${id}|${formato}` -> { url, mime, largo, hasta }
let visitante = null;
let visitanteDesde = 0;

/** ¿Lo pide la propia web de Caudal? (el <audio> manda Referer; las demás webs no deben usar esto) */
export function permitido(req) {
  const site = req.headers.get('sec-fetch-site');
  if (site === 'same-origin') return true;
  const ref = req.headers.get('referer') || req.headers.get('origin') || '';
  if (!ref) return site == null; // sin cabeceras de navegador (pruebas, curl): se deja
  try {
    const h = new URL(ref).hostname;
    return h === 'caudal-musica.netlify.app' || h.endsWith('--caudal-musica.netlify.app') ||
      h === 'localhost' || h === '127.0.0.1' || h.endsWith('.test');
  } catch {
    return false;
  }
}

/** "bytes=a-b" -> [a, b] dentro de [0, largo) y como mucho un trozo; null si no se puede servir. */
export function rango(cabecera, largo, trozo = TROZO) {
  let ini = 0;
  let fin = largo - 1;
  const m = /^bytes=(\d*)-(\d*)$/.exec((cabecera || '').trim());
  if (cabecera && !m) return null;
  if (m) {
    if (m[1] === '' && m[2] !== '') {
      // los últimos N bytes
      ini = Math.max(0, largo - Number(m[2]));
    } else {
      ini = Number(m[1] || 0);
      if (m[2] !== '') fin = Math.min(fin, Number(m[2]));
    }
  }
  if (ini >= largo || ini > fin) return null;
  fin = Math.min(fin, ini + trozo - 1);
  return [ini, fin];
}

/** La pista de sonido que toca: AAC (m4a, la que abre cualquier navegador) u Opus (mejor, Chrome/Firefox). */
export function elegirPista(datos, formato) {
  const lista = datos?.streamingData?.adaptiveFormats;
  if (!Array.isArray(lista)) return null;
  const drc = (f) => f.isDrc === true || String(f.xtags || '').includes('drc');
  const sonidos = lista.filter((f) =>
    typeof f.url === 'string' && String(f.mimeType || '').startsWith('audio/') && Number(f.contentLength) > 0 &&
    !(f.audioTrack && f.audioTrack.audioIsDefault === false));
  const normales = sonidos.filter((f) => !drc(f));
  const base = normales.length ? normales : sonidos;
  const de = (tipo) => base.filter((f) => f.mimeType.startsWith(tipo)).sort((a, b) => (b.bitrate || 0) - (a.bitrate || 0));
  const aac = de('audio/mp4');
  const opus = de('audio/webm');
  const f = formato === 'opus' ? (opus[0] || aac[0]) : (aac[0] || null);
  if (!f) return null;
  return { url: f.url, mime: f.mimeType.split(';')[0], largo: Number(f.contentLength), itag: f.itag };
}

/** Hasta cuándo vale el enlace (su parámetro expire), con 10 min de margen; como mucho 5 h. */
export function caducidad(url, ahora = Date.now()) {
  try {
    const e = Number(new URL(url).searchParams.get('expire')) * 1000;
    if (e > ahora) return Math.min(e - 10 * 60e3, ahora + 5 * 3600e3);
  } catch {}
  return ahora + 60 * 60e3;
}

async function pedirVisitante(nuevo) {
  if (!nuevo && visitante && Date.now() - visitanteDesde < 6 * 3600e3) return visitante;
  try {
    const r = await fetch('https://www.youtube.com/youtubei/v1/visitor_id?prettyPrint=false', {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'user-agent': AGENTE_WEB },
      body: JSON.stringify({ context: { client: { clientName: 'WEB', clientVersion: '2.20260708.05.00', hl: 'es' } } }),
      signal: AbortSignal.timeout(6000),
    });
    if (r.ok) {
      const j = await r.json();
      const vd = j?.responseContext?.visitorData;
      if (vd) {
        visitante = vd;
        visitanteDesde = Date.now();
      }
    }
  } catch {}
  return visitante;
}

class SinPistas extends Error {}

async function resolver(id, formato, nuevoVisitante = false) {
  const vd = await pedirVisitante(nuevoVisitante);
  const r = await fetch('https://www.youtube.com/youtubei/v1/player?prettyPrint=false', {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      'user-agent': AGENTE_VISION,
      'x-youtube-client-name': '101',
      'x-youtube-client-version': '1.02',
      origin: 'https://www.youtube.com',
      ...(vd ? { 'x-goog-visitor-id': vd } : {}),
    },
    body: JSON.stringify({
      context: {
        client: {
          clientName: 'VISIONOS', clientVersion: '1.02', deviceMake: 'Apple', deviceModel: 'RealityDevice17,1',
          userAgent: AGENTE_VISION, osName: 'visionOS', osVersion: '26.5.23O471', hl: 'es',
          ...(vd ? { visitorData: vd } : {}),
        },
      },
      videoId: id,
      contentCheckOk: true,
      racyCheckOk: true,
    }),
    signal: AbortSignal.timeout(8000),
  });
  if (!r.ok) throw new Error(`YouTube contestó ${r.status}`);
  const j = await r.json();
  const estado = j?.playabilityStatus?.status;
  if (estado !== 'OK') throw new SinPistas(`${estado}: ${j?.playabilityStatus?.reason || 'no disponible'}`);
  const p = elegirPista(j, formato);
  if (!p) throw new SinPistas('sin pista de sonido');
  const e = { ...p, hasta: caducidad(p.url) };
  if (enlaces.size > 200) enlaces.clear();
  enlaces.set(`${id}|${formato}`, e);
  return e;
}

async function enlace(id, formato, nuevo = false) {
  const g = enlaces.get(`${id}|${formato}`);
  if (!nuevo && g && g.hasta > Date.now()) return g;
  try {
    return await resolver(id, formato);
  } catch (e) {
    if (e instanceof SinPistas && /LOGIN|bot/i.test(e.message)) return resolver(id, formato, true);
    throw e;
  }
}

async function trozo(e, ini, fin) {
  // con &range= YouTube no frena la descarga (con la cabecera Range a veces sí)
  return fetch(`${e.url}&range=${ini}-${fin}`, {
    headers: { 'user-agent': AGENTE_VISION, accept: '*/*' },
    signal: AbortSignal.timeout(9000),
  });
}

export default async (req) => {
  if (req.method !== 'GET' && req.method !== 'HEAD') return new Response('Solo GET', { status: 405 });
  const u = new URL(req.url);
  const id = u.searchParams.get('v') || '';
  const formato = u.searchParams.get('f') === 'opus' ? 'opus' : 'aac';
  if (!ID.test(id)) return new Response('Video no válido', { status: 400 });
  if (!permitido(req)) return new Response('Solo para la web de Caudal', { status: 403 });
  const sinCache = { 'cache-control': 'no-store', 'x-content-type-options': 'nosniff' };
  let e;
  try {
    e = await enlace(id, formato);
  } catch (err) {
    const estado = err instanceof SinPistas ? 451 : 502;
    return new Response(String(err.message || err), { status: estado, headers: { ...sinCache, 'content-type': 'text/plain; charset=utf-8' } });
  }
  const r = rango(req.headers.get('range'), e.largo);
  if (!r) {
    return new Response(null, { status: 416, headers: { ...sinCache, 'content-range': `bytes */${e.largo}` } });
  }
  const [ini, fin] = r;
  const cabeceras = {
    ...sinCache,
    'content-type': e.mime,
    'accept-ranges': 'bytes',
    'content-range': `bytes ${ini}-${fin}/${e.largo}`,
    'content-length': String(fin - ini + 1),
  };
  if (req.method === 'HEAD') return new Response(null, { status: 206, headers: cabeceras });
  let res;
  for (let vuelta = 0; vuelta < 3; vuelta++) {
    try {
      res = await trozo(e, ini, fin);
    } catch {
      res = null;
    }
    if (res && (res.status === 200 || res.status === 206)) break;
    // caducó, o es de otra IP (Netlify cambia de máquina): enlace nuevo y otra vez
    const largo = e.largo;
    try {
      e = await enlace(id, formato, true);
    } catch (err) {
      const estado = err instanceof SinPistas ? 451 : 502;
      return new Response(String(err.message || err), { status: estado, headers: sinCache });
    }
    // otra pista (otro tamaño): lo ya bajado no casaría; el <audio> vuelve a empezar la petición
    if (e.largo !== largo) return new Response('La pista cambió', { status: 503, headers: sinCache });
    res = null;
  }
  if (!res) return new Response('YouTube no entregó el sonido', { status: 502, headers: sinCache });
  return new Response(res.body, { status: 206, headers: cabeceras });
};

export const config = { path: '/api/audio' };
