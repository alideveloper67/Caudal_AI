// La fila de notas de los amigos (como las notas de Instagram): la mía primero (o «+ Tu nota») y
// después las de mis amigos, cada una como burbuja sobre su foto. Va arriba en Inicio y en Amigos.
// En Inicio, además, el aviso de la semana: «Esta semana 3 personas vieron tu perfil…».

import 'package:flutter/material.dart';

import '../../nucleo/perfil_social.dart';
import '../comunes.dart';
import '../servicios.dart';
import '../tema.dart';
import 'perfil_comun.dart';
import 'perfil_pagina.dart';
import 'perfil_social_ui.dart';

/// La fila de burbujas. Con [notas] ya cargadas (pruebas) no pide nada.
class FilaNotas extends StatefulWidget {
  const FilaNotas({super.key, this.api, this.notas, this.miNombre = '', this.miFoto = '', this.mostrarVacia = false,
      this.relleno = const EdgeInsets.symmetric(horizontal: Esp.lado)});

  final PerfilSocialApi? api;
  final List<NotaMusical>? notas;
  final String miNombre;
  final String miFoto;

  /// Sin notas de amigos: ¿se enseña igual (solo con mi «+ Tu nota»)?
  final bool mostrarVacia;
  final EdgeInsets relleno;

  @override
  State<FilaNotas> createState() => _FilaNotasState();
}

class _FilaNotasState extends State<FilaNotas> {
  late List<NotaMusical>? _notas = widget.notas;

  @override
  void initState() {
    super.initState();
    if (_notas == null) _cargar();
  }

  @override
  void didUpdateWidget(FilaNotas old) {
    super.didUpdateWidget(old);
    if (widget.notas != null && !identical(widget.notas, old.notas)) _notas = widget.notas;
  }

  Future<void> _cargar() async {
    final api = widget.api;
    if (api == null) return;
    try {
      final n = await api.notasAmigos();
      if (mounted) setState(() => _notas = n);
    } catch (_) {}
  }

  Future<void> _publicar() async {
    final api = widget.api;
    if (api == null) return;
    final n = await publicarNota(context, api);
    if (n != null && mounted) {
      Caudal.leer(context).avisar('Tu nota ya está arriba de tu foto durante 24 horas.');
      _cargar();
    }
  }

  void _ver(NotaMusical n) {
    final api = widget.api;
    if (api == null) return;
    final autor = n.autor;
    verNota(context, api, n,
        usuario: autor?.usuario ?? '',
        nombre: autor?.visible ?? '',
        puedeReaccionar: !n.esMia,
        alCambiar: (_) => _cargar());
  }

  @override
  Widget build(BuildContext context) {
    final notas = _notas;
    if (notas == null) return const SizedBox.shrink();
    final mia = notas.where((n) => n.esMia).firstOrNull;
    final ajenas = notas.where((n) => !n.esMia).toList();
    if (ajenas.isEmpty && !widget.mostrarVacia) return const SizedBox.shrink();
    return SizedBox(
      height: 158,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: widget.relleno,
        children: [
          _Persona(
            nombre: 'Tu nota',
            foto: mia?.autor?.fotoUrl ?? widget.miFoto,
            iniciales: widget.miNombre,
            nota: mia,
            invitar: mia == null,
            alPulsar: mia == null ? _publicar : () => _ver(mia),
          ),
          for (final (i, n) in ajenas.indexed)
            Entrada(
              indice: i,
              child: _Persona(
                nombre: n.autor?.visible ?? '',
                foto: n.autor?.fotoUrl ?? '',
                iniciales: n.autor?.visible ?? '',
                marco: n.autor?.marco ?? 'ninguno',
                nota: n,
                alPulsar: () => _ver(n),
                alAbrirPerfil: n.autor == null ? null : () => abrirPerfil(context, n.autor!.usuario),
              ),
            ),
        ],
      ),
    );
  }
}

class _Persona extends StatelessWidget {
  const _Persona({
    required this.nombre,
    required this.foto,
    required this.iniciales,
    required this.alPulsar,
    this.nota,
    this.invitar = false,
    this.marco = 'ninguno',
    this.alAbrirPerfil,
  });

  final String nombre;
  final String foto;
  final String iniciales;
  final NotaMusical? nota;
  final bool invitar;
  final String marco;
  final VoidCallback alPulsar;
  final VoidCallback? alAbrirPerfil;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 96,
        child: Column(children: [
          SizedBox(
            height: 62,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: BurbujaNota(nota: nota, invitar: invitar, alPulsar: alPulsar, ancho: 92),
            ),
          ),
          GestureDetector(
            onTap: alPulsar,
            onLongPress: alAbrirPerfil,
            child: Stack(clipBehavior: Clip.none, children: [
              AvatarPerfil(nombre: iniciales.isEmpty ? '?' : iniciales, fotoUrl: foto, radio: 30, marco: marco),
              if (nota != null && nota!.miReaccion != null)
                Positioned(right: -4, bottom: -2, child: Text(nota!.miReaccion!, style: const TextStyle(fontSize: 18))),
            ]),
          ),
          const SizedBox(height: 5),
          Text(nombre, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: C.texto2)),
        ]),
      );
}

/// Lo de Inicio: el aviso de la semana (una vez por semana, solo si pasó algo) y la fila de notas de
/// mis amigos (solo si alguno tiene una). Sin sesión o sin nada que decir, no ocupa lugar.
class PerfilSocialInicio extends StatefulWidget {
  const PerfilSocialInicio({super.key});

  @override
  State<PerfilSocialInicio> createState() => _PerfilSocialInicioState();
}

class _PerfilSocialInicioState extends State<PerfilSocialInicio> {
  PerfilSocialApi? _api;
  ActividadPerfil? _semana;
  String _cuenta = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final sesion = Caudal.leer(context).cuenta.sesion;
    final cuenta = sesion == null || sesion.acceso.isEmpty ? '' : sesion.userId;
    if (cuenta == _cuenta) return;
    _cuenta = cuenta;
    _api = cuenta.isEmpty ? null : PerfilSocialApi.de(sesion!);
    _semana = null;
    if (_api != null) _avisoSemanal();
  }

  Future<void> _avisoSemanal() async {
    final api = _api;
    if (api == null) return;
    try {
      final a = await api.actividad(dias: 7);
      if (a == null || !a.hayAlgo || !mounted) return;
      if (!await PreferenciasPerfilSocial.tocaResumen(_cuenta, DateTime.now())) return;
      if (mounted) setState(() => _semana = a);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final api = _api;
    if (api == null) return const SizedBox.shrink();
    final semana = _semana;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      AnimatedSize(
        duration: Mov.normal,
        curve: Mov.curva,
        child: semana == null
            ? const SizedBox(width: double.infinity)
            : AvisoSemanaPerfil(
                actividad: semana,
                alAbrir: () {
                  setState(() => _semana = null);
                  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PerfilPagina()));
                },
                alCerrar: () => setState(() => _semana = null),
              ),
      ),
      FilaNotas(key: ValueKey(_cuenta), api: api, miNombre: Caudal.leer(context).cuenta.usuario),
    ]);
  }
}

/// «Esta semana 3 personas vieron tu perfil y a 2 les gustó tu nota.»
class AvisoSemanaPerfil extends StatelessWidget {
  const AvisoSemanaPerfil({super.key, required this.actividad, this.alAbrir, this.alCerrar});
  final ActividadPerfil actividad;
  final VoidCallback? alAbrir;
  final VoidCallback? alCerrar;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.s, Esp.lado, Esp.s),
        child: Pulsable(
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: alAbrir,
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                gradient: LinearGradient(colors: [C.acento.withValues(alpha: 0.22), C.violeta.withValues(alpha: 0.18)]),
                border: Border.all(color: C.acento.withValues(alpha: 0.35)),
              ),
              child: Row(children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: C.acento.withValues(alpha: 0.2)),
                  child: Icon(Icons.auto_graph_rounded, color: C.acento),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Tu perfil esta semana', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: C.texto2)),
                    const SizedBox(height: 2),
                    Text(actividad.frase, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, height: 1.25)),
                  ]),
                ),
                if (alCerrar != null)
                  IconButton(tooltip: 'Cerrar', icon: const Icon(Icons.close_rounded, size: 20), onPressed: alCerrar),
              ]),
            ),
          ),
        ),
      );
}
