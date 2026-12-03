# -*- coding: utf-8 -*-
"""Cómo se pronuncia una letra escrita en otro alfabeto, en letras latinas (romanización).

Lo que se puede hacer exacto y sin internet se hace aquí:

- Coreano (hangul): romanización revisada oficial, por cálculo. Cada sílaba se descompone en sus letras
  (inicial, vocal, final) y en el paso de una sílaba a la siguiente se aplican los cambios de sonido que la
  norma sí escribe: la final pasa a la sílaba siguiente si esta empieza en vocal (한국어 → hangugeo), las
  nasales (감사합니다 → gamsahamnida, 독립 → dongnip), la doble ele (신라 → silla), la hache que aspira
  (좋다 → jota, 축하 → chuka) y la palatal (같이 → gachi). Lo que la norma no escribe (las tensas) no se toca.
- Cirílico (ruso, ucraniano, búlgaro…): por tabla.
- Japonés solo en kana (hiragana/katakana): por tabla Hepburn. Es el respaldo sin internet: con kanji (o si
  hay red) la pronunciación la da el traductor (traductor.pronunciar), que sabe leerlos.
- Chino: no se puede sin un diccionario enorme; lo da el traductor (pinyin).

Misma lógica y mismos nombres que en el teléfono (app/lib/nucleo/pronunciacion.dart).
"""

import re

# ------------------------------------------------------------------ qué alfabeto es

def _es_hangul(c):
    o = ord(c)
    return 0xAC00 <= o <= 0xD7A3 or 0x1100 <= o <= 0x11FF or 0x3130 <= o <= 0x318F


def _es_kana(c):
    o = ord(c)
    return 0x3040 <= o <= 0x30FF or 0x31F0 <= o <= 0x31FF or 0xFF66 <= o <= 0xFF9F


def _es_han(c):
    o = ord(c)
    return 0x4E00 <= o <= 0x9FFF or 0x3400 <= o <= 0x4DBF or 0xF900 <= o <= 0xFAFF


def _es_cirilico(c):
    return 0x0400 <= ord(c) <= 0x04FF


def alfabetos(texto):
    """El conjunto de alfabetos «no latinos» que tiene el texto: {'hangul', 'kana', 'han', 'cirilico'}."""
    salida = set()
    for c in str(texto or ""):
        if c.isascii():
            continue
        if _es_hangul(c):
            salida.add("hangul")
        elif _es_kana(c):
            salida.add("kana")
        elif _es_han(c):
            salida.add("han")
        elif _es_cirilico(c):
            salida.add("cirilico")
    return salida


def necesita(texto):
    """¿Esta línea se lee mejor con su pronunciación debajo? (tiene un alfabeto que no es el latino)"""
    return bool(alfabetos(texto))


def local_exacta(texto):
    """¿Se puede romanizar aquí, sin internet y sin adivinar? (coreano y cirílico sí; con kanji o kana, no:
    el japonés tiene lecturas que dependen del contexto, como は = «wa» cuando es partícula)."""
    a = alfabetos(texto)
    return bool(a) and not (a & {"kana", "han"})


# ------------------------------------------------------------------ coreano (romanización revisada)

_INI = "ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ"
_VOC = ("a", "ae", "ya", "yae", "eo", "e", "yeo", "ye", "o", "wa", "wae", "oe", "yo", "u", "wo", "we", "wi",
        "yu", "eu", "ui", "i")
_FIN = ("", "ㄱ", "ㄲ", "ㄳ", "ㄴ", "ㄵ", "ㄶ", "ㄷ", "ㄹ", "ㄺ", "ㄻ", "ㄼ", "ㄽ", "ㄾ", "ㄿ", "ㅀ", "ㅁ", "ㅂ", "ㅄ",
        "ㅅ", "ㅆ", "ㅇ", "ㅈ", "ㅊ", "ㅋ", "ㅌ", "ㅍ", "ㅎ")
_ROM_INI = {"ㄱ": "g", "ㄲ": "kk", "ㄴ": "n", "ㄷ": "d", "ㄸ": "tt", "ㄹ": "r", "ㅁ": "m", "ㅂ": "b", "ㅃ": "pp",
            "ㅅ": "s", "ㅆ": "ss", "ㅇ": "", "ㅈ": "j", "ㅉ": "jj", "ㅊ": "ch", "ㅋ": "k", "ㅌ": "t", "ㅍ": "p",
            "ㅎ": "h"}
# cómo suena cada final cuando no le sigue una vocal
_REP = {"": "", "ㄱ": "k", "ㄲ": "k", "ㅋ": "k", "ㄳ": "k", "ㄺ": "k", "ㄴ": "n", "ㄵ": "n", "ㄶ": "n",
        "ㄷ": "t", "ㅅ": "t", "ㅆ": "t", "ㅈ": "t", "ㅊ": "t", "ㅌ": "t", "ㅎ": "t", "ㄹ": "l", "ㄼ": "l",
        "ㄽ": "l", "ㄾ": "l", "ㅀ": "l", "ㅁ": "m", "ㄻ": "m", "ㅂ": "p", "ㅍ": "p", "ㅄ": "p", "ㄿ": "p",
        "ㅇ": "ng"}
_DOBLES = {"ㄳ": ("ㄱ", "ㅅ"), "ㄵ": ("ㄴ", "ㅈ"), "ㄶ": ("ㄴ", "ㅎ"), "ㄺ": ("ㄹ", "ㄱ"), "ㄻ": ("ㄹ", "ㅁ"),
           "ㄼ": ("ㄹ", "ㅂ"), "ㄽ": ("ㄹ", "ㅅ"), "ㄾ": ("ㄹ", "ㅌ"), "ㄿ": ("ㄹ", "ㅍ"), "ㅀ": ("ㄹ", "ㅎ"),
           "ㅄ": ("ㅂ", "ㅅ")}
# una consonante junto a la hache suena aspirada
_ASPIRADA = {"ㄱ": "k", "ㄲ": "k", "ㅋ": "k", "ㄷ": "t", "ㅅ": "t", "ㅆ": "t", "ㅌ": "t", "ㅈ": "ch", "ㅊ": "ch",
             "ㅂ": "p", "ㅍ": "p"}
_NASAL = {"k": "ng", "t": "n", "p": "m"}


def silaba_hangul(c):
    """(inicial, vocal, final) de una sílaba coreana (letras jamo), o None si no lo es."""
    o = ord(c) - 0xAC00
    if not 0 <= o < 11172:
        return None
    return _INI[o // 588], _VOC[(o % 588) // 28], _FIN[o % 28]


def _frontera(final, inicial, vocal):
    """Lo que se escribe al final de una sílaba y al principio de la siguiente (None = la inicial de siempre)."""
    if not final:
        return "", None
    if inicial == "ㅇ":                                   # la siguiente empieza en vocal: la final se pasa
        if final == "ㅇ":
            return "ng", None
        if final == "ㅎ":
            return "", None
        if final in _DOBLES:
            a, b = _DOBLES[final]
            if b == "ㅎ":
                return "", _ROM_INI[a]
            return _REP[a], _ROM_INI[b]
        if vocal == "i" and final == "ㄷ":
            return "", "j"
        if vocal == "i" and final == "ㅌ":
            return "", "ch"
        return "", _ROM_INI[final]
    if inicial == "ㅎ":
        if final in _DOBLES:
            a, b = _DOBLES[final]
            if b in _ASPIRADA:
                return _REP[a], _ASPIRADA[b]
            return _REP[final], "h"
        if final in _ASPIRADA:
            return "", _ASPIRADA[final]
        if final == "ㅎ":
            return "", "h"
        return _REP[final], "h"
    if final in ("ㅎ", "ㄶ", "ㅀ"):                       # la hache de atrás aspira a la siguiente
        antes = "" if final == "ㅎ" else _REP[_DOBLES[final][0]]
        if inicial in ("ㄱ", "ㄷ", "ㅈ"):
            return antes, _ASPIRADA[inicial]
        if inicial == "ㅅ":
            return antes, "ss"
        if inicial == "ㄴ":
            return ("l", "l") if final == "ㅀ" else ("n", "n")
        return antes or "t", None
    rep = _REP[final]
    if inicial == "ㄹ":
        if rep in ("n", "l"):
            return "l", "l"
        if rep in ("m", "ng"):
            return rep, "n"
        if rep in _NASAL:
            return _NASAL[rep], "n"
    if inicial in ("ㄴ", "ㅁ"):
        if rep in _NASAL:
            return _NASAL[rep], None
        if rep == "l" and inicial == "ㄴ":
            return "l", "l"
    return rep, None


def _palabra_hangul(silabas):
    """Romanización de sílabas coreanas seguidas (una palabra: los cambios de sonido no cruzan espacios)."""
    n = len(silabas)
    iniciales = [_ROM_INI[s[0]] for s in silabas]
    finales = [""] * n
    for i, (_ini, _voc, fin) in enumerate(silabas):
        if i + 1 < n:
            sig = silabas[i + 1]
            f, nueva = _frontera(fin, sig[0], sig[1])
            finales[i] = f
            if nueva is not None:
                iniciales[i + 1] = nueva
        else:
            finales[i] = _REP[fin]
    return "".join(iniciales[i] + silabas[i][1] + finales[i] for i in range(n))


def hangul_a_latin(texto):
    """El texto con el coreano en romanización revisada; lo demás, tal cual."""
    salida, silabas = [], []
    for c in str(texto or ""):
        s = silaba_hangul(c)
        if s is not None:
            silabas.append(s)
            continue
        if silabas:
            salida.append(_palabra_hangul(silabas))
            silabas = []
        salida.append(c)
    if silabas:
        salida.append(_palabra_hangul(silabas))
    return "".join(salida)


# ------------------------------------------------------------------ cirílico

_CIRILICO = {
    "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "yo", "ж": "zh", "з": "z", "и": "i",
    "й": "y", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o", "п": "p", "р": "r", "с": "s", "т": "t",
    "у": "u", "ф": "f", "х": "kh", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "shch", "ъ": "", "ы": "y", "ь": "",
    "э": "e", "ю": "yu", "я": "ya",
    # ucraniano, bielorruso, serbio y macedonio
    "і": "i", "ї": "yi", "є": "ye", "ґ": "g", "ў": "w", "ђ": "dj", "ј": "j", "љ": "lj", "њ": "nj",
    "ћ": "c", "џ": "dz", "ѓ": "gj", "ќ": "kj", "ѕ": "dz",
}


def cirilico_a_latin(texto):
    """El texto con el cirílico en letras latinas (mayúsculas donde las había)."""
    salida = []
    for c in str(texto or ""):
        bajo = c.lower()
        r = _CIRILICO.get(bajo)
        if r is None:
            salida.append(c)
        elif c != bajo and r:
            salida.append(r[0].upper() + r[1:])
        else:
            salida.append(r)
    return "".join(salida)


# ------------------------------------------------------------------ japonés en kana (Hepburn)

_KANA = {
    "あ": "a", "い": "i", "う": "u", "え": "e", "お": "o", "か": "ka", "き": "ki", "く": "ku", "け": "ke", "こ": "ko",
    "さ": "sa", "し": "shi", "す": "su", "せ": "se", "そ": "so", "た": "ta", "ち": "chi", "つ": "tsu", "て": "te",
    "と": "to", "な": "na", "に": "ni", "ぬ": "nu", "ね": "ne", "の": "no", "は": "ha", "ひ": "hi", "ふ": "fu",
    "へ": "he", "ほ": "ho", "ま": "ma", "み": "mi", "む": "mu", "め": "me", "も": "mo", "や": "ya", "ゆ": "yu",
    "よ": "yo", "ら": "ra", "り": "ri", "る": "ru", "れ": "re", "ろ": "ro", "わ": "wa", "ゐ": "i", "ゑ": "e",
    "を": "o", "ん": "n", "が": "ga", "ぎ": "gi", "ぐ": "gu", "げ": "ge", "ご": "go", "ざ": "za", "じ": "ji",
    "ず": "zu", "ぜ": "ze", "ぞ": "zo", "だ": "da", "ぢ": "ji", "づ": "zu", "で": "de", "ど": "do", "ば": "ba",
    "び": "bi", "ぶ": "bu", "べ": "be", "ぼ": "bo", "ぱ": "pa", "ぴ": "pi", "ぷ": "pu", "ぺ": "pe", "ぽ": "po",
    "ゔ": "vu", "ぁ": "a", "ぃ": "i", "ぅ": "u", "ぇ": "e", "ぉ": "o", "ゃ": "ya", "ゅ": "yu", "ょ": "yo",
    "ゎ": "wa",
}
_YOON = {"ゃ": "a", "ゅ": "u", "ょ": "o"}
_VOCALES_PEQ = {"ぁ": "a", "ぃ": "i", "ぅ": "u", "ぇ": "e", "ぉ": "o"}


def _a_hiragana(c):
    o = ord(c)
    if 0x30A1 <= o <= 0x30F6:
        return chr(o - 0x60)
    return c


def kana_a_latin(texto):
    """Kana en Hepburn (respaldo sin internet: no sabe si は es partícula ni lee kanji, que quedan tal cual)."""
    cs = [_a_hiragana(c) for c in str(texto or "")]
    salida = []
    doblar = False
    i = 0
    while i < len(cs):
        c = cs[i]
        sig = cs[i + 1] if i + 1 < len(cs) else ""
        if c in ("っ",):
            doblar = True
            i += 1
            continue
        if c == "ー":                                     # vocal larga: se repite la anterior
            previa = next((x for x in reversed("".join(salida)) if x in "aeiou"), "")
            salida.append(previa)
            i += 1
            continue
        r = _KANA.get(c)
        if r is None:
            if doblar:
                doblar = False
            salida.append(c)
            i += 1
            continue
        if sig in _YOON and r.endswith("i") and len(r) >= 2:
            base = r[:-1]
            if base in ("sh", "ch", "j"):
                r = base + _YOON[sig]
            else:
                r = base + "y" + _YOON[sig]
            i += 1
        elif sig in _VOCALES_PEQ and r in ("fu", "te", "de", "shi", "chi", "ji", "vu", "u"):
            # ファ fa, ティ ti, ディ di, シェ she, チェ che, ジェ je, ウィ wi
            raiz = {"fu": "f", "te": "t", "de": "d", "shi": "sh", "chi": "ch", "ji": "j", "vu": "v", "u": "w"}[r]
            r = raiz + _VOCALES_PEQ[sig]
            i += 1
        if c == "ん" and sig and (_KANA.get(sig, "x")[:1] in "aeiouy"):
            r = "n'"
        if doblar:
            r = ("t" + r) if r.startswith("ch") else (r[0] + r)
            doblar = False
        salida.append(r)
        i += 1
    return "".join(salida)


# ------------------------------------------------------------------ todo junto

def romanizar_local(texto):
    """La pronunciación que se sabe sacar aquí (coreano, cirílico y kana), o '' si la línea no la necesita.
    El kanji y el chino quedan como están: para eso está traductor.pronunciar."""
    a = alfabetos(texto)
    if not a:
        return ""
    t = str(texto)
    if "hangul" in a:
        t = hangul_a_latin(t)
    if "cirilico" in a:
        t = cirilico_a_latin(t)
    if "kana" in a:
        t = kana_a_latin(t)
    return re.sub(r"\s+", " ", t).strip()
