/// Género de una canción deducido de los datos que ya trae (artista, título, álbum), sin
/// llamadas a internet. Misma lista que Caudal Escritorio (escritorio/descargador/generos.py).
library;

import 'huella_acustica.dart' show plano;

const generos = <String, List<String>>{
  'cumbia': ['cumbia', 'chicha', 'grupo 5', 'corazon serrano', 'agua marina', 'armonia 10', 'chacalon',
    'juaneco', 'papillon', 'pintura roja', 'grupo aliado', 'los angeles azules', 'sonora dinamita',
    'la sonora', 'amar azul', 'alma serrana', 'hermanos yaipen', 'tropicalisimo apache', 'los mirlos',
    'bareto', 'los palmeras', 'damas gratis', 'kumbia kings', 'selena', 'marisol', 'armonia'],
  'salsa': ['salsa', 'marc anthony', 'celia cruz', 'willie colon', 'hector lavoe', 'gran combo', 'grupo niche',
    'victor manuelle', "oscar d'leon", 'ruben blades', 'fania', 'la india', 'tito puente',
    'eddie palmieri', 'son cubano', 'buena vista'],
  'bachata': ['bachata', 'romeo santos', 'aventura', 'prince royce', 'grupo extra', 'juan luis guerra',
    'merengue', 'elvis crespo', 'olga tanon', 'toby love', 'zacarias ferreira', 'anthony santos'],
  'urbano': ['reggaeton', 'reguet', 'perreo', 'bad bunny', 'karol g', 'daddy yankee', 'feid', 'j balvin',
    'ozuna', 'anuel', 'maluma', 'rauw alejandro', 'myke towers', 'wisin', 'yandel', 'don omar',
    'nicky jam', 'farruko', 'sech', 'arcangel', 'de la ghetto', 'becky g', 'jhay cortez',
    'eladio carrion', 'tito el bambino', 'zion', 'lunay', 'bryant myers', 'nio garcia'],
  'hiphop': ['rap', 'hip hop', 'hip-hop', 'trap', 'drill', 'eminem', 'kendrick', 'drake', 'travis scott',
    '21 savage', 'snoop', 'tupac', '2pac', '50 cent', 'kanye', 'j cole', 'jay-z', 'jay z',
    'post malone', 'migos', 'cardi b', 'nicki minaj', 'bizarrap', 'duki', 'paulo londra',
    'trueno', 'nicki nicole', 'cazzu', 'khea', 'residente', 'calle 13'],
  'rock': ['rock', 'metal', 'punk', 'grunge', 'alternativ', 'soda stereo', 'cerati', 'metallica', 'queen',
    'nirvana', 'ac/dc', 'acdc', 'guns n', 'led zeppelin', 'pink floyd', 'linkin park', 'green day',
    'foo fighters', 'heroes del silencio', 'enanitos verdes', 'caifanes', 'la renga', 'beatles',
    'rolling stones', 'red hot', 'radiohead', 'pearl jam', 'bon jovi', 'iron maiden', 'megadeth',
    'slipknot', 'system of a down', 'my chemical', 'oasis', 'the killers', 'arctic monkeys',
    'sepultura', 'mago de oz', 'hombres g', 'los prisioneros', 'charly garcia', 'fito paez',
    'los fabulosos', 'pappo', 'rata blanca', 'la ley', 'mana', 'cafe tacvba', 'molotov', 'libido',
    'mar de copas', 'pedro suarez vertiz', 'kiss', 'scorpions', 'black sabbath', 'deep purple',
    'evanescence', 'paramore', 'avril'],
  'pop': ['pop', 'taylor swift', 'dua lipa', 'ed sheeran', 'shakira', 'ariana grande', 'justin bieber',
    'billie eilish', 'the weeknd', 'coldplay', 'imagine dragons', 'harry styles', 'bruno mars',
    'adele', 'katy perry', 'maroon 5', 'olivia rodrigo', 'lady gaga', 'rihanna', 'beyonce',
    'selena gomez', 'miley cyrus', 'sabrina carpenter', 'camila cabello', 'shawn mendes',
    'one direction', 'demi lovato', 'lana del rey', 'doja cat', 'sam smith', 'lewis capaldi',
    'rosalia', 'aitana', 'tini', 'morat', 'sebastian yatra', 'camilo', 'reik', 'cnco',
    'jesse & joy', 'natalia lafourcade', 'pablo alboran', 'david bisbal', 'enrique iglesias',
    'ricky martin', 'thalia', 'paulina rubio', 'belinda', 'rbd'],
  'balada': ['balada', 'luis miguel', 'ricardo arjona', 'juan gabriel', 'franco de vita', 'sin bandera',
    'chayanne', 'alejandro sanz', 'manzanero', 'jose jose', 'jose luis perales', 'camilo sesto',
    'ricardo montaner', 'marco antonio solis', 'emmanuel', 'cristian castro', 'myriam hernandez',
    'gloria trevi', 'pimpinela', 'roberto carlos', 'julio iglesias', 'bolero', 'los panchos'],
  'regional': ['corrido', 'banda ', 'norteno', 'regional mexican', 'peso pluma', 'grupo frontera',
    'fuerza regida', 'junior h', 'natanael cano', 'luis r conriquez', 'eslabon armado',
    'los tigres', 'vicente fernandez', 'ramon ayala', 'intocable', 'banda ms', 'calibre 50',
    'mariachi', 'ranchera', 'alejandro fernandez', 'pedro infante', 'christian nodal',
    'ariel camacho', 'carin leon', 'grupo firme', 'el fantasma'],
  'electronica': ['edm', 'electronic', 'house', 'techno', 'trance', 'dubstep', 'avicii', 'david guetta',
    'calvin harris', 'martin garrix', 'tiesto', 'marshmello', 'alan walker', 'skrillex',
    'daft punk', 'deadmau5', 'kygo', 'zedd', 'swedish house', 'the chainsmokers', 'diplo',
    'major lazer', 'afrojack', 'hardwell', 'armin van buuren', 'alok', 'steve aoki'],
  'folclore': ['huayno', 'folclor', 'folklor', 'andin', 'vals criollo', 'criolla', 'marinera', 'los kjarkas',
    'savia andina', 'dina paucar', 'sonia morales', 'eva ayllon', 'chabuca granda',
    'lucha reyes', 'cecilia barraza', 'los morochucos', 'inti-illimani', 'violeta parra',
    'mercedes sosa', 'atahualpa yupanqui', 'yma sumac', 'zampona', 'charango',
    'picaflor de los andes', 'flor pucarina'],
  'clasica': ['jazz', 'classical', 'clasica', 'sinfonia', 'symphony', 'concerto', 'orchestra', 'sonata',
    'chopin', 'mozart', 'beethoven', 'bach', 'vivaldi', 'debussy', 'louis armstrong', 'miles davis',
    'frank sinatra', 'ella fitzgerald', 'norah jones', 'john coltrane', 'ludovico einaudi',
    'piano solo', 'lofi', 'lo-fi', 'instrumental', 'tchaikovsky', 'paganini'],
  'kpop': ['k-pop', 'kpop', 'bts', 'blackpink', 'twice', 'stray kids', 'newjeans', 'exo', 'seventeen',
    'itzy', '(g)i-dle', 'aespa', 'le sserafim', 'red velvet', 'enhypen', 'ateez', 'psy', 'nct',
    'jungkook', 'jimin', 'j-pop', 'anime opening', 'yoasobi'],
  'vallenato': ['vallenato', 'carlos vives', 'diomedes', 'silvestre dangond', 'binomio de oro',
    'jorge celedon', 'los diablitos', 'kaleth morales', 'fonseca', 'peter manjarres',
    'farid ortiz', 'rafael orozco'],
};

String _textoPista(Map<String, dynamic> p) {
  final alb = p['album'];
  final nombreAlbum = alb is Map ? '${alb['nombre'] ?? ''}' : '${alb ?? ''}';
  return plano([p['artista'], p['titulo'], nombreAlbum, p['subtitulo'], p['genero']]
      .map((x) => '${x ?? ''}')
      .join(' | '));
}

final _enteras = <String, RegExp>{};

bool _tiene(String clave, String texto) {
  // una palabra corta solo cuenta entera; una larga, donde aparezca
  if (clave.length <= 5) {
    final corta = clave.trim();
    if (!texto.contains(corta)) return false;
    final patron = _enteras.putIfAbsent(
        corta, () => RegExp('(?<![a-z0-9])${RegExp.escape(corta)}(?![a-z0-9])'));
    return patron.hasMatch(texto);
  }
  return texto.contains(clave);
}

/// El género de una canción (cumbia, salsa, rock…) o null si no se puede deducir.
String? generoDe(Map<String, dynamic> p) {
  final texto = _textoPista(p);
  final artista = plano('${p['artista'] ?? ''}');
  String? mejor;
  var puntos = 0;
  for (final e in generos.entries) {
    var n = 0;
    for (final c in e.value) {
      if (_tiene(c, texto)) n += (artista.contains(c.trim()) || c.length > 5) ? 2 : 1;
    }
    if (n > puntos) {
      mejor = e.key;
      puntos = n;
    }
  }
  return mejor;
}
