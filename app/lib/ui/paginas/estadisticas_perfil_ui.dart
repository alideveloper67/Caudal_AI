import 'package:flutter/material.dart';

import '../../nucleo/coleccion.dart' show Json;
import '../../nucleo/estadisticas_perfil.dart';
import '../../nucleo/nube.dart';
import '../comunes.dart';
import '../servicios.dart';
import '../tema.dart';
import 'perfil_comun.dart' show AvatarPerfil, abrirPerfil;

/// «Su música esta semana» (supabase/estadisticas_perfil.sql): una sola tarjeta compacta con la frase
/// grande («Lleva 3 días seguidos escuchando a Bad Bunny»), los minutos de cada día, la canción de la
/// semana y unas pastillas (hora favorita, racha, géneros). Tocar la frase o la canción la pone a sonar.
///
/// Si no se puede ver (el ajuste de la otra persona, bloqueos, menores) o no escuchó nada esta semana,
/// no ocupa lugar. En el propio se ve siempre, con quién la ve y el botón para cambiarlo.
class SeccionEstadisticasPerfil extends StatefulWidget {
  const SeccionEstadisticasPerfil({
    super.key,
    required this.usuario,
    required this.propio,
    this.color,
    this.api,
    this.datos,
  });

  final String usuario;
  final bool propio;
  final Color? color;

  /// De dónde se pide (por defecto, con la sesión de la cuenta).
  final EstadisticasApi? api;

  /// Para pruebas: lo ya cargado (no se pide nada).
  final EstadisticasPerfil? datos;

  @override
  State<SeccionEstadisticasPerfil> createState() => _SeccionEstadisticasPerfilState();
}

class _SeccionEstadisticasPerfilState extends State<SeccionEstadisticasPerfil> {
  EstadisticasPerfil? _e;
  EstadisticasApi? _api;

  @override
  void initState() {
    super.initState();
    _e = widget.datos;
    if (widget.datos == null) WidgetsBinding.instance.addPostFrameCallback((_) => _cargar());
  }

  Future<void> _cargar() async {
    _api = widget.api;
    if (_api == null) {
      final s = Caudal.leer(context).cuenta.sesion;
      if (s == null || s.acceso.isEmpty) return;
      _api = EstadisticasApi.de(s);
    }
    try {
      final e = await _api!.de(widget.usuario);
      if (mounted) setState(() => _e = e);
    } catch (_) {
      // sin conexión: la sección simplemente no aparece
    }
  }

  void _sonar(Json? c) {
    if (c == null) return;
    Caudal.leer(context).reproducirPista(context, pistaDeEstadistica(c));
  }

  Future<void> _cambiarNivel() async {
    final api = _api;
    final e = _e;
    if (api == null || e?.ajuste == null) return;
    final nuevo = await elegirNivelEstadisticas(context, api, e!.ajuste!);
    if (nuevo != null && mounted) {
      setState(() => _e = _conAjuste(e, nuevo));
    }
  }

  EstadisticasPerfil _conAjuste(EstadisticasPerfil e, AjusteEstadisticas a) => EstadisticasPerfil(
        esMio: e.esMio, sonando: e.sonando, minutos: e.minutos, minutosAnterior: e.minutosAnterior,
        escuchas: e.escuchas, canciones: e.canciones, artistas: e.artistas, dias: e.dias, artista: e.artista,
        cancion: e.cancion, vecesCancion: e.vecesCancion, rachaArtista: e.rachaArtista, rachaDias: e.rachaDias,
        hora: e.hora, generos: e.generos, ajuste: a);

  @override
  Widget build(BuildContext context) {
    final e = _e;
    if (e == null) return const SizedBox.shrink();
    if (!e.hayAlgo && !widget.propio) return const SizedBox.shrink();
    final color = widget.color ?? C.acento;
    return Padding(
      padding: const EdgeInsets.only(top: Esp.entreSecciones - 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Esp.lado, 0, Esp.lado, 10),
          child: Semantics(
            header: true,
            child: Text(widget.propio ? 'Tu música esta semana' : 'Su música esta semana', style: estiloTituloSeccion),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Esp.lado),
          child: e.hayAlgo
              ? TarjetaSemana(datos: e, color: color, propio: widget.propio, alSonar: _sonar)
              : _SinNada(color: color),
        ),
        if (widget.propio && e.ajuste != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.xs, Esp.s, 0),
            child: Row(children: [
              const Icon(Icons.visibility_outlined, size: 16, color: C.texto3),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                    e.ajuste!.nivel == NivelEstadisticas.nadie
                        ? 'Solo tú ves esta parte.'
                        : 'La ven: ${e.ajuste!.menor && e.ajuste!.nivel.index > NivelEstadisticas.amigos.index ? 'tus amigos' : e.ajuste!.nivel.nombre.toLowerCase()}.',
                    style: estiloDetalle),
              ),
              TextButton(onPressed: _cambiarNivel, child: const Text('Cambiar')),
            ]),
          ),
      ]),
    );
  }
}

class _SinNada extends StatelessWidget {
  const _SinNada({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(Esp.l),
        decoration: BoxDecoration(
          color: C.superficie,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: C.borde),
        ),
        child: Row(children: [
          Icon(Icons.graphic_eq_rounded, color: color),
          const SizedBox(width: Esp.m),
          const Expanded(
            child: Text('Esta semana aún no hay música que contar. Lo que escuches de YouTube o de la Comunidad '
                'aparecerá aquí (tus archivos nunca).', style: estiloSecundario),
          ),
        ]),
      );
}

/// La tarjeta de la semana (también la usa la prueba de pantalla).
class TarjetaSemana extends StatelessWidget {
  const TarjetaSemana({super.key, required this.datos, required this.color, this.propio = false, this.alSonar});

  final EstadisticasPerfil datos;
  final Color color;
  final bool propio;
  final void Function(Json? cancion)? alSonar;

  @override
  Widget build(BuildContext context) {
    final e = datos;
    final frase = e.fraseDestacada(propio: propio);
    final destacada = e.cancionDestacada;
    final pastillas = <(IconData, String)>[
      if (e.hora != null) (Icons.schedule_rounded, 'Sobre ${TextosEstadisticas.hora(e.hora!)}'),
      if (e.rachaDias >= 2) (Icons.local_fire_department_rounded, '${e.rachaDias} días seguidos con música'),
      for (final g in e.generos.take(2)) (Icons.album_rounded, g.nombre),
    ];
    final cancionAparte = e.cancion != null && _clave(e.cancion) != _clave(destacada);

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: C.superficie,
        border: Border.all(color: color.withValues(alpha: 0.28)),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [color.withValues(alpha: 0.20), C.superficie, C.superficie],
          stops: const [0, 0.55, 1],
        ),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // ---- la frase grande
        if (frase.isNotEmpty)
          _Tocable(
            etiqueta: '$frase. Tocar para escuchar',
            alTocar: destacada == null || alSonar == null ? null : () => alSonar!(destacada),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Esp.l, Esp.l, Esp.m, Esp.m),
              child: Row(children: [
                Portada(url: portadaDeEstadistica(destacada), lado: 58, radio: 12),
                const SizedBox(width: Esp.m),
                Expanded(child: _FraseResaltada(frase: frase, resaltar: e.artistaDestacado, color: color)),
                if (destacada != null) ...[
                  const SizedBox(width: Esp.s),
                  Icon(Icons.play_circle_fill_rounded, size: 34, color: color),
                ],
              ]),
            ),
          ),
        // ---- minutos de la semana y los 7 días
        Padding(
          padding: const EdgeInsets.fromLTRB(Esp.l, Esp.xs, Esp.l, Esp.m),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(
              flex: 5,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(TextosEstadisticas.minutos(e.minutos),
                    style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: -0.4, height: 1.1)),
                const SizedBox(height: 2),
                Text(_textoCambio(e), style: estiloSubTarjeta),
              ]),
            ),
            const SizedBox(width: Esp.m),
            Expanded(flex: 6, child: GraficoDias(dias: e.dias, color: color)),
          ]),
        ),
        // ---- la canción de la semana (si no es la misma de arriba)
        if (cancionAparte) ...[
          Divider(height: 1, color: C.borde),
          _Tocable(
            etiqueta: 'Canción de la semana: ${e.cancion!['titulo']}. Tocar para escuchar',
            alTocar: alSonar == null ? null : () => alSonar!(e.cancion),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Esp.l, vertical: Esp.s + 2),
              child: Row(children: [
                Portada(url: portadaDeEstadistica(e.cancion), lado: 40, radio: 8),
                const SizedBox(width: Esp.m),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Canción de la semana', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: color)),
                    Text('${e.cancion!['titulo']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloTituloTarjeta),
                  ]),
                ),
                if (e.vecesCancion > 1)
                  Text('${e.vecesCancion} veces', style: estiloDetalle),
                const SizedBox(width: Esp.s),
                const Icon(Icons.play_arrow_rounded, color: C.texto2),
              ]),
            ),
          ),
        ],
        // ---- pastillas
        if (pastillas.isNotEmpty) ...[
          Divider(height: 1, color: C.borde),
          Padding(
            padding: const EdgeInsets.fromLTRB(Esp.l, Esp.m, Esp.l, Esp.m),
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              for (final (icono, texto) in pastillas) _Pastilla(icono: icono, texto: texto, color: color),
            ]),
          ),
        ],
      ]),
    );
  }

  static String _clave(Json? c) => c == null ? '' : '${c['clave'] ?? c['video_id'] ?? ''}';

  static String _textoCambio(EstadisticasPerfil e) {
    final c = e.cambio;
    if (c == null) return e.minutosAnterior == 0 ? 'de música esta semana' : 'esta semana';
    if (c == 0) return 'lo mismo que la semana pasada';
    return c > 0 ? '$c % más que la semana pasada' : '${-c} % menos que la semana pasada';
  }
}

class _Tocable extends StatelessWidget {
  const _Tocable({required this.child, required this.etiqueta, this.alTocar});
  final Widget child;
  final String etiqueta;
  final VoidCallback? alTocar;

  @override
  Widget build(BuildContext context) => Semantics(
        button: alTocar != null,
        label: etiqueta,
        excludeSemantics: true,
        child: Material(
          color: Colors.transparent,
          child: InkWell(onTap: alTocar, child: child),
        ),
      );
}

/// La frase con el nombre del artista en el color del perfil.
class _FraseResaltada extends StatelessWidget {
  const _FraseResaltada({required this.frase, required this.resaltar, required this.color});
  final String frase;
  final String resaltar;
  final Color color;

  @override
  Widget build(BuildContext context) {
    const base = TextStyle(fontSize: 17, fontWeight: FontWeight.w800, height: 1.22, letterSpacing: -0.2, color: C.texto);
    final i = resaltar.isEmpty ? -1 : frase.lastIndexOf(resaltar);
    if (i < 0) return Text(frase, maxLines: 3, overflow: TextOverflow.ellipsis, style: base);
    return Text.rich(
      TextSpan(style: base, children: [
        TextSpan(text: frase.substring(0, i)),
        TextSpan(text: resaltar, style: TextStyle(color: Color.lerp(color, Colors.white, 0.25), fontWeight: FontWeight.w900)),
        TextSpan(text: frase.substring(i + resaltar.length)),
      ]),
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
    );
  }
}

class _Pastilla extends StatelessWidget {
  const _Pastilla({required this.icono, required this.texto, required this.color});
  final IconData icono;
  final String texto;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: C.superficie2,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icono, size: 14, color: color),
          const SizedBox(width: 5),
          Text(texto, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: C.texto2)),
        ]),
      );
}

/// Siete barritas (minutos de cada día, el de hoy en el color del perfil) con la inicial del día.
class GraficoDias extends StatelessWidget {
  const GraficoDias({super.key, required this.dias, required this.color, this.alto = 46});
  final List<DiaMusica> dias;
  final Color color;
  final double alto;

  @override
  Widget build(BuildContext context) {
    if (dias.isEmpty) return SizedBox(height: alto);
    final maximo = dias.fold<int>(1, (m, d) => d.minutos > m ? d.minutos : m);
    final quieto = MediaQuery.of(context).disableAnimations;
    final resumen = [
      for (final d in dias) '${TextosEstadisticas.nombresDia[d.dia.weekday - 1]}: ${TextosEstadisticas.minutos(d.minutos)}'
    ].join(', ');
    return Semantics(
      label: 'Minutos por día. $resumen',
      excludeSemantics: true,
      child: SizedBox(
        height: alto + 16,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (final (i, d) in dias.indexed)
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: quieto ? 1 : 0, end: 1),
                  duration: quieto ? Duration.zero : Mov.entrada + Duration(milliseconds: 40 * i),
                  curve: Mov.curvaEntrada,
                  builder: (_, t, _) => Container(
                    width: 9,
                    height: (d.minutos <= 0 ? 3.0 : 6 + (alto - 6) * d.minutos / maximo) * t,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(5),
                      color: d.minutos <= 0
                          ? C.superficie3
                          : (i == dias.length - 1 ? color : color.withValues(alpha: 0.45)),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(TextosEstadisticas.inicialDia(d.dia),
                    style: TextStyle(
                        fontSize: 10,
                        height: 1,
                        fontWeight: i == dias.length - 1 ? FontWeight.w900 : FontWeight.w600,
                        color: i == dias.length - 1 ? C.texto : C.texto3)),
              ]),
            ),
        ]),
      ),
    );
  }
}

// ============================================================ el ajuste

/// La hoja para elegir quién ve tus estadísticas. Devuelve el ajuste guardado (o null si no cambió).
Future<AjusteEstadisticas?> elegirNivelEstadisticas(
    BuildContext context, EstadisticasApi api, AjusteEstadisticas actual) async {
  final elegido = await showModalBottomSheet<NivelEstadisticas>(
    context: context,
    showDragHandle: true,
    backgroundColor: C.panel,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(Esp.xl, 0, Esp.xl, Esp.xs),
          child: Text('¿Quién ve tu música de la semana?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(Esp.xl, 0, Esp.xl, Esp.s),
          child: Text('Tu artista y tu canción de la semana, tus rachas, tus minutos y tu hora favorita. '
              'Tú siempre las ves. Tus archivos nunca cuentan.', style: estiloSecundario),
        ),
        RadioGroup<NivelEstadisticas>(
          groupValue: actual.nivel,
          onChanged: (v) => Navigator.of(ctx).pop(v),
          child: Column(children: [
            for (final n in NivelEstadisticas.values)
              RadioListTile<NivelEstadisticas>(
                value: n,
                title: Text(n.nombre),
                subtitle: Text(
                    AjusteEstadisticas(nivel: n, menor: actual.menor).explicacion,
                    style: estiloSecundario),
              ),
          ]),
        ),
        const SizedBox(height: Esp.s),
      ]),
    ),
  );
  if (elegido == null || elegido == actual.nivel || !context.mounted) return null;
  try {
    final r = await api.ajustar(elegido);
    if (context.mounted) {
      Caudal.leer(context).avisar(elegido == NivelEstadisticas.nadie
          ? 'Listo: tu música de la semana ya solo la ves tú.'
          : 'Listo: tu música de la semana la ven ${elegido.nombre.toLowerCase()}.');
    }
    return r ?? AjusteEstadisticas(nivel: elegido, menor: actual.menor);
  } catch (e) {
    if (context.mounted) {
      Caudal.leer(context).avisar(e is ErrorNube && e is! SinConexion
          ? 'No se pudo guardar ese ajuste. Inténtalo en un momento.'
          : 'No se pudo guardar ese ajuste. Revisa tu conexión a internet.');
    }
    return null;
  }
}

/// La fila de Ajustes › Privacidad. Sin cuenta o sin conexión no aparece.
class AjusteEstadisticasPerfil extends StatefulWidget {
  const AjusteEstadisticasPerfil({super.key, this.api});

  /// Para pruebas: de dónde se lee y se guarda.
  final EstadisticasApi? api;

  @override
  State<AjusteEstadisticasPerfil> createState() => _AjusteEstadisticasPerfilState();
}

class _AjusteEstadisticasPerfilState extends State<AjusteEstadisticasPerfil> {
  EstadisticasApi? _api;
  AjusteEstadisticas? _ajuste;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _cargar());
  }

  Future<void> _cargar() async {
    _api = widget.api;
    if (_api == null) {
      final s = Caudal.leer(context).cuenta.sesion;
      if (s == null || s.acceso.isEmpty) return;
      _api = EstadisticasApi.de(s);
    }
    try {
      final a = await _api!.ajuste();
      if (mounted) setState(() => _ajuste = a);
    } catch (_) {
      // sin conexión: no aparece
    }
  }

  Future<void> _elegir() async {
    final api = _api, a = _ajuste;
    if (api == null || a == null) return;
    final r = await elegirNivelEstadisticas(context, api, a);
    if (r != null && mounted) setState(() => _ajuste = r);
  }

  @override
  Widget build(BuildContext context) {
    final a = _ajuste;
    if (a == null) return const SizedBox.shrink();
    return ListTile(
      leading: const Icon(Icons.bar_chart_rounded, color: C.texto2),
      title: const Text('Mostrar mis estadísticas de la semana'),
      subtitle: Text('${a.nivel.nombre} · ${a.explicacion}', style: estiloSecundario),
      trailing: const Icon(Icons.chevron_right_rounded, color: C.texto3),
      onTap: _elegir,
    );
  }
}

// ============================================================ tus amigos esta semana

/// «Tus amigos esta semana»: 3 a 5 frases de amigos, en tarjetitas que se deslizan. Tocar abre su perfil.
/// Sin frases, no ocupa lugar.
class FilaAmigosEstaSemana extends StatefulWidget {
  const FilaAmigosEstaSemana({super.key, required this.api, this.frases});

  final EstadisticasApi api;

  /// Para pruebas: lo ya cargado.
  final List<FraseAmigo>? frases;

  @override
  State<FilaAmigosEstaSemana> createState() => _FilaAmigosEstaSemanaState();
}

class _FilaAmigosEstaSemanaState extends State<FilaAmigosEstaSemana> {
  List<FraseAmigo> _frases = const [];

  @override
  void initState() {
    super.initState();
    if (widget.frases != null) {
      _frases = widget.frases!;
    } else {
      _cargar();
    }
  }

  Future<void> _cargar() async {
    try {
      final f = await widget.api.amigos(limite: 5);
      if (mounted) setState(() => _frases = f);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (_frases.isEmpty) return const SizedBox.shrink();
    final color = C.acento;
    return Padding(
      padding: const EdgeInsets.only(top: Esp.m),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Esp.lado, 0, Esp.lado, Esp.s),
          child: Semantics(
            header: true,
            child: const Text('Tus amigos esta semana', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          ),
        ),
        SizedBox(
          height: 96,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: Esp.lado),
            itemCount: _frases.length,
            separatorBuilder: (_, _) => const SizedBox(width: Esp.s),
            itemBuilder: (context, i) {
              final f = _frases[i];
              return Semantics(
                button: true,
                label: '${f.texto}. Abrir su perfil',
                excludeSemantics: true,
                child: Material(
                  color: C.superficie,
                  borderRadius: BorderRadius.circular(16),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => abrirPerfil(context, f.usuario),
                    child: Container(
                      width: 236,
                      padding: const EdgeInsets.all(Esp.m),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: f.tipo == 'racha' ? color.withValues(alpha: 0.35) : C.borde),
                      ),
                      child: Row(children: [
                        Stack(clipBehavior: Clip.none, children: [
                          AvatarPerfil(nombre: f.visible, fotoUrl: f.fotoUrl, radio: 22),
                          if (f.tipo == 'racha')
                            Positioned(
                              right: -4,
                              bottom: -4,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(999)),
                                child: Text('${f.dias}d',
                                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: C.acentoTexto)),
                              ),
                            ),
                        ]),
                        const SizedBox(width: Esp.m),
                        Expanded(
                          child: Text(f.texto, maxLines: 3, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, height: 1.25)),
                        ),
                      ]),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ]),
    );
  }
}
