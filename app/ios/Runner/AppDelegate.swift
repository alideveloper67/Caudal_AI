import AVFoundation
import BackgroundTasks
import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // lo primero: cómo terminó la vez anterior, y armar la captura de fallos (CaudalSalidas)
    CaudalSalidas.alArrancar()
    // avisos, mensajes y versiones nuevas con Caudal cerrado (CaudalFondo)
    CaudalFondo.registrar()
    // el delegado de avisos tiene que estar ANTES de terminar el arranque: si no, el toque en el
    // aviso de una alarma que abrió Caudal desde cerrado no llega
    CaudalAlarma.prepararTemprano()
    configurarSesionDeAudio()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CaudalNativo") {
      CaudalNativo.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CaudalSonido") {
      CaudalSonido.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CaudalSalidas") {
      CaudalSalidas.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CaudalCoche") {
      CaudalCoche.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CaudalPantalla") {
      CaudalPantalla.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CaudalAlarma") {
      CaudalAlarma.register(with: registrar)
    }
  }

  /// Categoria "playback": suena con la pantalla bloqueada y con el interruptor
  /// de silencio puesto. No se activa aqui (eso cortaria la musica de otras apps
  /// solo por abrir Caudal); se activa al empezar a sonar (audio_session/mpv).
  /// El lado Dart vuelve a configurarla con AudioSessionConfiguration.music(),
  /// que en iOS tambien es playback, asi que no se pisan.
  private func configurarSesionDeAudio() {
    do {
      try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
    } catch {
      NSLog("Caudal: no se pudo fijar la categoria de audio: \(error)")
    }
  }
}

/// Canales nativos que la app Android ya usa ("caudal/compartido" y "caudal/pip").
///
/// Se registra como plugin para recibir los eventos de la escena
/// (`scene(_:willConnectTo:options:)`, `scene(_:openURLContexts:)`,
/// `scene(_:continue:)`) que FlutterSceneDelegate reenvia a los plugins con
/// `addSceneDelegate`. Asi no hace falta sobrescribir metodos de
/// FlutterSceneDelegate (no los declara en su cabecera: sobrescribirlos sin
/// poder llamar a super romperia el reenvio de Flutter).
/// Tambien escucha los equivalentes del AppDelegate por si la app corriera sin escenas.
class CaudalNativo: NSObject, FlutterPlugin, FlutterSceneLifeCycleDelegate {
  private var canal: FlutterMethodChannel?
  private var canalPip: FlutterMethodChannel?

  /// Enlace que llego antes de que el lado Dart pidiera `inicial`.
  private var pendiente: String?
  /// true cuando Dart ya pidio `inicial`: a partir de ahi su handler esta puesto.
  private var dartListo = false

  /// PiP: ver la nota en `manejarPip`.
  private var pipPermitido = false

  static func register(with registrar: FlutterPluginRegistrar) {
    let instancia = CaudalNativo()
    let mensajero = registrar.messenger()

    let canal = FlutterMethodChannel(name: "caudal/compartido", binaryMessenger: mensajero)
    canal.setMethodCallHandler { [weak instancia] llamada, resultado in
      guard let instancia = instancia else { return resultado(nil) }
      instancia.manejarCompartido(llamada, resultado)
    }
    instancia.canal = canal

    let canalPip = FlutterMethodChannel(name: "caudal/pip", binaryMessenger: mensajero)
    canalPip.setMethodCallHandler { [weak instancia] llamada, resultado in
      guard let instancia = instancia else { return resultado(nil) }
      instancia.manejarPip(llamada, resultado)
    }
    instancia.canalPip = canalPip

    registrar.addApplicationDelegate(instancia)
    registrar.addSceneDelegate(instancia)  // iOS 13+; el proyecto apunta a 15
    // El registrar guarda los delegados de forma debil: se retiene aqui.
    CaudalNativo.vivas.append(instancia)
  }

  private static var vivas: [CaudalNativo] = []

  // MARK: - caudal/compartido

  private func manejarCompartido(_ llamada: FlutterMethodCall, _ resultado: FlutterResult) {
    if llamada.method == "inicial" {
      dartListo = true
      resultado(pendiente)
      pendiente = nil
    } else {
      resultado(FlutterMethodNotImplemented)
    }
  }

  /// Convierte la URL recibida en el texto que espera Dart (DescargasPagina.pegar):
  /// - caudal://abrir?url=<enlace> (o ?texto=<texto>) -> el enlace/texto decodificado
  /// - http(s), archivos, etc. -> la URL tal cual
  /// - caudal:// sin nada que abrir -> nil (solo abre la app)
  private func textoDe(_ url: URL) -> String? {
    if url.scheme?.lowercased() == "caudal" {
      // caudal://juntos?sala=XXXXXX va entero: Dart lo lleva a "Escuchar juntos"
      if url.host?.lowercased() == "juntos" {
        return url.absoluteString
      }
      let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
      for nombre in ["url", "texto", "text", "u"] {
        if let valor = items.first(where: { $0.name == nombre })?.value,
          !valor.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
          return valor
        }
      }
      return nil
    }
    return url.absoluteString
  }

  /// Igual que onNewIntent en Android: si Dart ya escucha, se le avisa; si no,
  /// queda pendiente para cuando pida `inicial`.
  @discardableResult
  private func recibir(_ url: URL) -> Bool {
    let esNuestro = url.scheme?.lowercased() == "caudal"
    guard let texto = textoDe(url) else { return esNuestro }
    if dartListo, let canal = canal {
      canal.invokeMethod("compartido", arguments: texto)
    } else {
      pendiente = texto
    }
    return true
  }

  // MARK: - Escena (la app usa UIScene)

  @objc(scene:willConnectToSession:options:)
  func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions?
  ) -> Bool {
    guard let opciones = connectionOptions else { return false }
    var manejado = false
    for contexto in opciones.urlContexts {
      if recibir(contexto.url) { manejado = true }
    }
    for actividad in opciones.userActivities {
      if let url = actividad.webpageURL, recibir(url) { manejado = true }
    }
    return manejado
  }

  @objc(scene:openURLContexts:)
  func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) -> Bool {
    var manejado = false
    for contexto in URLContexts {
      if recibir(contexto.url) { manejado = true }
    }
    return manejado
  }

  @objc(scene:continueUserActivity:)
  func scene(_ scene: UIScene, continue userActivity: NSUserActivity) -> Bool {
    guard let url = userActivity.webpageURL else { return false }
    return recibir(url)
  }

  // MARK: - AppDelegate (respaldo si no hubiera escenas)

  @objc(application:openURL:options:)
  func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    return recibir(url)
  }

  @objc(application:continueUserActivity:restorationHandler:)
  func application(
    _ application: UIApplication,
    continue userActivity: NSUserActivity,
    restorationHandler: @escaping ([Any]) -> Void
  ) -> Bool {
    guard let url = userActivity.webpageURL else { return false }
    return recibir(url)
  }

  // MARK: - caudal/pip

  /// En iOS el PiP de AVKit solo funciona con un AVPlayerLayer o con un
  /// AVSampleBufferDisplayLayer alimentado a mano. Aqui el video lo pinta
  /// libmpv (media_kit) en una textura de Flutter: habria que copiar cada
  /// cuadro de esa textura a CMSampleBuffers, sincronizar el audio y conectar
  /// los botones del PiP con mpv. Es mucho codigo nativo fragil que no se
  /// puede compilar ni probar sin Mac, y un fallo ahi cuelga el video.
  ///
  /// Decision: el canal responde (Dart no recibe errores) y nunca emite
  /// `cambio`, asi `Pip.enVentana` se queda en false y la UI sigue igual.
  /// Con UIBackgroundModes=audio el sonido del video sigue al salir de la app.
  private func manejarPip(_ llamada: FlutterMethodCall, _ resultado: FlutterResult) {
    if llamada.method == "permitir" {
      pipPermitido = (llamada.arguments as? Bool) ?? false
      resultado(nil)
    } else {
      resultado(FlutterMethodNotImplemented)
    }
  }
}

/// Por dónde sale el sonido (audífonos, parlante, bluetooth) para el ecualizador avanzado por
/// salida (canal "caudal/sonido", el mismo nombre que en Android). En iPhone no hay sesiones de
/// efectos: "sesion" y "ganancia" no existen aquí y Dart sube el volumen sin limitador.
class CaudalSonido: NSObject, FlutterPlugin {
  private var canal: FlutterMethodChannel?

  static func register(with registrar: FlutterPluginRegistrar) {
    let instancia = CaudalSonido()
    let canal = FlutterMethodChannel(name: "caudal/sonido", binaryMessenger: registrar.messenger())
    instancia.canal = canal
    registrar.addMethodCallDelegate(instancia, channel: canal)
    NotificationCenter.default.addObserver(
      instancia, selector: #selector(CaudalSonido.rutaCambiada(_:)),
      name: AVAudioSession.routeChangeNotification, object: nil)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    if call.method == "salida" {
      result(CaudalSonido.tipoSalida())
    } else {
      result(FlutterMethodNotImplemented)
    }
  }

  @objc func rutaCambiada(_ aviso: Notification) {
    let tipo = CaudalSonido.tipoSalida()
    DispatchQueue.main.async { [weak self] in
      self?.canal?.invokeMethod("salida", arguments: tipo)
    }
  }

  static func tipoSalida() -> String {
    for puerto in AVAudioSession.sharedInstance().currentRoute.outputs {
      switch puerto.portType {
      case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .airPlay:
        return "bluetooth"
      case .headphones, .usbAudio:
        return "audifonos"
      default:
        continue
      }
    }
    return "parlante"
  }
}

// MARK: - caudal/salidas: cierres, vigía de memoria y sesión de audio

/// Lo mismo que Salidas.kt en Android, para el iPhone (canal "caudal/salidas"):
///
/// * **Fallos nativos**: una señal (SIGSEGV, SIGABRT...) o una excepción de Objective-C deja su
///   pila en un archivo antes de que la app muera; al volver a abrir se lee y Dart la manda a la
///   nube (salidas_android.dart) y decide si pasar al motor de respaldo (motor_eleccion.dart).
/// * **Cierres con música**: si la música sonaba y iOS cerró la app sin avisar (memoria, vigilante
///   del sistema), al volver se cuenta como `cierre_sonando`.
/// * **proceso**: hilos, huella de memoria y cuánta le queda antes de que iOS la cierre
///   (vigia_proceso.dart).
/// * **sonando / seApago**: protege la sesión de audio mientras suena (ver `ProtectorSesion`).
class CaudalSalidas: NSObject, FlutterPlugin {
  static func k(_ c: String) -> String { "caudal_salidas." + c }

  /// Lo que pasó la vez anterior, leído al arrancar (antes de que Dart pregunte).
  private static var anterior: [String: Any]?

  static var versionApp: String {
    (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
  }

  static var rutaArchivo: String {
    let dir = NSSearchPathForDirectoriesInDomains(.libraryDirectory, .userDomainMask, true).first ?? NSTemporaryDirectory()
    return (dir as NSString).appendingPathComponent("caudal_ultimo_fallo.txt")
  }

  static func ahoraMs() -> Double { Date().timeIntervalSince1970 * 1000 }

  /// Al abrir la app, lo primero: mirar cómo terminó la vez anterior y armar la captura.
  static func alArrancar() {
    let d = UserDefaults.standard
    let sonaba = d.bool(forKey: k("sonando"))
    let desde = d.double(forKey: k("sonando_desde"))
    let latido = d.double(forKey: k("latido"))
    let limpia = (d.object(forKey: k("limpia")) as? Bool) ?? true
    let enPantalla = d.bool(forKey: k("en_pantalla"))
    let versionVida = d.string(forKey: k("version_vida")) ?? versionApp
    let importancia = enPantalla ? "en_pantalla" : "fondo"

    var registro: [String: Any]?
    let ruta = rutaArchivo
    if let texto = try? String(contentsOfFile: ruta, encoding: .utf8), !texto.isEmpty {
      try? FileManager.default.removeItem(atPath: ruta)
      var cuando = latido > 0 ? latido : ahoraMs()
      // el capturador empieza con «cuando=<segundos>»
      if let linea = texto.split(separator: "\n").first(where: { $0.hasPrefix("cuando=") }),
        let s = Double(linea.dropFirst(7).trimmingCharacters(in: .whitespaces)), s > 0
      {
        cuando = s * 1000
      }
      let corto = String(texto.prefix(8000))
      registro = [
        "motivo": "fallo_nativo", "importancia": importancia, "cuando": cuando,
        "texto": corto, "traza": corto, "descripcion": "",
      ]
    } else if sonaba && !limpia {
      registro = [
        "motivo": "cierre_sonando", "importancia": importancia, "cuando": latido > 0 ? latido : ahoraMs(),
        "texto": "", "traza": "",
        "descripcion": "iOS cerró Caudal con la música sonando (memoria o vigilante del sistema)",
      ]
    }
    if var r = registro {
      let cuando = (r["cuando"] as? Double) ?? 0
      r["sonaba"] = sonaba
      r["minutos_sonando"] = (sonaba && desde > 0) ? max(0, Int((cuando - desde) / 60000)) : 0
      r["version"] = versionVida
      r["visto"] = false
      var historial = (d.array(forKey: k("historial")) as? [[String: Any]]) ?? []
      historial.append(r)
      if historial.count > 12 { historial.removeFirst(historial.count - 12) }
      d.set(historial, forKey: k("historial"))
      anterior = r
    } else {
      // sin fallo: la cerró la persona (o iOS con la app en pausa, lo normal en iPhone)
      anterior = ["motivo": limpia ? "usuario" : "sistema", "importancia": importancia, "cuando": latido, "texto": ""]
    }

    // esta vida empieza: no está limpia hasta que iOS avise que termina
    d.set(false, forKey: k("sonando"))
    d.set(0.0, forKey: k("sonando_desde"))
    d.set(false, forKey: k("limpia"))
    d.set(true, forKey: k("en_pantalla"))
    d.set(versionApp, forKey: k("version_vida"))

    CapturaFallos.instalar(ruta: ruta)
    ProtectorSesion.instalar()

    let nc = NotificationCenter.default
    nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
      UserDefaults.standard.set(true, forKey: CaudalSalidas.k("en_pantalla"))
    }
    nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
      UserDefaults.standard.set(false, forKey: CaudalSalidas.k("en_pantalla"))
    }
    nc.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { _ in
      UserDefaults.standard.set(true, forKey: CaudalSalidas.k("limpia"))
      UserDefaults.standard.synchronize()
    }
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let instancia = CaudalSalidas()
    let canal = FlutterMethodChannel(name: "caudal/salidas", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(instancia, channel: canal)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let d = UserDefaults.standard
    switch call.method {
    case "nuevas":
      var historial = (d.array(forKey: CaudalSalidas.k("historial")) as? [[String: Any]]) ?? []
      var salida: [[String: Any]] = []
      for i in historial.indices where (historial[i]["visto"] as? Bool) != true {
        var r = historial[i]
        r.removeValue(forKey: "visto")
        salida.append(r)
        historial[i]["visto"] = true
      }
      d.set(historial, forKey: CaudalSalidas.k("historial"))
      result(salida)
    case "fallosNativos":
      let historial = (d.array(forKey: CaudalSalidas.k("historial")) as? [[String: Any]]) ?? []
      let v = CaudalSalidas.versionApp
      let fallos: [[String: Any]] = historial
        .filter { ($0["motivo"] as? String) == "fallo_nativo" && ($0["version"] as? String) == v }
        .map { ["cuando": ($0["cuando"] as? Double) ?? 0, "texto": ($0["texto"] as? String) ?? ""] }
      result(fallos)
    case "ultimaSalida":
      result(CaudalSalidas.anterior)
    case "proceso":
      d.set(CaudalSalidas.ahoraMs(), forKey: CaudalSalidas.k("latido"))
      result(CaudalSalidas.proceso())
    case "memoria":
      let total = Int(ProcessInfo.processInfo.physicalMemory / (1024 * 1024))
      let libre = Int(os_proc_available_memory()) / (1024 * 1024)
      result(["total_mb": total, "libre_mb": libre, "baja": libre < 200, "clase_mb": 0, "ram_baja": total < 2600])
    case "sonando":
      let si = (call.arguments as? Bool) ?? false
      ProtectorSesion.sonando(si)
      d.set(si, forKey: CaudalSalidas.k("sonando"))
      d.set(si ? CaudalSalidas.ahoraMs() : 0.0, forKey: CaudalSalidas.k("sonando_desde"))
      if si { d.set(CaudalSalidas.ahoraMs(), forKey: CaudalSalidas.k("latido")) }
      result(nil)
    case "seApago":
      result(ProtectorSesion.consumirApagado())
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Hilos, huella de memoria (lo que mira iOS para cerrar apps) y memoria que queda.
  static func proceso() -> [String: Any] {
    var hilos = -1
    var lista: thread_act_array_t?
    var cuenta: mach_msg_type_number_t = 0
    if task_threads(mach_task_self_, &lista, &cuenta) == KERN_SUCCESS, let lista = lista {
      hilos = Int(cuenta)
      for i in 0..<Int(cuenta) { mach_port_deallocate(mach_task_self_, lista[i]) }
      vm_deallocate(
        mach_task_self_, vm_address_t(UInt(bitPattern: lista)),
        vm_size_t(Int(cuenta) * MemoryLayout<thread_t>.stride))
    }
    var rssKb = -1
    var info = task_vm_info_data_t()
    var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n)
      }
    }
    if kr == KERN_SUCCESS { rssKb = Int(info.phys_footprint / 1024) }
    let disponibleKb = Int(os_proc_available_memory()) / 1024
    return ["mapas": -1, "hilos": hilos, "rss_kb": rssKb, "disponible_kb": disponibleKb]
  }
}

/// El libmpv de iOS, al cerrar su salida `audiounit`, hace `AVAudioSession setActive:NO`: eso
/// callaba al otro motor de Caudal (el que sigue sonando tras un fundido o un salto) y había que
/// reabrirle la salida, con un hueco audible. Mientras Caudal tiene música sonando esa orden se
/// ignora; en cuanto deja de sonar (25 s después de la pausa, sesion_ios.dart) vuelve a valer, para
/// que otras apps recuperen el sonido como siempre.
///
/// Se intercambian los métodos de AVAudioSession (`setActive:error:` y
/// `setActive:withOptions:error:`). Si el intercambio no llegara a ver la orden de mpv, `seApago`
/// responde que sí y Dart reabre la salida como antes: nunca queda en silencio.
enum ProtectorSesion {
  private static let cerrojo = NSLock()
  private static var estaSonando = false
  private static var bloqueadas = 0
  private static var pasadas = 0
  private static var instalado = false

  static func instalar() {
    cerrojo.lock()
    defer { cerrojo.unlock() }
    if instalado { return }
    instalado = true
    let clase: AnyClass = AVAudioSession.self
    // por nombre: `setActive:error:` no se puede nombrar desde Swift (está marcado no disponible)
    let pares: [(Selector, Selector)] = [
      (NSSelectorFromString("setActive:withOptions:error:"), NSSelectorFromString("caudal_setActive:options:error:")),
      (NSSelectorFromString("setActive:error:"), NSSelectorFromString("caudal_setActive:error:")),
    ]
    for (original, nuestro) in pares {
      if let a = class_getInstanceMethod(clase, original), let b = class_getInstanceMethod(clase, nuestro) {
        method_exchangeImplementations(a, b)
      }
    }
  }

  static func sonando(_ si: Bool) {
    cerrojo.lock()
    estaSonando = si
    cerrojo.unlock()
  }

  /// ¿Se ignora esta orden de apagar? (y se anota lo que pasó)
  static func ignorarApagado() -> Bool {
    cerrojo.lock()
    defer { cerrojo.unlock() }
    if estaSonando {
      bloqueadas += 1
      return true
    }
    pasadas += 1
    return false
  }

  /// Desde la última vez: ¿se apagó la sesión? Si no se vio ninguna orden, no se puede asegurar
  /// que siga encendida: se responde que sí (Dart reabre la salida, como antes).
  static func consumirApagado() -> Bool {
    cerrojo.lock()
    defer {
      bloqueadas = 0
      pasadas = 0
      cerrojo.unlock()
    }
    if pasadas > 0 { return true }
    return bloqueadas == 0
  }
}

extension AVAudioSession {
  // Tras el intercambio, llamar a caudal_setActive llama al original de Apple.
  @objc dynamic func caudal_setActive(_ active: Bool, options: AVAudioSession.SetActiveOptions) throws {
    if !active && ProtectorSesion.ignorarApagado() { return }
    try caudal_setActive(active, options: options)
  }

  @objc dynamic func caudal_setActive(_ active: Bool) throws {
    if !active && ProtectorSesion.ignorarApagado() { return }
    try caudal_setActive(active)
  }
}

// MARK: - Captura de fallos nativos

// Todo lo que usa el manejador de señales se prepara ANTES de instalarlo: dentro de él solo valen
// funciones seguras (open, write, backtrace_symbols_fd, signal, raise), nada que reserve memoria.
private var capturaRuta: UnsafeMutablePointer<CChar>?
private var capturaPila: UnsafeMutablePointer<UnsafeMutableRawPointer?>?
private var capturaTexto: UnsafeMutablePointer<UInt8>?
private var capturaDigitos: UnsafeMutablePointer<UInt8>?

/// Escribe [n] en decimal en el búfer de texto y devuelve cuántos bytes ocupa.
private func capturaNumero(_ n: Int) -> Int {
  guard let buf = capturaTexto, let tmp = capturaDigitos else { return 0 }
  var v = n < 0 ? 0 : n
  var largo = 0
  repeat {
    tmp[largo] = UInt8(48 + v % 10)
    v /= 10
    largo += 1
  } while v > 0 && largo < 20
  for i in 0..<largo { buf[i] = tmp[largo - 1 - i] }
  return largo
}

private func capturaEscribir(_ fd: Int32, _ texto: StaticString) {
  _ = write(fd, texto.utf8Start, texto.utf8CodeUnitCount)
}

private func capturaManejador(_ senal: Int32) {
  if let ruta = capturaRuta, let pila = capturaPila, let buf = capturaTexto {
    let fd = open(ruta, O_WRONLY | O_CREAT | O_APPEND, 0o644)
    if fd >= 0 {
      capturaEscribir(fd, "cuando=")
      _ = write(fd, buf, capturaNumero(time(nil)))
      capturaEscribir(fd, "\nsenal=")
      _ = write(fd, buf, capturaNumero(Int(senal)))
      capturaEscribir(fd, "\n")
      let n = backtrace(pila, 64)
      backtrace_symbols_fd(pila, n, fd)
      close(fd)
    }
  }
  // que muera como siempre (iOS guarda también su propio informe)
  signal(senal, SIG_DFL)
  raise(senal)
}

enum CapturaFallos {
  private static var instalado = false

  static func instalar(ruta: String) {
    if instalado { return }
    instalado = true
    capturaRuta = strdup(ruta)
    capturaPila = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: 64)
    capturaTexto = UnsafeMutablePointer<UInt8>.allocate(capacity: 32)
    capturaDigitos = UnsafeMutablePointer<UInt8>.allocate(capacity: 32)
    for s in [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGTRAP] {
      signal(s, capturaManejador)
    }
    // las excepciones de Objective-C traen su nombre y su pila: se guardan antes del abort
    NSSetUncaughtExceptionHandler { e in
      let texto = "cuando=\(Int(Date().timeIntervalSince1970))\nexcepcion=\(e.name.rawValue): \(e.reason ?? "")\n"
        + e.callStackSymbols.joined(separator: "\n") + "\n"
      if let datos = texto.data(using: .utf8) {
        FileManager.default.createFile(atPath: CaudalSalidas.rutaArchivo, contents: datos)
      }
    }
  }
}

// MARK: - caudal/coche: el modo coche se abre solo al conectar el coche (iPhone)

/// Lo que en Android hace CocheBluetooth.kt. iOS no deja a las apps ver la lista de Bluetooth
/// emparejados, pero sí por dónde sale el sonido: la radio del coche (CarPlay o Bluetooth del
/// coche), un parlante o unos audífonos. Con eso:
///
/// * `conectados`: las salidas de sonido de ahora que son Bluetooth o del coche.
/// * `emparejados`: las que se han visto alguna vez (se recuerdan aquí), para poder elegir el coche
///   aunque ahora no esté conectado.
/// * eventos: al cambiar la salida, «conectado» con la nueva y «desconectado» con la que se fue.
///
/// La «dirección» es el identificador que da iOS a esa salida (no cambia para el mismo aparato).
class CaudalCoche: NSObject, FlutterPlugin, FlutterStreamHandler {
  private var avisar: FlutterEventSink?
  private static let claveVistos = "caudal_coche.vistos"

  static func register(with registrar: FlutterPluginRegistrar) {
    let instancia = CaudalCoche()
    let canal = FlutterMethodChannel(name: "caudal/coche", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(instancia, channel: canal)
    let eventos = FlutterEventChannel(name: "caudal/coche/eventos", binaryMessenger: registrar.messenger())
    eventos.setStreamHandler(instancia)
    NotificationCenter.default.addObserver(
      instancia, selector: #selector(CaudalCoche.rutaCambiada(_:)),
      name: AVAudioSession.routeChangeNotification, object: nil)
    // lo que ya esté conectado al abrir también se recuerda
    CaudalCoche.recordar(CaudalCoche.salidas(AVAudioSession.sharedInstance().currentRoute))
  }

  private static func esDeInteres(_ p: AVAudioSessionPortDescription) -> Bool {
    switch p.portType {
    case .carAudio, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP:
      return true
    default:
      return false
    }
  }

  private static func mapa(_ p: AVAudioSessionPortDescription) -> [String: Any] {
    ["direccion": p.uid, "nombre": p.portName, "coche": p.portType == .carAudio, "audio": true]
  }

  static func salidas(_ ruta: AVAudioSessionRouteDescription) -> [[String: Any]] {
    ruta.outputs.filter(esDeInteres).map(mapa)
  }

  private static func recordar(_ nuevos: [[String: Any]]) {
    if nuevos.isEmpty { return }
    let d = UserDefaults.standard
    var vistos = (d.array(forKey: claveVistos) as? [[String: Any]]) ?? []
    for n in nuevos {
      let dir = (n["direccion"] as? String) ?? ""
      if dir.isEmpty { continue }
      vistos.removeAll { ($0["direccion"] as? String) == dir }
      vistos.insert(n, at: 0)
    }
    if vistos.count > 20 { vistos = Array(vistos.prefix(20)) }
    d.set(vistos, forKey: claveVistos)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "permiso":
      result(true)  // ver la salida de sonido no pide permiso en iOS
    case "conectados":
      result(CaudalCoche.salidas(AVAudioSession.sharedInstance().currentRoute))
    case "emparejados":
      CaudalCoche.recordar(CaudalCoche.salidas(AVAudioSession.sharedInstance().currentRoute))
      result((UserDefaults.standard.array(forKey: CaudalCoche.claveVistos) as? [[String: Any]]) ?? [])
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  @objc func rutaCambiada(_ aviso: Notification) {
    guard let crudo = aviso.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
      let motivo = AVAudioSession.RouteChangeReason(rawValue: crudo)
    else { return }
    var lista: [[String: Any]] = []
    if motivo == .newDeviceAvailable {
      let ahora = CaudalCoche.salidas(AVAudioSession.sharedInstance().currentRoute)
      CaudalCoche.recordar(ahora)
      lista = ahora.map { (x: [String: Any]) -> [String: Any] in
        var m = x
        m["evento"] = "conectado"
        return m
      }
    } else if motivo == .oldDeviceUnavailable,
      let antes = aviso.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription
    {
      lista = CaudalCoche.salidas(antes).map { (x: [String: Any]) -> [String: Any] in
        var m = x
        m["evento"] = "desconectado"
        return m
      }
    }
    if lista.isEmpty { return }
    DispatchQueue.main.async { [weak self] in
      for m in lista { self?.avisar?(m) }
    }
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    avisar = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    avisar = nil
    return nil
  }
}

// MARK: - caudal/pantalla: la pantalla no se apaga (modo vinilo, modo coche)

class CaudalPantalla: NSObject, FlutterPlugin {
  static func register(with registrar: FlutterPluginRegistrar) {
    let canal = FlutterMethodChannel(name: "caudal/pantalla", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(CaudalPantalla(), channel: canal)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    if call.method == "mantener" {
      let si = (call.arguments as? Bool) ?? false
      DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = si }
      result(nil)
    } else {
      result(FlutterMethodNotImplemented)
    }
  }
}

// MARK: - caudal/alarma_ios: el despertador con Caudal cerrado

/// Los avisos programados del despertador (lo explica despertador_ios.dart). Cada vez que suena una
/// alarma son varios avisos: el de la hora y unas repeticiones cada 30 s con el mismo sonido, hasta
/// que se toque, se posponga o se apague.
///
/// Identificadores: `caudal_alarma|<id>|<cuando ms>|<n>` (los de Dart, que se rehacen al programar)
/// y `caudal_alarma_pos|<id>|<cuando ms>|<n>` (las pospuestas desde el aviso, que se conservan).
class CaudalAlarma: NSObject, FlutterPlugin, UNUserNotificationCenterDelegate {
  private static let prefijo = "caudal_alarma|"
  private static let prefijoPospuesta = "caudal_alarma_pos|"
  private static let categoria = "caudal_alarma"
  private static let claveTocada = "caudal_alarma.tocada"

  /// El centro de avisos guarda su delegado de forma débil.
  private static var viva: CaudalAlarma?

  /// En didFinishLaunching: el delegado de avisos y los botones del aviso.
  static func prepararTemprano() {
    if viva != nil { return }
    let instancia = CaudalAlarma()
    viva = instancia
    let centro = UNUserNotificationCenter.current()
    centro.delegate = instancia
    let posponer = UNNotificationAction(identifier: "posponer", title: "Posponer", options: [])
    let apagar = UNNotificationAction(identifier: "apagar", title: "Apagar", options: [.destructive])
    let cat = UNNotificationCategory(
      identifier: categoria, actions: [posponer, apagar], intentIdentifiers: [], options: [.customDismissAction])
    centro.setNotificationCategories([cat])
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    prepararTemprano()
    guard let instancia = viva else { return }
    let canal = FlutterMethodChannel(name: "caudal/alarma_ios", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(instancia, channel: canal)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "permiso":
      UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { si, _ in
        DispatchQueue.main.async { result(si) }
      }
    case "programar":
      let lista = (call.arguments as? [[String: Any]]) ?? []
      CaudalAlarma.programar(lista) { DispatchQueue.main.async { result(nil) } }
    case "callar":
      let id = (call.arguments as? String) ?? ""
      CaudalAlarma.callar(id: id, hasta: Date().addingTimeInterval(600))
      result(nil)
    case "consumirTocada":
      let d = UserDefaults.standard
      let t = d.dictionary(forKey: CaudalAlarma.claveTocada)
      d.removeObject(forKey: CaudalAlarma.claveTocada)
      result(t)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Quita los avisos de Dart que había y pone estos (las pospuestas desde el aviso se quedan).
  private static func programar(_ lista: [[String: Any]], listo: @escaping () -> Void) {
    let centro = UNUserNotificationCenter.current()
    centro.getPendingNotificationRequests { pendientes in
      let viejos = pendientes.map(\.identifier).filter { $0.hasPrefix(prefijo) }
      centro.removePendingNotificationRequests(withIdentifiers: viejos)
      for aviso in lista { poner(aviso, prefijo: prefijo) }
      listo()
    }
  }

  /// El aviso de la hora y sus repeticiones.
  private static func poner(_ aviso: [String: Any], prefijo: String) {
    let id = (aviso["id"] as? String) ?? ""
    let cuandoMs = (aviso["cuando"] as? NSNumber)?.doubleValue ?? 0
    if id.isEmpty || cuandoMs <= 0 { return }
    let repeticiones = (aviso["repeticiones"] as? NSNumber)?.intValue ?? 5
    let cada = (aviso["cada"] as? NSNumber)?.doubleValue ?? 30
    let sonido = (aviso["sonido"] as? String) ?? ""
    let ahora = Date()
    let centro = UNUserNotificationCenter.current()
    for n in 0...max(0, repeticiones) {
      let fecha = Date(timeIntervalSince1970: cuandoMs / 1000).addingTimeInterval(Double(n) * cada)
      if fecha <= ahora { continue }
      let c = UNMutableNotificationContent()
      c.title = (aviso["titulo"] as? String) ?? "Despertador"
      c.body = (aviso["cuerpo"] as? String) ?? ""
      c.categoryIdentifier = categoria
      c.sound = sonido.isEmpty ? UNNotificationSound.default : UNNotificationSound(named: UNNotificationSoundName(sonido))
      c.threadIdentifier = "caudal_alarma_\(id)"
      var datos = aviso
      datos["n"] = n
      c.userInfo = datos
      let partes = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fecha)
      let disparo = UNCalendarNotificationTrigger(dateMatching: partes, repeats: false)
      let pedido = UNNotificationRequest(
        identifier: "\(prefijo)\(id)|\(Int64(cuandoMs))|\(n)", content: c, trigger: disparo)
      centro.add(pedido, withCompletionHandler: nil)
    }
  }

  /// Fuera los avisos ya mostrados de [id] y las repeticiones que tocan antes de [hasta].
  private static func callar(id: String, hasta: Date) {
    let centro = UNUserNotificationCenter.current()
    func esDeEsta(_ identificador: String) -> Bool {
      for pre in [prefijo, prefijoPospuesta] where identificador.hasPrefix(pre) {
        let partes = identificador.dropFirst(pre.count).split(separator: "|")
        guard partes.count >= 2, String(partes[0]) == id, let ms = Double(partes[1]) else { return false }
        return Date(timeIntervalSince1970: ms / 1000) <= hasta
      }
      return false
    }
    centro.getDeliveredNotifications { entregados in
      centro.removeDeliveredNotifications(withIdentifiers: entregados.map(\.request.identifier).filter(esDeEsta))
    }
    centro.getPendingNotificationRequests { pendientes in
      centro.removePendingNotificationRequests(withIdentifiers: pendientes.map(\.identifier).filter(esDeEsta))
    }
  }

  // MARK: UNUserNotificationCenterDelegate

  /// Con Caudal a la vista, la alarma la toca la app: el aviso no suena encima.
  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if notification.request.content.categoryIdentifier == CaudalAlarma.categoria {
      completionHandler([])
    } else {
      completionHandler([.banner, .sound, .list])
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let contenido = response.notification.request.content
    guard contenido.categoryIdentifier == CaudalAlarma.categoria else {
      completionHandler()
      return
    }
    let datos = contenido.userInfo as? [String: Any] ?? [:]
    let id = (datos["id"] as? String) ?? ""
    let cuandoMs = (datos["cuando"] as? NSNumber)?.doubleValue ?? 0
    // la vez que sonó y sus repeticiones, fuera
    CaudalAlarma.callar(id: id, hasta: Date().addingTimeInterval(60))
    switch response.actionIdentifier {
    case UNNotificationDefaultActionIdentifier:
      // se abre Caudal: allí suena la canción entera (despertador_control.dart)
      UserDefaults.standard.set(["id": id, "cuando": cuandoMs], forKey: CaudalAlarma.claveTocada)
    case "posponer":
      let minutos = (datos["posponer"] as? NSNumber)?.doubleValue ?? 9
      var nuevo = datos
      nuevo["cuando"] = (Date().timeIntervalSince1970 + minutos * 60) * 1000
      nuevo.removeValue(forKey: "n")
      CaudalAlarma.poner(nuevo, prefijo: CaudalAlarma.prefijoPospuesta)
    default:
      break  // «Apagar» o deslizarlo fuera: ya está callada
    }
    completionHandler()
  }
}

// MARK: - Revisión de fondo: avisos, solicitudes, mensajes y versiones nuevas (iPhone)

/// Lo mismo que RevisorNovedades.kt y RevisorVersiones.kt en Android, con Caudal cerrado:
///
/// * avisos del equipo de Caudal (tabla `avisos`, los de «todas» o «ios»),
/// * solicitudes de amistad y mensajes nuevos de este teléfono (`rpc/novedades_dispositivo`, con el
///   token que registra avisos_dispositivo.dart),
/// * una versión nueva del móvil en GitHub (una vez al día; solo si trae su .ipa).
///
/// iOS decide cuándo corre (BGAppRefreshTask): suele ser varias veces al día, más a menudo cuanto más
/// se usa Caudal, y no corre si la persona cerró Caudal deslizándola fuera. Cada cosa se avisa una vez.
enum CaudalFondo {
  static let tarea = "app.caudal.ios.novedades"
  private static let pre = "caudal_fondo."
  private static let base = "https://nztirmwqykbxadidpzzt.supabase.co/rest/v1/"
  private static let clave = "sb_publishable_ga4gKRk0czj044G-xPptSQ_BZ_sTZLl"
  private static let api = "https://api.github.com/repos/alideveloper67/Caudal_AI/releases?per_page=10"

  /// En didFinishLaunching (iOS exige registrar la tarea antes de que termine el arranque).
  static func registrar() {
    _ = BGTaskScheduler.shared.register(forTaskWithIdentifier: tarea, using: nil) { t in
      guard let t = t as? BGAppRefreshTask else { return }
      programar()  // la siguiente
      let trabajo = Task {
        await revisar()
        t.setTaskCompleted(success: true)
      }
      t.expirationHandler = { trabajo.cancel() }
    }
    NotificationCenter.default.addObserver(
      forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
    ) { _ in programar() }
  }

  static func programar() {
    let pedido = BGAppRefreshTaskRequest(identifier: tarea)
    pedido.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
    try? BGTaskScheduler.shared.submit(pedido)
  }

  static func revisar() async {
    await revisarAvisos()
    await revisarNovedades()
    await revisarVersion()
  }

  // MARK: red

  private static func pedir(_ url: String, metodo: String = "GET", cuerpo: [String: Any]? = nil, github: Bool = false) async -> Any? {
    guard let u = URL(string: url) else { return nil }
    var r = URLRequest(url: u, timeoutInterval: 10)
    r.httpMethod = metodo
    r.setValue("application/json", forHTTPHeaderField: "Accept")
    if github {
      r.setValue("Caudal", forHTTPHeaderField: "User-Agent")
      r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    } else {
      r.setValue(clave, forHTTPHeaderField: "apikey")
      r.setValue("Bearer \(clave)", forHTTPHeaderField: "Authorization")
    }
    if let cuerpo = cuerpo {
      r.setValue("application/json", forHTTPHeaderField: "Content-Type")
      r.httpBody = try? JSONSerialization.data(withJSONObject: cuerpo)
    }
    guard let respuesta = try? await URLSession.shared.data(for: r),
      let http = respuesta.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode)
    else { return nil }
    return try? JSONSerialization.jsonObject(with: respuesta.0, options: [.fragmentsAllowed])
  }

  private static func avisar(_ id: String, _ titulo: String, _ texto: String) {
    let c = UNMutableNotificationContent()
    c.title = titulo
    c.body = texto
    c.sound = .default
    UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "caudal_fondo|\(id)", content: c, trigger: nil))
  }

  private static func entero(_ x: Any?) -> Int64 {
    if let n = x as? NSNumber { return n.int64Value }
    if let t = x as? String { return Int64(t) ?? 0 }
    return 0
  }

  // MARK: avisos del equipo

  private static func paraIPhone(_ p: Any?) -> Bool {
    let valores: [String]
    if let l = p as? [Any] {
      valores = l.map { "\($0)" }
    } else if let s = p as? String {
      valores = s.split(separator: ",").map(String.init)
    } else {
      valores = []
    }
    return valores.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.contains { $0 == "todas" || $0 == "ios" }
  }

  private static func vigente(_ caduca: Any?) -> Bool {
    guard let s = (caduca as? String)?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return true }
    let f = ISO8601DateFormatter()
    f.formatOptions = s.count >= 19 ? [.withInternetDateTime] : [.withFullDate]
    let texto = s.count >= 19 ? String(s.prefix(19)).replacingOccurrences(of: " ", with: "T") + "Z" : String(s.prefix(10))
    guard let fecha = f.date(from: texto) else { return true }
    return fecha > Date()
  }

  private static func revisarAvisos() async {
    let url = base + "avisos?select=id,titulo,texto,plataformas,activo,caduca&activo=eq.true&order=id.desc&limit=5"
    guard let lista = await pedir(url) as? [[String: Any]] else { return }
    let d = UserDefaults.standard
    let primeraVez = d.object(forKey: pre + "aviso_max") == nil
    let ultimo = Int64(d.integer(forKey: pre + "aviso_max"))
    var maximo = ultimo
    var pendientes: [[String: Any]] = []
    for a in lista {
      let id = entero(a["id"])
      maximo = max(maximo, id)
      if primeraVez || id <= ultimo || !paraIPhone(a["plataformas"]) || !vigente(a["caduca"]) { continue }
      pendientes.append(a)
    }
    d.set(Int(maximo), forKey: pre + "aviso_max")
    for a in pendientes.sorted(by: { entero($0["id"]) < entero($1["id"]) }) {
      let titulo = (a["titulo"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Aviso de Caudal"
      avisar("aviso_\(entero(a["id"]))", titulo, (a["texto"] as? String) ?? "")
    }
  }

  // MARK: solicitudes y mensajes

  private static func revisarNovedades() async {
    let d = UserDefaults.standard
    // shared_preferences de Flutter guarda en UserDefaults con el prefijo «flutter.»
    guard let token = d.string(forKey: "flutter.caudal_token_aviso"), !token.isEmpty,
      let r = await pedir(base + "rpc/novedades_dispositivo", metodo: "POST", cuerpo: ["p_token": token]) as? [String: Any]
    else { return }
    var avisadas = Set((d.array(forKey: pre + "solicitudes") as? [String]) ?? [])
    for s in (r["solicitudes"] as? [[String: Any]]) ?? [] {
      let id = entero(s["id"])
      if id <= 0 || avisadas.contains("\(id)") { continue }
      avisadas.insert("\(id)")
      let nombre = (s["nombre"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Alguien"
      avisar("amigo_\(id)", "Nueva solicitud de amistad", "\(nombre) quiere ser tu amigo en Caudal")
    }
    let conservar = avisadas.compactMap { Int64($0) }.sorted().suffix(50).map { "\($0)" }
    d.set(Array(conservar), forKey: pre + "solicitudes")
    for m in (r["mensajes"] as? [[String: Any]]) ?? [] {
      let chat: String
      if let t = m["chat"] as? String {
        chat = t
      } else if let n = m["chat"] as? NSNumber {
        chat = n.stringValue
      } else {
        continue
      }
      if chat.isEmpty { continue }
      let ultimo = entero(m["ultimo"])
      let k = pre + "chat_" + chat
      if ultimo <= Int64(d.integer(forKey: k)) { continue }
      d.set(Int(ultimo), forKey: k)
      let cuantos = Int(entero(m["cuantos"]))
      let texto = (m["texto"] as? String) ?? ""
      let nombre = (m["nombre"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Caudal"
      // una por chat: la nueva reemplaza a la anterior
      avisar("chat_\(chat)", nombre, cuantos > 1 ? "\(texto) (+\(cuantos - 1) más)" : texto)
    }
  }

  // MARK: versión nueva

  private static func partes(_ v: String) -> [Int] { v.split(separator: ".").map { Int($0) ?? 0 } }

  private static func esMasNueva(_ a: String, que b: String) -> Bool {
    let x = partes(a), y = partes(b)
    for i in 0..<max(x.count, y.count) {
      let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
      if p != q { return p > q }
    }
    return false
  }

  private static func revisarVersion() async {
    let d = UserDefaults.standard
    let ahora = Date().timeIntervalSince1970
    if ahora - d.double(forKey: pre + "version_mirada") < 20 * 3600 { return }
    guard let lista = await pedir(api, github: true) as? [[String: Any]] else { return }
    d.set(ahora, forKey: pre + "version_mirada")
    let actual = CaudalSalidas.versionApp
    var mejor = ""
    for r in lista where (r["draft"] as? Bool) != true && (r["prerelease"] as? Bool) != true {
      let tag = (r["tag_name"] as? String) ?? ""
      guard tag.hasPrefix("movil-v") else { continue }
      let v = String(tag.dropFirst("movil-v".count))
      let conIpa = ((r["assets"] as? [[String: Any]]) ?? []).contains { (($0["name"] as? String) ?? "").lowercased().hasSuffix(".ipa") }
      if conIpa && esMasNueva(v, que: actual) && (mejor.isEmpty || esMasNueva(v, que: mejor)) { mejor = v }
    }
    if mejor.isEmpty || d.string(forKey: pre + "version_avisada") == mejor { return }
    d.set(mejor, forKey: pre + "version_avisada")
    avisar("version_\(mejor)", "Caudal \(mejor) ya está lista", "Ábrela en AltStore para actualizar (o toca para ver cómo).")
  }
}
