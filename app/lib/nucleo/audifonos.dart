/// «Perfil de tus audífonos»: una corrección del sonido para cada modelo, al estilo de AutoEq
/// (filtros paramétricos que acercan el audífono a una respuesta neutra y agradable).
///
/// IMPORTANTE: las curvas de aquí NO son mediciones de cada modelo. Son curvas APROXIMADAS según
/// el tipo de audífono (de botón abierto, intraural inalámbrico con graves subidos, diadema con
/// cancelación de ruido…), hechas a partir de cómo suelen sonar esos tipos frente a una respuesta
/// neutra. Cada modelo usa la de su tipo. Por eso son suaves (pocos dB) y la pantalla lo dice. Si
/// algún día se incorporan mediciones reales, basta con darle al modelo sus propias [BandaEq].
///
/// Lógica pura: sin Flutter ni sistema de audio (se prueba sola).
library;

import 'dart:math' as math;

/// Un filtro de pico (el `equalizer` del motor del teléfono: lo único que trae su libmpv).
class BandaEq {
  const BandaEq(this.hz, this.q, this.db);

  /// Frecuencia central (Hz).
  final double hz;

  /// Ancho como «Q» (más alto = más estrecho).
  final double q;

  /// Ganancia (dB).
  final double db;
}

/// Los tipos de audífono, cada uno con su curva aproximada.
enum TipoAudifono {
  botonAbierto('De botón abierto', 'Sin gomitas: AirPods, EarPods y parecidos'),
  intrauralGraves('Intraural con graves fuertes', 'Inalámbricos con gomitas y mucho bajo'),
  intrauralEquilibrado('Intraural equilibrado', 'Inalámbricos de gama alta con gomitas'),
  diademaGraves('De diadema con graves fuertes', 'Cubren la oreja y realzan el bajo'),
  diademaEquilibrada('De diadema equilibrados', 'Con cancelación de ruido de gama alta'),
  cableIntraural('Con cable, intraurales', 'Los que vienen con el teléfono o genéricos'),
  cableDiadema('Con cable, de diadema', 'Genéricos o de estudio sencillos'),
  bocinaPequena('Bocina Bluetooth pequeña', 'De bolsillo: poco bajo de verdad'),
  bocinaMediana('Bocina Bluetooth mediana', 'Portátiles con más cuerpo');

  const TipoAudifono(this.nombre, this.detalle);
  final String nombre;
  final String detalle;

  /// La curva aproximada del tipo (ver el aviso del principio del archivo).
  List<BandaEq> get curva => switch (this) {
        // les falta el sub-bajo (no sellan la oreja) y suelen tener un pico en los agudos
        TipoAudifono.botonAbierto => const [
            BandaEq(45, 0.6, 4.0),
            BandaEq(130, 0.9, 1.5),
            BandaEq(1000, 1.0, -1.0),
            BandaEq(3500, 2.0, 1.0),
            BandaEq(9000, 2.0, -1.5),
          ],
        // bajo subido, medios hundidos y un pico molesto hacia los 6-7 kHz
        TipoAudifono.intrauralGraves => const [
            BandaEq(60, 0.6, -3.0),
            BandaEq(220, 0.9, -1.5),
            BandaEq(1500, 1.0, 1.0),
            BandaEq(3000, 1.4, 2.0),
            BandaEq(6500, 3.0, -2.5),
            BandaEq(11000, 1.0, 1.5),
          ],
        TipoAudifono.intrauralEquilibrado => const [
            BandaEq(100, 0.7, -1.0),
            BandaEq(2800, 1.5, 1.5),
            BandaEq(7000, 3.0, -1.5),
            BandaEq(12000, 1.0, 1.0),
          ],
        TipoAudifono.diademaGraves => const [
            BandaEq(80, 0.7, -3.0),
            BandaEq(250, 1.0, -2.0),
            BandaEq(1500, 1.2, 1.0),
            BandaEq(3200, 1.5, 3.0),
            BandaEq(8000, 2.5, -2.0),
            BandaEq(12000, 1.2, 2.0),
          ],
        TipoAudifono.diademaEquilibrada => const [
            BandaEq(50, 0.7, 1.0),
            BandaEq(200, 1.0, -1.0),
            BandaEq(3000, 1.5, 1.5),
            BandaEq(6000, 3.0, -1.5),
            BandaEq(10000, 1.2, 1.0),
          ],
        TipoAudifono.cableIntraural => const [
            BandaEq(60, 0.7, -2.0),
            BandaEq(2500, 1.5, 2.5),
            BandaEq(8000, 2.0, -2.0),
          ],
        TipoAudifono.cableDiadema => const [
            BandaEq(100, 0.7, -1.5),
            BandaEq(3000, 1.5, 2.0),
            BandaEq(9000, 2.0, -1.0),
          ],
        // no se les pide bajo que no pueden dar (distorsiona): se cuida el bajo y se aclara la voz
        TipoAudifono.bocinaPequena => const [
            BandaEq(45, 1.0, -4.0),
            BandaEq(150, 1.0, 2.0),
            BandaEq(400, 1.0, -1.0),
            BandaEq(3000, 1.5, 1.0),
            BandaEq(10000, 1.0, 2.0),
          ],
        TipoAudifono.bocinaMediana => const [
            BandaEq(45, 0.8, -2.0),
            BandaEq(120, 1.0, -1.5),
            BandaEq(2500, 1.5, 1.5),
            BandaEq(10000, 1.0, 1.5),
          ],
      };
}

/// Un modelo de la lista. [alias]: cómo se anuncia por Bluetooth (en minúsculas, sin espacios ni
/// signos, como lo deja [normalizarNombre]); gana el alias más largo que aparezca en el nombre.
class ModeloAudifono {
  const ModeloAudifono(this.id, this.marca, this.nombre, this.tipo, {this.alias = const [], this.bandas});

  final String id;
  final String marca;
  final String nombre;
  final TipoAudifono tipo;
  final List<String> alias;

  /// Curva propia (medida) si algún día la hay; si no, la aproximada de su [tipo].
  final List<BandaEq>? bandas;

  List<BandaEq> get curva => bandas ?? tipo.curva;

  /// ¿Su curva es una medición de este modelo? (hoy, ninguna)
  bool get medida => bandas != null;

  String get completo => marca.isEmpty ? nombre : '$marca $nombre';
}

/// Minúsculas, sin tildes, sin espacios ni signos («+» cuenta como «plus»): «Galaxy Buds+ (1A2B)» →
/// «galaxybudsplus1a2b».
String normalizarNombre(String n) {
  const con = 'áàäâãéèëêíìïîóòöôõúùüûñç';
  const sin = 'aaaaaeeeeiiiiooooouuuunc';
  final b = StringBuffer();
  for (final ch in n.toLowerCase().replaceAll('+', 'plus').split('')) {
    final i = con.indexOf(ch);
    final c = i >= 0 ? sin[i] : ch;
    if (RegExp(r'[a-z0-9]').hasMatch(c)) b.write(c);
  }
  return b.toString();
}

/// Los modelos populares en Latinoamérica (curvas aproximadas por tipo, ver el aviso de arriba).
const modelosAudifonos = <ModeloAudifono>[
  // ---- Apple y Beats
  ModeloAudifono('airpods', 'Apple', 'AirPods (2.ª, 3.ª y 4.ª gen.)', TipoAudifono.botonAbierto, alias: ['airpods']),
  ModeloAudifono('airpods_pro', 'Apple', 'AirPods Pro / Pro 2', TipoAudifono.intrauralEquilibrado, alias: ['airpodspro']),
  ModeloAudifono('airpods_max', 'Apple', 'AirPods Max', TipoAudifono.diademaEquilibrada, alias: ['airpodsmax']),
  ModeloAudifono('earpods', 'Apple', 'EarPods (con cable)', TipoAudifono.botonAbierto, alias: ['earpods']),
  ModeloAudifono('beats_studio_buds', 'Beats', 'Studio Buds / Studio Buds+', TipoAudifono.intrauralGraves, alias: ['studiobuds']),
  ModeloAudifono('beats_flex', 'Beats', 'Beats Flex', TipoAudifono.intrauralGraves, alias: ['beatsflex']),
  ModeloAudifono('powerbeats_pro', 'Beats', 'Powerbeats Pro', TipoAudifono.intrauralGraves, alias: ['powerbeatspro']),
  ModeloAudifono('beats_solo', 'Beats', 'Solo 3 / Solo 4', TipoAudifono.diademaGraves, alias: ['beatssolo', 'solo3', 'solo4']),
  ModeloAudifono('beats_studio_pro', 'Beats', 'Studio Pro / Studio3', TipoAudifono.diademaGraves, alias: ['beatsstudiopro', 'beatsstudio3', 'studio3wireless']),
  // ---- Samsung
  ModeloAudifono('galaxy_buds_plus', 'Samsung', 'Galaxy Buds+', TipoAudifono.intrauralEquilibrado, alias: ['galaxybudsplus']),
  ModeloAudifono('galaxy_buds_live', 'Samsung', 'Galaxy Buds Live', TipoAudifono.botonAbierto, alias: ['galaxybudslive', 'budslive']),
  ModeloAudifono('galaxy_buds2', 'Samsung', 'Galaxy Buds2', TipoAudifono.intrauralGraves, alias: ['galaxybuds2']),
  ModeloAudifono('galaxy_buds2_pro', 'Samsung', 'Galaxy Buds2 Pro', TipoAudifono.intrauralEquilibrado, alias: ['galaxybuds2pro']),
  ModeloAudifono('galaxy_buds_fe', 'Samsung', 'Galaxy Buds FE', TipoAudifono.intrauralGraves, alias: ['galaxybudsfe']),
  ModeloAudifono('galaxy_buds3', 'Samsung', 'Galaxy Buds3', TipoAudifono.botonAbierto, alias: ['galaxybuds3']),
  ModeloAudifono('galaxy_buds3_pro', 'Samsung', 'Galaxy Buds3 Pro', TipoAudifono.intrauralEquilibrado, alias: ['galaxybuds3pro']),
  ModeloAudifono('samsung_akg_cable', 'Samsung', 'AKG con cable (los de la caja)', TipoAudifono.cableIntraural, alias: ['akg']),
  // ---- JBL
  ModeloAudifono('jbl_tune_510', 'JBL', 'Tune 510BT / 500BT', TipoAudifono.diademaGraves, alias: ['tune510', 'tune500']),
  ModeloAudifono('jbl_tune_520', 'JBL', 'Tune 520BT', TipoAudifono.diademaGraves, alias: ['tune520']),
  ModeloAudifono('jbl_tune_720', 'JBL', 'Tune 720BT / 710BT', TipoAudifono.diademaGraves, alias: ['tune720', 'tune710']),
  ModeloAudifono('jbl_tune_760', 'JBL', 'Tune 760NC / 770NC', TipoAudifono.diademaGraves, alias: ['tune760', 'tune770']),
  ModeloAudifono('jbl_tune_buds', 'JBL', 'Tune Buds / Tune 230NC / Tune Flex', TipoAudifono.intrauralGraves, alias: ['tunebuds', 'tune230', 'tuneflex', 'tune130']),
  ModeloAudifono('jbl_wave', 'JBL', 'Wave Buds / Wave 200 / Wave Beam', TipoAudifono.intrauralGraves, alias: ['wavebuds', 'wave200', 'wave100', 'wavebeam', 'wave300']),
  ModeloAudifono('jbl_vibe', 'JBL', 'Vibe Beam / Vibe Buds', TipoAudifono.intrauralGraves, alias: ['vibebeam', 'vibebuds', 'vibe100', 'vibe200']),
  ModeloAudifono('jbl_live_pro2', 'JBL', 'Live Pro 2 / Live Free 2 / Live Beam 3', TipoAudifono.intrauralGraves, alias: ['livepro2', 'livefree2', 'livebeam3']),
  ModeloAudifono('jbl_live_660', 'JBL', 'Live 660NC / 670NC / 770NC', TipoAudifono.diademaGraves, alias: ['live660', 'live670', 'live770', 'live650', 'live500']),
  ModeloAudifono('jbl_go', 'JBL', 'Go 3 / Go 4 (bocina)', TipoAudifono.bocinaPequena, alias: ['jblgo', 'go3', 'go4']),
  ModeloAudifono('jbl_clip', 'JBL', 'Clip 4 / Clip 5 (bocina)', TipoAudifono.bocinaPequena, alias: ['jblclip', 'clip4', 'clip5']),
  ModeloAudifono('jbl_flip', 'JBL', 'Flip 5 / Flip 6 (bocina)', TipoAudifono.bocinaMediana, alias: ['jblflip', 'flip5', 'flip6', 'flip4']),
  ModeloAudifono('jbl_charge', 'JBL', 'Charge 5 / Charge 4 (bocina)', TipoAudifono.bocinaMediana, alias: ['jblcharge', 'charge4', 'charge5']),
  // ---- Sony
  ModeloAudifono('sony_xm4', 'Sony', 'WH-1000XM4', TipoAudifono.diademaGraves, alias: ['wh1000xm4']),
  ModeloAudifono('sony_xm5', 'Sony', 'WH-1000XM5', TipoAudifono.diademaEquilibrada, alias: ['wh1000xm5', 'wh1000xm6']),
  ModeloAudifono('sony_ch520', 'Sony', 'WH-CH520 / CH510', TipoAudifono.diademaGraves, alias: ['whch520', 'whch510']),
  ModeloAudifono('sony_ch720', 'Sony', 'WH-CH720N / ULT Wear', TipoAudifono.diademaGraves, alias: ['whch720', 'ultwear', 'whult900']),
  ModeloAudifono('sony_wf_xm4', 'Sony', 'WF-1000XM4', TipoAudifono.intrauralGraves, alias: ['wf1000xm4']),
  ModeloAudifono('sony_wf_xm5', 'Sony', 'WF-1000XM5', TipoAudifono.intrauralEquilibrado, alias: ['wf1000xm5']),
  ModeloAudifono('sony_wf_c500', 'Sony', 'WF-C500 / WF-C510 / WF-C700N', TipoAudifono.intrauralGraves, alias: ['wfc500', 'wfc510', 'wfc700']),
  ModeloAudifono('sony_xb', 'Sony', 'SRS-XB13 / XB100 (bocina)', TipoAudifono.bocinaPequena, alias: ['srsxb13', 'srsxb100', 'srsxb12']),
  // ---- Xiaomi
  ModeloAudifono('redmi_buds_lite', 'Xiaomi', 'Redmi Buds 4 Lite / 5A / 6 Lite', TipoAudifono.intrauralGraves, alias: ['redmibuds4lite', 'redmibuds5a', 'redmibuds6lite', 'redmibuds3lite']),
  ModeloAudifono('redmi_buds', 'Xiaomi', 'Redmi Buds 4 / 5 / 6', TipoAudifono.intrauralGraves, alias: ['redmibuds4', 'redmibuds5', 'redmibuds6', 'redmibuds3']),
  ModeloAudifono('redmi_buds_pro', 'Xiaomi', 'Redmi Buds 4 Pro / 5 Pro / 6 Pro', TipoAudifono.intrauralEquilibrado, alias: ['redmibuds4pro', 'redmibuds5pro', 'redmibuds6pro']),
  ModeloAudifono('redmi_airdots', 'Xiaomi', 'Redmi AirDots / Earbuds Basic / Buds Essential', TipoAudifono.intrauralGraves, alias: ['airdots', 'earbudsbasic', 'ebsbasic', 'budsessential']),
  // ---- Huawei
  ModeloAudifono('freebuds_se', 'Huawei', 'FreeBuds SE / SE 2', TipoAudifono.intrauralGraves, alias: ['freebudsse']),
  ModeloAudifono('freebuds_4i', 'Huawei', 'FreeBuds 4i / 5i / 6i', TipoAudifono.intrauralGraves, alias: ['freebuds4i', 'freebuds5i', 'freebuds6i']),
  ModeloAudifono('freebuds_4', 'Huawei', 'FreeBuds 4 / 5 (abiertos)', TipoAudifono.botonAbierto, alias: ['freebuds4', 'freebuds5']),
  ModeloAudifono('freebuds_pro', 'Huawei', 'FreeBuds Pro 2 / Pro 3', TipoAudifono.intrauralEquilibrado, alias: ['freebudspro']),
  // ---- Bose
  ModeloAudifono('bose_qc35', 'Bose', 'QuietComfort 35 II', TipoAudifono.diademaEquilibrada, alias: ['qc35', 'quietcomfort35']),
  ModeloAudifono('bose_qc45', 'Bose', 'QuietComfort 45 / QC Headphones', TipoAudifono.diademaEquilibrada, alias: ['qc45', 'quietcomfort45', 'boseqcheadphones']),
  ModeloAudifono('bose_qc_ultra', 'Bose', 'QuietComfort Ultra Headphones / 700', TipoAudifono.diademaEquilibrada, alias: ['qcultraheadphones', 'quietcomfortultraheadphones', 'bose700', 'nch700']),
  ModeloAudifono('bose_qc_earbuds', 'Bose', 'QuietComfort Earbuds II / Ultra Earbuds', TipoAudifono.intrauralEquilibrado, alias: ['qcearbuds', 'quietcomfortearbuds', 'qcultraearbuds', 'ultraearbuds']),
  ModeloAudifono('bose_soundlink_flex', 'Bose', 'SoundLink Flex (bocina)', TipoAudifono.bocinaMediana, alias: ['soundlinkflex']),
  // ---- Soundcore (Anker)
  ModeloAudifono('soundcore_q20', 'Soundcore', 'Life Q20 / Q20+', TipoAudifono.diademaGraves, alias: ['lifeq20', 'q20i']),
  ModeloAudifono('soundcore_q30', 'Soundcore', 'Life Q30 / Q35 / Space One', TipoAudifono.diademaGraves, alias: ['lifeq30', 'lifeq35', 'spaceone']),
  ModeloAudifono('soundcore_life_p', 'Soundcore', 'Life P2 / P3 / Note 3', TipoAudifono.intrauralGraves, alias: ['lifep2', 'lifep3', 'lifenote']),
  ModeloAudifono('soundcore_liberty', 'Soundcore', 'Liberty 4 NC / Liberty 4 / Liberty 3 Pro', TipoAudifono.intrauralGraves, alias: ['liberty4', 'liberty3', 'liberty4nc']),
  ModeloAudifono('soundcore_r50i', 'Soundcore', 'R50i / R50i NC / A20i', TipoAudifono.intrauralGraves, alias: ['r50i', 'a20i', 'a25i']),
  ModeloAudifono('soundcore_motion', 'Soundcore', 'Motion+ / Motion 300 (bocina)', TipoAudifono.bocinaMediana, alias: ['motionplus', 'motion300', 'soundcoremotion']),
  // ---- otros muy vistos
  ModeloAudifono('lenovo_lp40', 'Lenovo', 'LP40 / LP40 Pro / Thinkplus', TipoAudifono.intrauralGraves, alias: ['lp40', 'thinkplus']),
  ModeloAudifono('qcy_t13', 'QCY', 'T13 / T17 / HT05', TipoAudifono.intrauralGraves, alias: ['qcyt13', 'qcyt17', 'qcyht05', 'qcy']),
  ModeloAudifono('motorola_buds', 'Motorola', 'Moto Buds / Moto Buds+', TipoAudifono.intrauralGraves, alias: ['motobuds']),
  ModeloAudifono('realme_buds', 'Realme', 'Buds T110 / Buds Air', TipoAudifono.intrauralGraves, alias: ['realmebuds']),
  // ---- genéricos
  ModeloAudifono('generico_tws', '', 'Inalámbricos genéricos con gomitas', TipoAudifono.intrauralGraves),
  ModeloAudifono('generico_cable_intraural', '', 'Con cable genéricos (con gomitas)', TipoAudifono.cableIntraural),
  ModeloAudifono('generico_cable_boton', '', 'Con cable de botón (sin gomitas)', TipoAudifono.botonAbierto),
  ModeloAudifono('generico_cable_diadema', '', 'De diadema con cable genéricos', TipoAudifono.cableDiadema),
  ModeloAudifono('generico_diadema_bt', '', 'De diadema Bluetooth genéricos', TipoAudifono.diademaGraves),
  ModeloAudifono('generico_bocina', '', 'Bocina Bluetooth pequeña genérica', TipoAudifono.bocinaPequena),
];

/// El modelo por su id (o null).
ModeloAudifono? modeloPorId(String? id) {
  if (id == null || id.isEmpty) return null;
  for (final m in modelosAudifonos) {
    if (m.id == id) return m;
  }
  return null;
}

/// El modelo que parece ser un dispositivo Bluetooth por su nombre («WH-1000XM4», «Galaxy Buds2 Pro
/// (1A2B)», «AirPods Pro de Ana»…), o null si no se reconoce.
ModeloAudifono? modeloPorNombreDispositivo(String nombre) {
  final n = normalizarNombre(nombre);
  if (n.isEmpty) return null;
  ModeloAudifono? mejor;
  var largo = 0;
  for (final m in modelosAudifonos) {
    for (final a in m.alias) {
      if (a.length > largo && n.contains(a)) {
        mejor = m;
        largo = a.length;
      }
    }
  }
  return mejor;
}

/// Busca en la lista por lo que escribe la persona («xm4», «buds 2 pro», «jbl tune»): todas las
/// palabras tienen que estar en la marca, el nombre o sus alias. Vacío: todos.
List<ModeloAudifono> buscarAudifonos(String texto) {
  final palabras = [for (final p in texto.split(RegExp(r'\s+'))) if (normalizarNombre(p).isNotEmpty) normalizarNombre(p)];
  if (palabras.isEmpty) return List.of(modelosAudifonos);
  return [
    for (final m in modelosAudifonos)
      if (palabras.every((p) {
        final donde = normalizarNombre('${m.marca} ${m.nombre} ${m.tipo.nombre}');
        return donde.contains(p) || m.alias.any((a) => a.contains(p));
      }))
        m
  ];
}

// ------------------------------------------------------------ cuentas del filtro

/// Frecuencia de muestreo con la que se calcula la curva (la del motor, aprox.).
const _fs = 48000.0;

/// Cuánto sube o baja (dB) un filtro de pico en [hz] (fórmulas de Robert Bristow-Johnson, las mismas
/// del `equalizer` de FFmpeg con `t=q`).
double respuestaBanda(BandaEq b, double hz) {
  if (b.db == 0) return 0;
  final a = math.pow(10, b.db / 40).toDouble();
  final w0 = 2 * math.pi * b.hz / _fs;
  final alfa = math.sin(w0) / (2 * b.q);
  final c = math.cos(w0);
  final b0 = 1 + alfa * a, b1 = -2 * c, b2 = 1 - alfa * a;
  final a0 = 1 + alfa / a, a1 = -2 * c, a2 = 1 - alfa / a;
  final w = 2 * math.pi * hz / _fs;
  // |H(e^jw)| con e^-jw y e^-2jw
  final c1 = math.cos(w), s1 = math.sin(w), c2 = math.cos(2 * w), s2 = math.sin(2 * w);
  final nr = b0 + b1 * c1 + b2 * c2, ni = -(b1 * s1 + b2 * s2);
  final dr = a0 + a1 * c1 + a2 * c2, di = -(a1 * s1 + a2 * s2);
  final mag = math.sqrt((nr * nr + ni * ni) / (dr * dr + di * di));
  return 20 * math.log(mag) / math.ln10;
}

/// La curva entera en [hz] (la suma de todas las bandas, en dB).
double respuestaCurva(List<BandaEq> bandas, double hz) =>
    bandas.fold<double>(0, (s, b) => s + respuestaBanda(b, hz));

/// [n] puntos de 20 Hz a 20 kHz repartidos en escala logarítmica: (Hz, dB).
List<(double, double)> puntosCurva(List<BandaEq> bandas, {int n = 96}) => [
      for (var i = 0; i < n; i++)
        () {
          final hz = 20 * math.pow(1000, i / (n - 1)).toDouble();
          return (hz, respuestaCurva(bandas, hz));
        }()
    ];

/// dB que hay que bajar antes de la corrección para que lo subido no sature (≤ 0).
double preampCurva(List<BandaEq> bandas) {
  var maximo = 0.0;
  for (final (_, db) in puntosCurva(bandas, n: 160)) {
    if (db > maximo) maximo = db;
  }
  return -(maximo * 10).ceilToDouble() / 10;
}

/// Los filtros `equalizer` de la curva, listos para la cadena del motor.
List<String> partesFiltroCurva(List<BandaEq> bandas) => [
      for (final b in bandas)
        if (b.db.abs() >= 0.1)
          'equalizer=f=${b.hz.round()}:t=q:w=${b.q.toStringAsFixed(2)}:g=${b.db.toStringAsFixed(1)}',
    ];

/// Suma la corrección de los audífonos al ecualizador propio de la persona: (dB antes del
/// ecualizador, filtros). La corrección va primero (arregla el audífono) y lo tuyo después (tu
/// gusto encima). Sin curva, devuelve [propio] tal cual.
(double, List<String>) combinarConPropio((double, List<String>) propio, List<BandaEq>? curva) {
  if (curva == null || curva.isEmpty) return propio;
  final partes = partesFiltroCurva(curva);
  if (partes.isEmpty) return propio;
  final previa = ((propio.$1 + preampCurva(curva)) * 100).roundToDouble() / 100;
  return (previa, [...partes, ...propio.$2]);
}
