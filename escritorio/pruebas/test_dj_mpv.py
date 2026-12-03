# -*- coding: utf-8 -*-
"""El DJ con el libmpv de verdad, sin que suene nada: canciones sintéticas (bombo, bajo, charles y una
marca en cada «uno»), el `Reproductor` real con sus dos motores y el DJ en vivo encendido.

Cómo se escucha (ver `dj_pcm.py`): los motores salen por `ao=null` con reloj (consume a ritmo real) y
cada uno lleva una sonda al final de su cadena que apunta, cada 128 muestras, el nivel de la marca, de
los graves y el pico, con el segundo de la canción de ese trozo; un hilo lee cada 2 ms en qué segundo
suena cada motor. Así se sabe qué sonó en cada instante por cada motor.

Lo que se mide (umbrales del encargo):
* los «unos» de las dos coinciden durante la mezcla: error < 15 ms en cada compás;
* graves durante el cambio: la suma de los dos ≤ 1,3 veces una sola canción;
* sin saturar: la suma de los picos de los dos motores ≤ 1,0;
* después, la que entró vuelve a SU tempo (velocidad 1 y compases de su duración real);
* cambiar la cola mientras se prepara rehace el plan con la nueva siguiente; saltar en plena mezcla
  la deshace al momento.
Y, aparte y muestra a muestra (mpv sin reloj a archivo), que el estirador elegido no corre los golpes."""

import faulthandler

# libmpv lanza por dentro excepciones que él mismo gestiona (0xe24c4a02). El faulthandler de pytest
# vuelca TODOS los hilos a mitad de ellas y eso tumba el proceso de vez en cuando. La app solo
# escribe el hilo que falla (aviso_errores.py, all_threads=False), que no se cae: comprobado
# el 02/12 con el estirador del DJ (16 de 16). Aquí se apaga, como en test_calidad_y_nivel.py.
faulthandler.disable()
import os
import sys
import time

import numpy as np
import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")

from descargador import mpv_carga, separacion  # noqa: E402

import dj_pcm as B  # noqa: E402

MPV = mpv_carga.modulo()
pytestmark = pytest.mark.skipif(MPV is None or not separacion._ffmpeg() or os.name != "nt",
                                reason="sin libmpv, sin ffmpeg o fuera de Windows")

MAX_ERROR_MS = 15.0
MAX_GRAVES = 1.3
MAX_PICO = 1.0


@pytest.fixture(scope="module")
def app():
    from PySide6.QtWidgets import QApplication
    return QApplication.instance() or QApplication([])


def _esperar(app, cond, seg):
    fin = time.time() + seg
    while time.time() < fin and not cond():
        app.processEvents()
        time.sleep(0.003)
    return cond()


def _preparar(tmp_path, monkeypatch, canciones):
    """Banco, colección con las canciones analizadas y reproductor con el DJ en vivo."""
    monkeypatch.setenv("APPDATA", str(tmp_path))
    banco = B.BancoMpv(tmp_path, monkeypatch)
    from descargador import analisis_audio as aa
    from descargador import reproduccion as R
    from descargador.coleccion import Coleccion
    from descargador.config import Ajustes
    col = Coleccion()
    pistas, analisis = [], []
    for nombre, (bpm, uno) in canciones.items():
        x, _info = B.cancion_dj(bpm, uno)
        ruta = os.path.join(str(tmp_path), f"{nombre}.flac")
        B.escribir_flac(ruta, x, separacion._ffmpeg())
        p = {"tipo": "pista", "clave": f"local:{nombre}", "titulo": nombre, "artista": "Prueba",
             "archivo": ruta, "duracion": round(len(x) / B.SR, 2)}
        an = aa.analizar_fuente({"archivo": ruta})
        assert abs(an["bpm"] - bpm) < 0.1 and abs(an["uno"] - uno) < 0.02, an   # el análisis, bien
        aa.guardar_analisis(col, p, an)
        pistas.append(p)
        analisis.append(an)
    a = Ajustes()
    a["sponsorblock"] = False
    a["autoplay"] = False
    a["crossfade"] = 0
    a["dj_en_vivo"] = True
    r = R.Reproductor(a, col)
    # «Volumen máximo» como lo tiene la gente, con las canciones ya medidas (así su cadena no cambia a
    # mitad de prueba): cada una sube su ganancia y lleva el limitador de picos
    from descargador import sonoridad
    for p in pistas:
        fuente = {"archivo": p["archivo"], "titulo": p["titulo"], "local": True}
        r._cache_sonoridad().guardar(sonoridad.clave_de(fuente, p), sonoridad.medir(fuente))
    return banco, r, pistas, analisis


def _cerrar(app, banco, r):
    r.detener()
    _esperar(app, lambda: False, 0.3)
    banco.parar()
    for m in r.audio:
        m.cerrar()


def _por_pulso(eje, valores, desde, hasta, pulso):
    """RMS de `valores` (sobre `eje`, cada 5 ms) en bloques de un pulso entre dos instantes."""
    sel = (eje >= desde) & (eje < hasta)
    v = valores[sel]
    n = max(1, int(round(pulso / 0.005)))
    return np.array([np.sqrt(np.mean(v[i:i + n] ** 2)) for i in range(0, len(v) - n + 1, n)])


def _en_eje(medidas, k, eje):
    """Una columna de `BancoMpv.medidas` sobre un eje de tiempo (0 donde no sonó)."""
    if not medidas:
        return np.zeros(len(eje))
    tt = np.array([m[0] for m in medidas])
    vv = np.array([m[k] for m in medidas])
    salida = np.interp(eje, tt, vv, left=0.0, right=0.0)
    idx = np.searchsorted(tt, eje)
    hueco = np.ones(len(eje), bool)
    ok = (idx > 0) & (idx < len(tt))
    hueco[ok] = (tt[idx[ok]] - tt[idx[ok] - 1]) > 0.02
    salida[hueco] = 0.0
    return salida


# ================================================================ el estirador, muestra a muestra

@pytest.mark.parametrize("velocidad", [0.95, 0.9765, 1.04])
def test_el_estirador_no_corre_los_golpes(tmp_path, velocidad):
    """La que entra suena a otro tempo con el estirador del DJ (rubberband en la cadena): cada «uno»
    debe salir donde toca (su tiempo / velocidad), a ±5 ms. (scaletempo2, el de mpv por defecto, los
    corre hasta ±20 ms: por eso no se usa para la mezcla.)"""
    from descargador import transicion_dj as T
    x, info = B.cancion_dj(124.0, 0.37, intro=4, cuerpo=4, salida=4)
    ruta = os.path.join(str(tmp_path), "a.flac")
    B.escribir_flac(ruta, x, separacion._ffmpeg())
    y = B.salida_cruda(MPV, ruta, os.path.join(str(tmp_path), "s.raw"), velocidad,
                       af=T.ESTIRADOR.split(":", 1)[1])
    marcas = B.ataques(B.envolvente(B.banda(y, 2900, 3100), 0.0005), 0.0005)
    esperadas = [(info["uno"] + i * 4 * info["periodo"]) / velocidad for i in range(12)]
    assert len(marcas) == 12
    desvios = [(m - e) * 1000 for m, e in zip(marcas, esperadas)]
    assert max(abs(d) for d in desvios) <= 5.0, desvios


# ================================================================ la mezcla entera

def test_dj_en_vivo_mezcla_a_golpe_y_vuelve_a_su_tempo(app, tmp_path, monkeypatch):
    canciones = {"A": (124.0, 0.37), "B": (128.0, 0.81), "C": (127.0, 0.55)}
    banco, r, pistas, an = _preparar(tmp_path, monkeypatch, canciones)
    try:
        r.reproducir_lista(pistas, 0, {"tipo": "cola", "id": "", "titulo": "prueba"})
        assert _esperar(app, lambda: r.estado == "sonando", 15)
        _esperar(app, lambda: False, 0.5)
        r.buscar(max(0.0, float(an[0]["salida_inicio"]) - 9.0))
        # se prepara la siguiente (B)...
        assert _esperar(app, lambda: r.dj.fase == "preparando", 20)
        assert r.dj.pista_b is pistas[1]
        # ...y el usuario pone C delante: el plan se rehace con C
        r.mover_en_secuencia(2, 1)
        assert _esperar(app, lambda: r.dj.fase == "preparando" and r.dj.pista_b is pistas[2], 10)
        plan = r.dj.plan
        assert plan.tipo == "graves" and plan.estira and abs(plan.f - 124.0 / 127.0) < 1e-3
        assert _esperar(app, lambda: r.dj.fase == "mezclando", 20)
        t_mezcla = time.perf_counter()
        entra = r.motor_actual()
        sale = [m for m in r.audio if m is not entra][0]
        cadenas = (r._af.get(id(sale)) or "", r._af.get(id(entra)) or "")
        assert r.actual is pistas[2]
        assert "rubberband" in str(entra.mpv.af), entra.mpv.af      # estira con el que respeta los golpes
        assert _esperar(app, lambda: r.dj.fase != "mezclando", 60)
        t_fin_mezcla = time.perf_counter()
        saltos = r.dj.enganche.saltos
        medidas_pll = [(round(p, 2), round(e * 1000, 1)) for p, e in r.dj._medidas]
        assert _esperar(app, lambda: r.dj.fase != "volviendo", 60)
        t_fin_vuelta = time.perf_counter()
        _esperar(app, lambda: False, 8.5)
        assert entra.velocidad == pytest.approx(r.velocidad)        # vuelve a SU tempo
        motor_c = entra.indice
        motor_a = [m for m in r.audio if m is not entra][0].indice
    finally:
        _cerrar(app, banco, r)

    # ---- los «unos» de C contra los de A mientras suenan las dos
    def marcas(i):
        med = banco.medidas(i, "marca")
        tope = max([m[2] for m in med] or [0.0])
        return B.ataques_medidos(med, 0.06 * tope)
    unos_a, unos_c = marcas(motor_a), marcas(motor_c)
    pares = []
    for t, _amp in unos_c:
        if not (t_mezcla <= t <= t_fin_mezcla):
            continue
        j = int(np.argmin([abs(t - x) for x, _ in unos_a]))
        if abs(unos_a[j][0] - t) < 0.5:
            pares.append((t - unos_a[j][0]) * 1000)
    diag = {"pares": pares, "saltos": saltos, "dur_mezcla": t_fin_mezcla - t_mezcla, "plan": plan.resumen(),
            "unos_a": [round(t - t_mezcla, 3) for t, _ in unos_a], "unos_c": [round(t - t_mezcla, 3) for t, _ in unos_c],
            "medidas_pll": medidas_pll[::25]}
    assert len(pares) >= 12, diag                                  # 16 compases de mezcla
    assert max(abs(e) for e in pares) < MAX_ERROR_MS, pares

    # ---- la suma de verdad, muestra a muestra: cada canción por su bloque de filtros (ffmpeg) puesta en
    # el reloj con lo que mpv dijo que sonaba; se comprueba contra lo que midieron las sondas en mpv
    from descargador import transicion_dj as T
    t0, t1 = t_mezcla - 4.0, t_fin_mezcla + 1.0
    ff = separacion._ffmpeg()
    grafo_a = banco.grafo(cadenas[0], T.bloque_dj(plan.expresiones("a"), bpm=an[0]["bpm"]))
    grafo_c = banco.grafo(cadenas[1], T.bloque_dj(plan.expresiones("b"), bpm=an[2]["bpm"]))
    sa = banco.reconstruir(motor_a, pistas[0]["archivo"], grafo_a, ff, t0, t1)
    sc = banco.reconstruir(motor_c, pistas[2]["archivo"], grafo_c, ff, t0, t1)
    suma = sa + sc
    pulso = 60.0 / 124.0
    n = int(round(pulso * B.SR))

    def graves_por_pulso(y, desde, hasta):
        z = B.graves_lr4(y)
        i0, i1 = int((desde - t0) * B.SR), int((hasta - t0) * B.SR)
        return np.array([np.sqrt(np.mean(z[i:i + n] ** 2)) for i in range(i0, i1 - n + 1, n)])
    # lo que midió la sonda de mpv en los graves coincide con lo reconstruido (mpv aplicó esas ganancias)
    eje = np.arange(t0, t1, 0.005)
    sonda_c = _por_pulso(eje, _en_eje(banco.medidas(motor_c, "graves"), 2, eje), t_mezcla, t_fin_mezcla, pulso)
    recon_c = graves_por_pulso(sc, t_mezcla, t_fin_mezcla)
    m = min(len(sonda_c), len(recon_c))
    fuertes = recon_c[:m] > 0.3 * recon_c.max()
    assert fuertes.sum() >= 8
    assert np.allclose(sonda_c[:m][fuertes], recon_c[:m][fuertes], rtol=0.2), (sonda_c[:m], recon_c[:m])
    # graves: durante toda la mezcla, nunca más de 1,3 veces una sola canción
    sola = float(np.median(graves_por_pulso(sa, t_mezcla - 3.5, t_mezcla - 0.6)))
    juntas = graves_por_pulso(suma, t_mezcla, t_fin_mezcla)
    assert sola > 0.05
    assert juntas.max() <= MAX_GRAVES * sola, (juntas.max() / sola)
    # sin saturar
    i = int(np.argmax(np.abs(suma)))
    assert np.abs(suma).max() <= MAX_PICO, (np.abs(suma).max(), "a los", t0 + i / B.SR - t_mezcla, "s:", sa[i], sc[i],
                                            "solas", np.abs(sa).max(), np.abs(sc).max(), "margen", plan.margen,
                                            cadenas)

    # ---- después de volver: los compases de C duran lo suyo (240/127 s)
    tras = [t for t, _ in unos_c if t > t_fin_vuelta + 0.3]
    intervalos = np.diff(tras)
    assert len(intervalos) >= 3, tras
    assert np.allclose(intervalos, 240.0 / 127.0, rtol=0.002), intervalos
    print(f"\nMEDIDAS DJ: unos {len(pares)} compases, error max {max(abs(e) for e in pares):.2f} ms "
          f"(medio {np.mean(pares):+.2f} ms); graves juntas/una {juntas.max() / sola:.3f}; "
          f"pico suma {np.abs(suma).max():.3f} (margen {plan.margen:.3f}); compás tras volver "
          f"{np.mean(intervalos):.4f} s (debe {240 / 127:.4f}); saltos del enganche {saltos}")


def test_saltar_en_plena_mezcla_la_deshace(app, tmp_path, monkeypatch):
    canciones = {"A": (124.0, 0.37), "B": (126.0, 0.62), "C": (127.0, 0.55)}
    banco, r, pistas, an = _preparar(tmp_path, monkeypatch, canciones)
    try:
        r.reproducir_lista(pistas, 0, {"tipo": "cola", "id": "", "titulo": "prueba"})
        assert _esperar(app, lambda: r.estado == "sonando", 15)
        _esperar(app, lambda: False, 0.5)
        r.buscar(max(0.0, float(an[0]["salida_inicio"]) - 7.5))
        assert _esperar(app, lambda: r.dj.fase == "mezclando", 25)
        _esperar(app, lambda: False, 3.0)
        assert r.actual is pistas[1]
        r.siguiente()
        app.processEvents()
        assert r.dj.fase is None and r._fundido is None
        assert _esperar(app, lambda: r.actual is pistas[2] and r.estado == "sonando", 10)
        _esperar(app, lambda: False, 1.5)
        actual = r.motor_actual()
        assert actual.velocidad == pytest.approx(r.velocidad)
        # solo suena una: la otra está quieta
        otra = [m for m in r.audio if m is not actual][0]
        p0 = otra.pts_audio()
        _esperar(app, lambda: False, 0.5)
        assert otra.pts_audio() is None or otra.pts_audio() == p0
        assert actual.pts_audio() is not None
    finally:
        _cerrar(app, banco, r)
