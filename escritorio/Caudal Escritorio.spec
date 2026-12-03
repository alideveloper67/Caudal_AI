# -*- mode: python ; coding: utf-8 -*-
from PyInstaller.utils.hooks import collect_all

datas = [('bin', 'bin'), ('descargador/legal', 'descargador/legal'), ('descargador/mascotas', 'descargador/mascotas'), ('descargador/fondos', 'descargador/fondos'), ('descargador/donar', 'descargador/donar'), ('descargador/escenarios_img', 'descargador/escenarios_img'), ('descargador/fuentes_letra', 'descargador/fuentes_letra'), ('descargador/epica_img', 'descargador/epica_img')]
binaries = []
hiddenimports = ['descargador.juntos', 'descargador.ui.letra_viva', 'descargador.registro_fallos', 'descargador.ui.paginas.juntos', 'descargador.mixes', 'descargador.ui.paginas.resumen', 'descargador.descarga_inteligente', 'websocket', 'descargador.ui.actualizador', 'descargador.ui.dialogo_listas', 'descargador.conversion', 'descargador.listas',
                 'descargador.ui.paginas.inicio', 'descargador.ui.paginas.buscar', 'descargador.ui.paginas.explorar',
                 'descargador.ui.paginas.artista', 'descargador.ui.paginas.coleccion', 'descargador.ui.paginas.biblioteca',
                 'descargador.ui.paginas.descargas', 'descargador.ui.paginas.ajustes', 'descargador.ui.video',
                 'descargador.ui.ecualizador', 'mpv',
                 # letra a tiempo sola: reconocedor de voz local (sincronia_letra.py); el modelo se baja aparte
                 'descargador.sincronia_letra', 'descargador.ui.sincronia_auto', 'huggingface_hub',
                 # grupos para hablar (texto, canciones y notas de voz)
                 'descargador.ui.epica', 'descargador.ui.epica.base', 'descargador.ui.epica.golpe', 'descargador.ui.epica.efectos',
                 # motor: ayudante de voz, letras de más sitios, guardado en segundo plano
                 'descargador.ayudante', 'descargador.sincronia_tareas', 'descargador.letras_fuentes', 'descargador.letras_cache',
                 'descargador.disco', 'descargador.fluidez', 'descargador.cookies_navegador', 'descargador.karaoke_audio', 'descargador.ui.karaoke_escenario', 'descargador.soundcloud',
                 'descargador.ui.panel_mas',
                 'descargador.grupos', 'descargador.notas_voz', 'descargador.ui.paginas.grupos',
                 # 02/12: DJ armónico, biblioteca, resumen del año, modo ensayo y letras con idiomas
                 'descargador.armonia', 'descargador.huella_acustica', 'descargador.rasgos_biblioteca',
                 'descargador.listas_inteligentes', 'descargador.busqueda_animo', 'descargador.etiquetas_musicbrainz',
                 'descargador.orden_pistas', 'descargador.resumen_comunidad', 'descargador.resumen_anual',
                 'descargador.separacion', 'descargador.ensayo_audio', 'descargador.pronunciacion',
                 'descargador.palabras_letra', 'descargador.palabras_aprendidas',
                 'descargador.ui.anio_caudal', 'descargador.ui.anio_caudal_pintor', 'descargador.ui.ensayo',
                 'descargador.ui.letra_idiomas', 'descargador.ui.paginas.duplicados',
                 'descargador.ui.paginas.lista_inteligente', 'descargador.ui.paginas.etiquetas',
                 'descargador.ui.paginas.biblioteca_rutas',
                 # Platos de DJ (dos platos a mano, efectos, MIDI y grabar el set)
                 'descargador.platos_dsp', 'descargador.platos_motor', 'descargador.platos_grabar',
                 'descargador.platos_preparar', 'descargador.platos_midi',
                 'descargador.ui.paginas.platos', 'descargador.ui.paginas.platos_controles',
                 # Súper DJ: transiciones a golpe, DJ en vivo, mashup; selección múltiple y anuncio del año
                 'descargador.transicion_dj', 'descargador.dj_vivo', 'descargador.mashup',
                 'descargador.ui.mashup_ui', 'descargador.ui.seleccion', 'descargador.ui.anuncio_anio']
for paquete in ('yt_dlp', 'ytmusicapi', 'faster_whisper', 'ctranslate2', 'tokenizers', 'numpy'):
    tmp_ret = collect_all(paquete)
    datas += tmp_ret[0]; binaries += tmp_ret[1]; hiddenimports += tmp_ret[2]


a = Analysis(
    ['ejecutar.py'],
    pathex=[],
    binaries=binaries,
    datas=datas,
    hiddenimports=hiddenimports,
    hookspath=[],
    hooksconfig={},
    runtime_hooks=[],
    # sin navegador integrado: fuera Chromium (mas de 100 MB) y lo que no se usa
    excludes=['PySide6.QtWebEngineCore', 'PySide6.QtWebEngineWidgets', 'PySide6.QtWebEngineQuick',
              'PySide6.QtWebChannel', 'PySide6.QtQuick', 'PySide6.QtQml', 'PySide6.Qt3DCore',
              'PySide6.QtCharts', 'PySide6.QtDataVisualization', 'PySide6.QtPdf',
              'PySide6.QtMultimedia', 'PySide6.QtMultimediaWidgets', 'tkinter',
              # el reconocedor de la letra no usa PyAV ni el VAD de onnxruntime (sincronia_letra._importar)
              'av', 'onnxruntime', 'torch',
              # de este equipo, no de Caudal: los arrastraban otros paquetes y engordaban el instalador
              'matplotlib', 'pandas', 'pyarrow', 'scipy', 'IPython', 'sympy', 'numba', 'pytest', 'sklearn', 'tensorflow'],
    noarchive=False,
    optimize=0,
)
pyz = PYZ(a.pure)

exe = EXE(
    pyz,
    a.scripts,
    [],
    exclude_binaries=True,
    name='Caudal Escritorio',
    debug=False,
    bootloader_ignore_signals=False,
    strip=False,
    upx=False,
    console=False,
    disable_windowed_traceback=False,
    argv_emulation=False,
    target_arch=None,
    codesign_identity=None,
    entitlements_file=None,
    icon=['icono.ico'],
)
coll = COLLECT(
    exe,
    a.binaries,
    a.datas,
    strip=False,
    upx=False,
    upx_exclude=[],
    name='Caudal Escritorio',
)
