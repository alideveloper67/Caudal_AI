/// Cómo se pronuncia una letra escrita en otro alfabeto, en letras latinas (romanización).
///
/// Lo que se puede hacer exacto y sin internet se hace aquí:
///
/// - Coreano (hangul): romanización revisada oficial, por cálculo. Cada sílaba se descompone en sus letras
///   (inicial, vocal, final) y en el paso de una sílaba a la siguiente se aplican los cambios de sonido que la
///   norma sí escribe: la final pasa a la sílaba siguiente si esta empieza en vocal (한국어 → hangugeo), las
///   nasales (감사합니다 → gamsahamnida, 독립 → dongnip), la doble ele (신라 → silla), la hache que aspira
///   (좋다 → jota, 축하 → chuka) y la palatal (같이 → gachi).
/// - Cirílico (ruso, ucraniano, búlgaro…): por tabla.
/// - Japonés solo en kana: por tabla Hepburn (el respaldo sin internet; con kanji la da el traductor).
/// - Chino: lo da el traductor (pinyin).
///
/// Misma lógica y mismos nombres que en el escritorio (escritorio/descargador/pronunciacion.py).
library;

bool _esHangul(int o) => (o >= 0xAC00 && o <= 0xD7A3) || (o >= 0x1100 && o <= 0x11FF) || (o >= 0x3130 && o <= 0x318F);
bool _esKana(int o) => (o >= 0x3040 && o <= 0x30FF) || (o >= 0x31F0 && o <= 0x31FF) || (o >= 0xFF66 && o <= 0xFF9F);
bool _esHan(int o) => (o >= 0x4E00 && o <= 0x9FFF) || (o >= 0x3400 && o <= 0x4DBF) || (o >= 0xF900 && o <= 0xFAFF);
bool _esCirilico(int o) => o >= 0x0400 && o <= 0x04FF;

/// Los alfabetos «no latinos» que tiene el texto: {'hangul', 'kana', 'han', 'cirilico'}.
Set<String> alfabetos(String texto) {
  final salida = <String>{};
  for (final o in texto.runes) {
    if (o < 128) continue;
    if (_esHangul(o)) {
      salida.add('hangul');
    } else if (_esKana(o)) {
      salida.add('kana');
    } else if (_esHan(o)) {
      salida.add('han');
    } else if (_esCirilico(o)) {
      salida.add('cirilico');
    }
  }
  return salida;
}

/// ¿Esta línea se lee mejor con su pronunciación debajo?
bool necesitaPronunciacion(String texto) => alfabetos(texto).isNotEmpty;

/// ¿Se puede romanizar aquí, sin internet y sin adivinar? (coreano y cirílico sí; japonés no: は es «wa»
/// cuando es partícula y los kanji tienen varias lecturas).
bool pronunciacionLocalExacta(String texto) {
  final a = alfabetos(texto);
  return a.isNotEmpty && !a.contains('kana') && !a.contains('han');
}

// ------------------------------------------------------------------ coreano

const _ini = 'ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ';
const _voc = ['a', 'ae', 'ya', 'yae', 'eo', 'e', 'yeo', 'ye', 'o', 'wa', 'wae', 'oe', 'yo', 'u', 'wo', 'we', 'wi',
  'yu', 'eu', 'ui', 'i'];
const _fin = ['', 'ㄱ', 'ㄲ', 'ㄳ', 'ㄴ', 'ㄵ', 'ㄶ', 'ㄷ', 'ㄹ', 'ㄺ', 'ㄻ', 'ㄼ', 'ㄽ', 'ㄾ', 'ㄿ', 'ㅀ', 'ㅁ', 'ㅂ', 'ㅄ',
  'ㅅ', 'ㅆ', 'ㅇ', 'ㅈ', 'ㅊ', 'ㅋ', 'ㅌ', 'ㅍ', 'ㅎ'];
const _romIni = {'ㄱ': 'g', 'ㄲ': 'kk', 'ㄴ': 'n', 'ㄷ': 'd', 'ㄸ': 'tt', 'ㄹ': 'r', 'ㅁ': 'm', 'ㅂ': 'b', 'ㅃ': 'pp',
  'ㅅ': 's', 'ㅆ': 'ss', 'ㅇ': '', 'ㅈ': 'j', 'ㅉ': 'jj', 'ㅊ': 'ch', 'ㅋ': 'k', 'ㅌ': 't', 'ㅍ': 'p', 'ㅎ': 'h'};
// cómo suena cada final cuando no le sigue una vocal
const _rep = {'': '', 'ㄱ': 'k', 'ㄲ': 'k', 'ㅋ': 'k', 'ㄳ': 'k', 'ㄺ': 'k', 'ㄴ': 'n', 'ㄵ': 'n', 'ㄶ': 'n',
  'ㄷ': 't', 'ㅅ': 't', 'ㅆ': 't', 'ㅈ': 't', 'ㅊ': 't', 'ㅌ': 't', 'ㅎ': 't', 'ㄹ': 'l', 'ㄼ': 'l',
  'ㄽ': 'l', 'ㄾ': 'l', 'ㅀ': 'l', 'ㅁ': 'm', 'ㄻ': 'm', 'ㅂ': 'p', 'ㅍ': 'p', 'ㅄ': 'p', 'ㄿ': 'p', 'ㅇ': 'ng'};
const _dobles = {'ㄳ': ('ㄱ', 'ㅅ'), 'ㄵ': ('ㄴ', 'ㅈ'), 'ㄶ': ('ㄴ', 'ㅎ'), 'ㄺ': ('ㄹ', 'ㄱ'), 'ㄻ': ('ㄹ', 'ㅁ'),
  'ㄼ': ('ㄹ', 'ㅂ'), 'ㄽ': ('ㄹ', 'ㅅ'), 'ㄾ': ('ㄹ', 'ㅌ'), 'ㄿ': ('ㄹ', 'ㅍ'), 'ㅀ': ('ㄹ', 'ㅎ'), 'ㅄ': ('ㅂ', 'ㅅ')};
// una consonante junto a la hache suena aspirada
const _aspirada = {'ㄱ': 'k', 'ㄲ': 'k', 'ㅋ': 'k', 'ㄷ': 't', 'ㅅ': 't', 'ㅆ': 't', 'ㅌ': 't', 'ㅈ': 'ch', 'ㅊ': 'ch',
  'ㅂ': 'p', 'ㅍ': 'p'};
const _nasal = {'k': 'ng', 't': 'n', 'p': 'm'};

/// (inicial, vocal, final) de una sílaba coreana, o null si no lo es.
(String, String, String)? silabaHangul(int codigo) {
  final o = codigo - 0xAC00;
  if (o < 0 || o >= 11172) return null;
  return (_ini[o ~/ 588], _voc[(o % 588) ~/ 28], _fin[o % 28]);
}

/// Lo que se escribe al final de una sílaba y al principio de la siguiente (null = la inicial de siempre).
(String, String?) _frontera(String fin, String inicial, String vocal) {
  if (fin.isEmpty) return ('', null);
  if (inicial == 'ㅇ') {
    // la siguiente empieza en vocal: la final se pasa
    if (fin == 'ㅇ') return ('ng', null);
    if (fin == 'ㅎ') return ('', null);
    final d = _dobles[fin];
    if (d != null) {
      if (d.$2 == 'ㅎ') return ('', _romIni[d.$1]);
      return (_rep[d.$1]!, _romIni[d.$2]);
    }
    if (vocal == 'i' && fin == 'ㄷ') return ('', 'j');
    if (vocal == 'i' && fin == 'ㅌ') return ('', 'ch');
    return ('', _romIni[fin]);
  }
  if (inicial == 'ㅎ') {
    final d = _dobles[fin];
    if (d != null) {
      if (_aspirada.containsKey(d.$2)) return (_rep[d.$1]!, _aspirada[d.$2]);
      return (_rep[fin]!, 'h');
    }
    if (_aspirada.containsKey(fin)) return ('', _aspirada[fin]);
    if (fin == 'ㅎ') return ('', 'h');
    return (_rep[fin]!, 'h');
  }
  if (fin == 'ㅎ' || fin == 'ㄶ' || fin == 'ㅀ') {
    // la hache de atrás aspira a la siguiente
    final antes = fin == 'ㅎ' ? '' : _rep[_dobles[fin]!.$1]!;
    if (inicial == 'ㄱ' || inicial == 'ㄷ' || inicial == 'ㅈ') return (antes, _aspirada[inicial]);
    if (inicial == 'ㅅ') return (antes, 'ss');
    if (inicial == 'ㄴ') return fin == 'ㅀ' ? ('l', 'l') : ('n', 'n');
    return (antes.isEmpty ? 't' : antes, null);
  }
  final rep = _rep[fin]!;
  if (inicial == 'ㄹ') {
    if (rep == 'n' || rep == 'l') return ('l', 'l');
    if (rep == 'm' || rep == 'ng') return (rep, 'n');
    if (_nasal.containsKey(rep)) return (_nasal[rep]!, 'n');
  }
  if (inicial == 'ㄴ' || inicial == 'ㅁ') {
    if (_nasal.containsKey(rep)) return (_nasal[rep]!, null);
    if (rep == 'l' && inicial == 'ㄴ') return ('l', 'l');
  }
  return (rep, null);
}

String _palabraHangul(List<(String, String, String)> silabas) {
  final n = silabas.length;
  final iniciales = [for (final s in silabas) _romIni[s.$1]!];
  final finales = List<String>.filled(n, '');
  for (var i = 0; i < n; i++) {
    if (i + 1 < n) {
      final sig = silabas[i + 1];
      final (f, nueva) = _frontera(silabas[i].$3, sig.$1, sig.$2);
      finales[i] = f;
      if (nueva != null) iniciales[i + 1] = nueva;
    } else {
      finales[i] = _rep[silabas[i].$3]!;
    }
  }
  final b = StringBuffer();
  for (var i = 0; i < n; i++) {
    b
      ..write(iniciales[i])
      ..write(silabas[i].$2)
      ..write(finales[i]);
  }
  return b.toString();
}

/// El texto con el coreano en romanización revisada; lo demás, tal cual.
String hangulALatin(String texto) {
  final salida = StringBuffer();
  final silabas = <(String, String, String)>[];
  for (final o in texto.runes) {
    final s = silabaHangul(o);
    if (s != null) {
      silabas.add(s);
      continue;
    }
    if (silabas.isNotEmpty) {
      salida.write(_palabraHangul(silabas));
      silabas.clear();
    }
    salida.writeCharCode(o);
  }
  if (silabas.isNotEmpty) salida.write(_palabraHangul(silabas));
  return salida.toString();
}

// ------------------------------------------------------------------ cirílico

const _cirilico = {
  'а': 'a', 'б': 'b', 'в': 'v', 'г': 'g', 'д': 'd', 'е': 'e', 'ё': 'yo', 'ж': 'zh', 'з': 'z', 'и': 'i',
  'й': 'y', 'к': 'k', 'л': 'l', 'м': 'm', 'н': 'n', 'о': 'o', 'п': 'p', 'р': 'r', 'с': 's', 'т': 't',
  'у': 'u', 'ф': 'f', 'х': 'kh', 'ц': 'ts', 'ч': 'ch', 'ш': 'sh', 'щ': 'shch', 'ъ': '', 'ы': 'y', 'ь': '',
  'э': 'e', 'ю': 'yu', 'я': 'ya',
  // ucraniano, bielorruso, serbio y macedonio
  'і': 'i', 'ї': 'yi', 'є': 'ye', 'ґ': 'g', 'ў': 'w', 'ђ': 'dj', 'ј': 'j', 'љ': 'lj', 'њ': 'nj',
  'ћ': 'c', 'џ': 'dz', 'ѓ': 'gj', 'ќ': 'kj', 'ѕ': 'dz',
};

/// El texto con el cirílico en letras latinas (mayúsculas donde las había).
String cirilicoALatin(String texto) {
  final salida = StringBuffer();
  for (final o in texto.runes) {
    final c = String.fromCharCode(o);
    final bajo = c.toLowerCase();
    final r = _cirilico[bajo];
    if (r == null) {
      salida.write(c);
    } else if (c != bajo && r.isNotEmpty) {
      salida.write(r[0].toUpperCase() + r.substring(1));
    } else {
      salida.write(r);
    }
  }
  return salida.toString();
}

// ------------------------------------------------------------------ japonés en kana (Hepburn)

const _kana = {
  'あ': 'a', 'い': 'i', 'う': 'u', 'え': 'e', 'お': 'o', 'か': 'ka', 'き': 'ki', 'く': 'ku', 'け': 'ke', 'こ': 'ko',
  'さ': 'sa', 'し': 'shi', 'す': 'su', 'せ': 'se', 'そ': 'so', 'た': 'ta', 'ち': 'chi', 'つ': 'tsu', 'て': 'te',
  'と': 'to', 'な': 'na', 'に': 'ni', 'ぬ': 'nu', 'ね': 'ne', 'の': 'no', 'は': 'ha', 'ひ': 'hi', 'ふ': 'fu',
  'へ': 'he', 'ほ': 'ho', 'ま': 'ma', 'み': 'mi', 'む': 'mu', 'め': 'me', 'も': 'mo', 'や': 'ya', 'ゆ': 'yu',
  'よ': 'yo', 'ら': 'ra', 'り': 'ri', 'る': 'ru', 'れ': 're', 'ろ': 'ro', 'わ': 'wa', 'ゐ': 'i', 'ゑ': 'e',
  'を': 'o', 'ん': 'n', 'が': 'ga', 'ぎ': 'gi', 'ぐ': 'gu', 'げ': 'ge', 'ご': 'go', 'ざ': 'za', 'じ': 'ji',
  'ず': 'zu', 'ぜ': 'ze', 'ぞ': 'zo', 'だ': 'da', 'ぢ': 'ji', 'づ': 'zu', 'で': 'de', 'ど': 'do', 'ば': 'ba',
  'び': 'bi', 'ぶ': 'bu', 'べ': 'be', 'ぼ': 'bo', 'ぱ': 'pa', 'ぴ': 'pi', 'ぷ': 'pu', 'ぺ': 'pe', 'ぽ': 'po',
  'ゔ': 'vu', 'ぁ': 'a', 'ぃ': 'i', 'ぅ': 'u', 'ぇ': 'e', 'ぉ': 'o', 'ゃ': 'ya', 'ゅ': 'yu', 'ょ': 'yo',
  'ゎ': 'wa',
};
const _yoon = {'ゃ': 'a', 'ゅ': 'u', 'ょ': 'o'};
const _vocalesPeq = {'ぁ': 'a', 'ぃ': 'i', 'ぅ': 'u', 'ぇ': 'e', 'ぉ': 'o'};
const _raizPeq = {'fu': 'f', 'te': 't', 'de': 'd', 'shi': 'sh', 'chi': 'ch', 'ji': 'j', 'vu': 'v', 'u': 'w'};

String _aHiragana(int o) => String.fromCharCode(o >= 0x30A1 && o <= 0x30F6 ? o - 0x60 : o);

/// Kana en Hepburn (no sabe si は es partícula ni lee kanji, que quedan tal cual).
String kanaALatin(String texto) {
  final cs = [for (final o in texto.runes) _aHiragana(o)];
  final salida = StringBuffer();
  var doblar = false;
  var i = 0;
  while (i < cs.length) {
    final c = cs[i];
    final sig = i + 1 < cs.length ? cs[i + 1] : '';
    if (c == 'っ') {
      doblar = true;
      i++;
      continue;
    }
    if (c == 'ー') {
      // vocal larga: se repite la anterior
      final hecho = salida.toString();
      var previa = '';
      for (var k = hecho.length - 1; k >= 0; k--) {
        if ('aeiou'.contains(hecho[k])) {
          previa = hecho[k];
          break;
        }
      }
      salida.write(previa);
      i++;
      continue;
    }
    var r = _kana[c];
    if (r == null) {
      doblar = false;
      salida.write(c);
      i++;
      continue;
    }
    if (_yoon.containsKey(sig) && r.endsWith('i') && r.length >= 2) {
      final base = r.substring(0, r.length - 1);
      r = (base == 'sh' || base == 'ch' || base == 'j') ? base + _yoon[sig]! : '${base}y${_yoon[sig]}';
      i++;
    } else if (_vocalesPeq.containsKey(sig) && _raizPeq.containsKey(r)) {
      // ファ fa, ティ ti, ディ di, シェ she, チェ che, ジェ je, ウィ wi
      r = _raizPeq[r]! + _vocalesPeq[sig]!;
      i++;
    }
    if (c == 'ん' && sig.isNotEmpty && 'aeiouy'.contains((_kana[sig] ?? 'x').substring(0, 1))) r = "n'";
    if (doblar) {
      r = r.startsWith('ch') ? 't$r' : r[0] + r;
      doblar = false;
    }
    salida.write(r);
    i++;
  }
  return salida.toString();
}

// ------------------------------------------------------------------ todo junto

/// La pronunciación que se sabe sacar aquí (coreano, cirílico y kana), o '' si la línea no la necesita.
String romanizarLocal(String texto) {
  final a = alfabetos(texto);
  if (a.isEmpty) return '';
  var t = texto;
  if (a.contains('hangul')) t = hangulALatin(t);
  if (a.contains('cirilico')) t = cirilicoALatin(t);
  if (a.contains('kana')) t = kanaALatin(t);
  return t.replaceAll(RegExp(r'\s+'), ' ').trim();
}
