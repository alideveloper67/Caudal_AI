// Notificaciones sociales de Caudal en Android (sin Firebase).
//
// Lo nativo (android/.../Novedades.kt y compañía) pregunta las novedades al servidor y decide cómo se
// muestran: con la app a la vista, aquí dentro (un aviso que baja desde arriba, como en WhatsApp); con la app cerrada o de fondo, como
// notificación de Android. Este archivo es el lado de la app:
//   * [AjustesNotificaciones]: los interruptores de Ajustes › Notificaciones (lo nativo los lee directo de
//     shared_preferences, así que valen aunque Caudal esté cerrada),
//   * [Novedades]: el canal «caudal/novedades» (vida de la app, estado de permisos, «Avisos al instante»),
//   * [DestinoAviso]: a qué pantalla lleva tocar un aviso (enlaces caudal://aviso?ir=...),
//   * [GuiaInstante]: cuándo enseñar la guía para activar «Avisos al instante» (sin molestar).

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'plataforma.dart';
import 'vida_app.dart';

/// Un tipo de aviso que se puede apagar.
class TipoAviso {
  const TipoAviso(this.clave, this.titulo, this.detalle, {this.defecto = true});
  final String clave;
  final String titulo;
  final String detalle;
  final bool defecto;
}

class AjustesNotificaciones {
  AjustesNotificaciones._();

  static const tipos = <TipoAviso>[
    TipoAviso('mensajes', 'Mensajes', 'Cuando un amigo te escribe'),
    TipoAviso('amigos', 'Solicitudes de amistad', 'Cuando alguien quiere ser tu amigo'),
    TipoAviso('seguidores', 'Nuevos seguidores', '«Ana empezó a seguirte»'),
    TipoAviso('likes', 'Me gusta a tu perfil', '«A Ana le gustó tu perfil»'),
    TipoAviso('reacciones', 'Me gusta a tu nota e historias', 'Cuando le dan me gusta a tu nota o a tus historias'),
    TipoAviso('mural', 'Canciones en tu mural', 'Cuando un amigo te dedica una canción'),
    TipoAviso('etiquetas', 'Etiquetas', 'Cuando alguien te etiqueta en su historia o en su nota'),
    TipoAviso('grupos', 'Grupos', 'Mensajes nuevos en tus grupos'),
    TipoAviso('grupos_solo_menciones', 'En grupos, solo si me mencionan', 'Cuando escriben @tuusuario',
        defecto: false),
    // lo lee NotificacionesCaudal.kt: con él apagado, los mensajes de donadores suenan con el sonido normal
    TipoAviso('tonos_donador', 'Tonos de donadores',
        'Cuando un donador te escribe, suena con el tono que eligió en vez del sonido normal'),
    TipoAviso('resumen', 'Resumen semanal', 'Los domingos: quién vio y escuchó tu perfil'),
    TipoAviso('momento', 'Momento Caudal', 'Una vez al día, a una hora sorpresa: comparte lo que suena'),
    TipoAviso('juegos', 'Juegos', 'Retos de Adivina la canción, partidas de tus grupos, duelos por votar e insignias'),
    TipoAviso('musica', 'Música nueva',
        'Cuando alguien que sigues o un amigo sube música a la comunidad, y un resumen al día'),
  ];

  /// «Avisos al instante» (apagado hasta que la persona lo enciende).
  static const instante = TipoAviso('instante', 'Avisos al instante', 'Te avisa al momento, aunque Caudal esté cerrada',
      defecto: false);

  /// La clave en shared_preferences (lo nativo la lee como `flutter.caudal_notif_CLAVE`).
  static String clave(String tipo) => 'caudal_notif_$tipo';

  static bool _defecto(String tipo) =>
      tipo == instante.clave ? instante.defecto : tipos.firstWhere((t) => t.clave == tipo, orElse: () => tipos.first).defecto;

  static Future<bool> leer(String tipo) async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(clave(tipo)) ?? _defecto(tipo);
  }

  static Future<Map<String, bool>> todos() async {
    final p = await SharedPreferences.getInstance();
    return {
      for (final t in [...tipos, instante]) t.clave: p.getBool(clave(t.clave)) ?? t.defecto,
    };
  }

  static Future<void> guardar(String tipo, bool valor) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(clave(tipo), valor);
  }
}

/// Lo que dice el teléfono sobre los permisos que hacen falta para avisar al instante.
class EstadoAvisos {
  const EstadoAvisos({
    this.notificaciones = false,
    this.bateria = false,
    this.fabricante = '',
    this.disponible = false,
    this.corriendo = false,
    this.conectada = false,
  });

  /// Caudal puede mostrar notificaciones.
  final bool notificaciones;

  /// Caudal no tiene la restricción de batería (puede seguir de fondo).
  final bool bateria;
  final String fabricante;

  /// Esta versión trae «Avisos al instante» (la de la tienda no).
  final bool disponible;

  /// El servicio está encendido ahora.
  final bool corriendo;

  /// La conexión con el servidor está abierta ahora.
  final bool conectada;

  /// Marcas que, además, tienen su propio «Inicio automático» o ahorro de batería que corta apps.
  bool get marcaEstricta => GuiaInstante.necesitaInicio(fabricante);

  factory EstadoAvisos.desde(Object? v) {
    final m = v is Map ? v : const {};
    return EstadoAvisos(
      notificaciones: m['notificaciones'] == true,
      bateria: m['bateria'] == true,
      fabricante: '${m['fabricante'] ?? ''}',
      disponible: m['disponible'] == true,
      corriendo: m['corriendo'] == true,
      conectada: m['conectada'] == true,
    );
  }
}

/// Un mensaje reciente de la conversación que trae el aviso (del más viejo al más nuevo).
class MensajeReciente {
  const MensajeReciente({required this.autor, required this.texto, this.fotoUrl = '', this.ms = 0});
  final String autor;
  final String texto;
  final String fotoUrl;
  final int ms;

  factory MensajeReciente.desde(Map m) => MensajeReciente(
        autor: '${m['autor'] ?? ''}',
        texto: '${m['texto'] ?? ''}',
        fotoUrl: '${m['foto_url'] ?? ''}',
        ms: m['ms'] is num ? (m['ms'] as num).toInt() : int.tryParse('${m['ms'] ?? ''}') ?? 0,
      );
}

/// Un aviso que llega con la app a la vista.
class AvisoApp {
  const AvisoApp({
    required this.tipo,
    required this.titulo,
    required this.texto,
    required this.enlace,
    this.nombre = '',
    this.usuario = '',
    this.fotoUrl = '',
    this.convTipo = '',
    this.convId = '',
    this.esGrupo = false,
    this.recientes = const [],
  });
  final String tipo;
  final String titulo;
  final String texto;
  final String enlace;

  /// La persona (o el nombre del grupo) y su foto; vacíos si lo nativo es viejo.
  final String nombre;
  final String usuario;
  final String fotoUrl;

  /// La conversación para responder desde el aviso: 'chat' | 'grupo' | ''.
  final String convTipo;
  final String convId;
  final bool esGrupo;
  final List<MensajeReciente> recientes;

  factory AvisoApp.desde(Map m) {
    final r = m['recientes'];
    final convTipo = '${m['conv_tipo'] ?? ''}';
    return AvisoApp(
      tipo: '${m['tipo'] ?? ''}',
      titulo: '${m['titulo'] ?? ''}',
      texto: '${m['texto'] ?? ''}',
      enlace: '${m['enlace'] ?? ''}',
      nombre: '${m['nombre'] ?? ''}',
      usuario: '${m['usuario'] ?? ''}',
      fotoUrl: '${m['foto_url'] ?? ''}',
      convTipo: convTipo,
      convId: '${m['conv_id'] ?? ''}',
      esGrupo: m['es_grupo'] == true || convTipo == 'grupo',
      recientes: [if (r is List) for (final x in r) if (x is Map) MensajeReciente.desde(x)],
    );
  }

  /// ¿Es un mensaje de un chat o de un grupo?
  bool get esMensaje => tipo == 'mensaje' || tipo == 'grupo' || tipo == 'mencion';

  /// Se puede responder desde el aviso (sabemos a qué chat o grupo).
  bool get respondible => esMensaje && (convTipo == 'chat' || convTipo == 'grupo') && convId.isNotEmpty;

  /// El último mensaje (si lo nativo mandó los recientes).
  MensajeReciente? get ultimo => recientes.isEmpty ? null : recientes.last;

  /// Una línea: «Ana · hola» o el título solo.
  String get linea {
    if (esMensaje) {
      return texto.isEmpty ? titulo : '$titulo · $texto';
    }
    return titulo;
  }

  /// La cabecera del aviso grande: el nombre, o «Grupo · Autor» en grupos.
  String get cabecera {
    if (esGrupo && esMensaje) {
      final grupo = nombre.isNotEmpty ? nombre : titulo;
      final autor = ultimo?.autor ?? '';
      return autor.isEmpty ? grupo : '$grupo · $autor';
    }
    if (tipo == 'mensaje') return nombre.isNotEmpty ? nombre : titulo;
    return titulo;
  }

  /// El cuerpo del aviso grande: el último mensaje (sin «Autor:» en grupos), o el texto.
  String get cuerpo {
    final u = ultimo;
    if (esMensaje && u != null && u.texto.isNotEmpty) return u.texto;
    return texto;
  }

  /// La foto que va en el aviso: en grupos, la del autor del último mensaje.
  String get foto => esGrupo ? (ultimo?.fotoUrl ?? fotoUrl) : fotoUrl;

  /// El nombre para la inicial del avatar.
  String get nombreFoto => esGrupo ? (ultimo?.autor ?? nombre) : (nombre.isNotEmpty ? nombre : titulo);
}

/// El canal con lo nativo. Fuera de Android no hace nada.
class Novedades {
  Novedades._();

  static const _canal = MethodChannel('caudal/novedades');
  static const _energia = MethodChannel('caudal/energia');
  static bool _iniciado = false;

  static bool get soportado => !kIsWeb && Plataforma.esAndroid;

  /// Lo pone el armazón: muestra los avisos dentro de la app. Devuelve false si no pudo (entonces salen
  /// como notificación de Android).
  static bool Function(List<AvisoApp>)? mostrar;

  /// Sube cada vez que llega un mensaje nuevo (de un chat o de un grupo): el botón de mensajes de Inicio
  /// lo escucha para poner al día su número en el acto, sin esperar a su sondeo.
  static final ValueNotifier<int> pulsoMensajes = ValueNotifier<int>(0);

  /// Sube cuando llega el aviso del Momento Caudal: la tarjeta de Inicio se pone al día en el acto.
  static final ValueNotifier<int> pulsoMomento = ValueNotifier<int>(0);

  static void iniciar() {
    if (!soportado || _iniciado) return;
    _iniciado = true;
    _canal.setMethodCallHandler((llamada) async {
      if (llamada.method == 'novedad') {
        final l = [for (final x in (llamada.arguments as List? ?? const [])) if (x is Map) AvisoApp.desde(x)];
        if (l.any((a) => a.tipo == 'mensaje' || a.tipo == 'grupo' || a.tipo == 'mencion')) pulsoMensajes.value++;
        if (l.any((a) => a.tipo == 'momento')) pulsoMomento.value++;
        final m = mostrar;
        if (m == null || l.isEmpty || !VidaApp.primerPlano.value) return false;
        return m(l);
      }
      return null;
    });
    VidaApp.primerPlano.addListener(_vida);
    _vida();
  }

  static void _vida() => unawaited(_llamar('vida', VidaApp.primerPlano.value));

  static Future<Object?> _llamar(String metodo, [Object? datos]) async {
    if (!soportado) return null;
    try {
      return await _canal.invokeMethod<Object?>(metodo, datos);
    } catch (_) {
      return null;
    }
  }

  static Future<EstadoAvisos?> estado() async {
    if (!soportado) return null;
    final v = await _llamar('estado');
    return v == null ? null : EstadoAvisos.desde(v);
  }

  static Future<void> revisar() => _llamar('revisar');

  /// Enciende o apaga «Avisos al instante» (guarda el ajuste y arranca o para el servicio).
  static Future<void> instante(bool si) async {
    await AjustesNotificaciones.guardar(AjustesNotificaciones.instante.clave, si);
    await _llamar('instante', si);
  }

  /// Se inició ([abierta]) o cerró sesión: la conexión y el servicio se ponen al día. Al cerrar sesión se
  /// apaga «Avisos al instante» y se olvida lo ya avisado de esa cuenta.
  static Future<void> sesion({required bool abierta}) async {
    if (!abierta) await AjustesNotificaciones.guardar(AjustesNotificaciones.instante.clave, false);
    await _llamar('sesion', abierta);
  }

  static Future<void> pedirNotificaciones() => _llamar('pedirNotificaciones');

  /// La pregunta de Android para quitar la restricción de batería (Energia.kt).
  static Future<void> pedirBateria() async {
    if (!soportado) return;
    try {
      await _energia.invokeMethod<void>('pedirSinRestriccion');
    } catch (_) {}
  }

  static Future<void> abrirInicioAutomatico() => _llamar('abrirInicioAutomatico');
}

/// A dónde lleva tocar un aviso: caudal://aviso?ir=chat&chat=...&usuario=...
class DestinoAviso {
  const DestinoAviso(this.ir, [this.datos = const {}]);
  final String ir; // chat, solicitudes, perfil, mural, grupo, etiqueta, seguidor, seguidores, jugar, momento, emisora, musica, ajustes
  final Map<String, String> datos;

  static DestinoAviso? leer(String enlace) {
    final t = enlace.trim();
    if (!t.toLowerCase().startsWith('caudal://aviso')) return null;
    final u = Uri.tryParse(t);
    if (u == null) return null;
    final ir = u.queryParameters['ir'] ?? '';
    if (ir.isEmpty) return null;
    return DestinoAviso(ir, Map.of(u.queryParameters)..remove('ir'));
  }
}

/// Qué enseñar de la guía de «Avisos al instante».
enum ModoGuia {
  /// la guía entera (el modo está apagado)
  completa,

  /// el modo está encendido pero le falta un permiso: aviso suave «pausados — Arreglar»
  pausado,
}

/// Un paso de la guía.
enum PasoGuia { notificaciones, bateria, inicio }

class GuiaInstante {
  GuiaInstante._();

  static const claveVeces = 'guia_instante_ahora_no';
  static const claveHasta = 'guia_instante_hasta';
  static const claveInicio = 'guia_instante_inicio_hecho';
  static const claveAperturas = 'guia_instante_aperturas';
  static const espera = Duration(days: 7);
  static const tope = 3;

  /// Marcas con su propio «Inicio automático» o ahorro agresivo.
  static bool necesitaInicio(String fabricante) {
    final f = fabricante.toLowerCase();
    return const ['xiaomi', 'redmi', 'poco', 'huawei', 'honor', 'oppo', 'realme', 'oneplus', 'vivo', 'iqoo', 'samsung']
        .any(f.contains);
  }

  /// Los pasos que tocan en este teléfono, en orden.
  static List<PasoGuia> pasos(EstadoAvisos e) =>
      [PasoGuia.notificaciones, PasoGuia.bateria, if (e.marcaEstricta) PasoGuia.inicio];

  static bool hecho(PasoGuia p, EstadoAvisos e, {required bool inicioHecho}) => switch (p) {
        PasoGuia.notificaciones => e.notificaciones,
        PasoGuia.bateria => e.bateria,
        PasoGuia.inicio => inicioHecho,
      };

  /// Lo que falta. El «Inicio automático» no se puede leer: cuenta como hecho cuando la persona dice que sí.
  static List<PasoGuia> faltan(EstadoAvisos e, {required bool inicioHecho}) =>
      [for (final p in pasos(e)) if (!hecho(p, e, inicioHecho: inicioHecho)) p];

  /// «Activar» se puede tocar cuando lo que se puede comprobar está listo.
  static bool listo(EstadoAvisos e) => e.notificaciones && e.bateria;

  /// ¿Toca enseñar algo al abrir? null = nada.
  static ModoGuia? queMostrar({
    required EstadoAvisos estado,
    required bool instante,
    required int vecesAhoraNo,
    required DateTime? hasta,
    required DateTime ahora,
  }) {
    if (!estado.disponible) return null;
    if (instante) return listo(estado) ? null : ModoGuia.pausado;
    if (vecesAhoraNo >= tope) return null;
    if (hasta != null && ahora.isBefore(hasta)) return null;
    return ModoGuia.completa;
  }

  /// «Ahora no»: no vuelve en 7 días; a la tercera, ya no sale sola.
  static Future<void> ahoraNo({DateTime? ahora}) async {
    final p = await SharedPreferences.getInstance();
    await p.setInt(claveVeces, (p.getInt(claveVeces) ?? 0) + 1);
    await p.setString(claveHasta, (ahora ?? DateTime.now()).add(espera).toIso8601String());
  }

  static Future<bool> inicioHecho() async => (await SharedPreferences.getInstance()).getBool(claveInicio) ?? false;

  static Future<void> marcarInicio(bool si) async =>
      (await SharedPreferences.getInstance()).setBool(claveInicio, si);

  /// Lo que hay guardado para decidir (veces «Ahora no» y hasta cuándo esperar).
  static Future<(int, DateTime?)> recuerdo() async {
    final p = await SharedPreferences.getInstance();
    return (p.getInt(claveVeces) ?? 0, DateTime.tryParse(p.getString(claveHasta) ?? ''));
  }

  /// Cuenta una apertura de la app y dice si es la primera de todas (ese día no se enseña nada).
  static Future<bool> primeraApertura() async {
    final p = await SharedPreferences.getInstance();
    final n = p.getInt(claveAperturas) ?? 0;
    if (n < 5) await p.setInt(claveAperturas, n + 1);
    return n == 0;
  }
}
