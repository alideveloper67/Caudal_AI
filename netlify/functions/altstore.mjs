// Fuente de AltStore de Caudal: con ella, AltStore (y SideStore) instalan Caudal en el iPhone y
// avisan y actualizan solos cuando sale una versión nueva.
//
//   GET /altstore.json  (también /api/altstore)
//
// Se arma en el momento con las releases del móvil de GitHub (etiquetas movil-vX.Y.Z) que traen su
// Caudal-X.Y.Z.ipa: no hay que tocar nada al publicar una versión. Las que no tienen .ipa no salen.

const REPO = 'alideveloper67/Caudal_AI';
const SITIO = 'https://caudal-musica.netlify.app';
const ICONO = `${SITIO}/icono.png`;

const DESCRIPCION =
  'Tu música sin anuncios: busca, escucha, descarga y comparte. Radio infinita, letras sincronizadas, ' +
  'ecualizador, transiciones DJ, «Escuchar juntos», grupos y despertador con tus canciones.';

/** La versión más nueva primero. */
const comparar = (a, b) => {
  const x = a.split('.').map(Number);
  const y = b.split('.').map(Number);
  for (let i = 0; i < Math.max(x.length, y.length); i++) {
    const d = (y[i] || 0) - (x[i] || 0);
    if (d) return d;
  }
  return 0;
};

/** Notas de la release sin marcas internas, cortas para la ficha de AltStore. */
const notas = (texto) =>
  String(texto || '')
    .replace(/^\[grande\]\s*/i, '')
    .replace(/sha256:[0-9a-f]{64}/gi, '')
    .trim()
    .slice(0, 1500) || 'Mejoras y arreglos.';

export const armarFuente = (releases) => {
  const versiones = [];
  for (const r of Array.isArray(releases) ? releases : []) {
    if (r.draft || r.prerelease) continue;
    const tag = String(r.tag_name || '');
    if (!tag.startsWith('movil-v')) continue;
    const ipa = (r.assets || []).find((a) => String(a.name || '').toLowerCase().endsWith('.ipa'));
    if (!ipa) continue;
    const version = tag.slice('movil-v'.length);
    versiones.push({
      version,
      date: String(r.published_at || r.created_at || '').slice(0, 10),
      localizedDescription: notas(r.body),
      downloadURL: ipa.browser_download_url,
      size: ipa.size || 0,
      minOSVersion: '16.0',
    });
  }
  versiones.sort((a, b) => comparar(a.version, b.version));
  return {
    name: 'Caudal',
    identifier: 'app.caudal.fuente',
    subtitle: 'Caudal para iPhone',
    description: 'La fuente oficial de Caudal: instala la app y recibe cada versión nueva.',
    iconURL: ICONO,
    website: SITIO,
    tintColor: '#22D3EE',
    apps: [
      {
        name: 'Caudal',
        bundleIdentifier: 'app.caudal.ios',
        developerName: 'Caudal',
        subtitle: 'Música sin anuncios',
        localizedDescription: DESCRIPCION,
        iconURL: ICONO,
        tintColor: '#22D3EE',
        category: 'entertainment',
        versions: versiones,
        // lo que la app pide (AltStore lo enseña antes de instalar)
        appPermissions: {
          entitlements: [],
          privacy: {
            NSMicrophoneUsageDescription:
              'Para «¿Qué suena?» y para grabar las notas de voz que mandas a tus grupos.',
            NSPhotoLibraryAddUsageDescription: 'Para guardar en tu galería los videos que descargues.',
            NSLocalNetworkUsageDescription: 'Para enviar tu música a las teles, Chromecast y altavoces de tu wifi.',
          },
        },
      },
    ],
    news: [],
  };
};

export default async () => {
  try {
    const r = await fetch(`https://api.github.com/repos/${REPO}/releases?per_page=40`, {
      headers: { 'user-agent': 'Caudal', accept: 'application/vnd.github+json' },
    });
    if (!r.ok) return new Response(`GitHub respondió ${r.status}`, { status: 502 });
    const fuente = armarFuente(await r.json());
    return new Response(JSON.stringify(fuente, null, 2), {
      headers: {
        'content-type': 'application/json; charset=utf-8',
        'access-control-allow-origin': '*',
        // AltStore la consulta a menudo: 10 minutos en la CDN bastan
        'cache-control': 'public, max-age=600',
      },
    });
  } catch (e) {
    return new Response(String(e), { status: 502 });
  }
};

export const config = { path: ['/altstore.json', '/api/altstore'] };
