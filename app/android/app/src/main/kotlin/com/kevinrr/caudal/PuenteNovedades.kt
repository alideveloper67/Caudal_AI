package com.kevinrr.caudal

import android.Manifest
import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Canal «caudal/novedades» entre la app (lib/nucleo/notificaciones.dart) y lo nativo:
 *  - la app dice si se ve ("vida"): a la vista, los avisos salen DENTRO de la app; al irse a segundo
 *    plano se revisa una vez en el acto,
 *  - "revisar", "estado" (permisos, bateria, marca), "instante" (encender/apagar el servicio),
 *    "pedirNotificaciones", "abrirInicioAutomatico", "olvidar" (al cerrar sesion).
 * Y hacia la app: "novedad" (lista de avisos para mostrar dentro).
 */
object PuenteNovedades {
    @Volatile
    var appVisible = false
        private set

    private var canal: MethodChannel? = null
    private var actividad: Activity? = null
    private val principal = Handler(Looper.getMainLooper())
    private val trabajo = Executors.newSingleThreadExecutor()

    fun registrar(motor: FlutterEngine, act: Activity) {
        val app = act.applicationContext
        actividad = act
        NotificacionesCaudal.crearCanales(app)
        // al abrir la app: el modo al instante vuelve si estaba encendido
        ServicioAtento.arrancar(app)
        canal = MethodChannel(motor.dartExecutor.binaryMessenger, "caudal/novedades").also { c ->
            c.setMethodCallHandler { llamada, resultado ->
                when (llamada.method) {
                    "vida" -> {
                        val visible = llamada.arguments == true
                        appVisible = visible
                        ConexionAtenta.motivo(app, "app", visible)
                        // al irse a segundo plano: una revision en cuanto haya red
                        if (!visible) RevisorNovedades.revisarYa(app)
                        resultado.success(null)
                    }
                    "revisar" -> {
                        trabajo.execute {
                            val ok = ProcesadorNovedades.revisar(app)
                            principal.post { resultado.success(ok) }
                        }
                    }
                    "estado" -> resultado.success(estado(app))
                    "instante" -> {
                        val si = llamada.arguments == true
                        ServicioAtento.guardarActivo(app, si)
                        if (si) ServicioAtento.arrancar(app) else ServicioAtento.parar(app)
                        resultado.success(null)
                    }
                    "sesion" -> {
                        if (llamada.arguments == false) {
                            // cerro sesion: se apaga el modo al instante y se olvida lo avisado de esa cuenta
                            ServicioAtento.guardarActivo(app, false)
                            ServicioAtento.parar(app)
                            ConexionAtenta.motivo(app, "app", false)
                            app.getSharedPreferences("caudal_novedades", Context.MODE_PRIVATE).edit()
                                .remove("cursores_v2").remove("likes_avisados").remove("reac_avisadas")
                                .remove("chats_mostrados").remove("grupos_mostrados")
                                .remove("etiquetas_avisadas").remove("seguidores_avisados")
                                .remove("juegos_avisados").remove("en_vivo_avisados").remove("momento_avisado")
                                .remove("musica_avisada").apply()
                            NotificacionesCaudal.olvidarTodo(app)
                        } else {
                            // token nuevo: la conexion y el servicio se ponen al dia
                            ServicioAtento.arrancar(app)
                            ConexionAtenta.reiniciar(app)
                            if (appVisible) ConexionAtenta.motivo(app, "app", true)
                        }
                        resultado.success(null)
                    }
                    "pedirNotificaciones" -> {
                        pedirNotificaciones(app)
                        resultado.success(null)
                    }
                    "abrirInicioAutomatico" -> resultado.success(abrirInicioAutomatico(app))
                    else -> resultado.notImplemented()
                }
            }
        }
    }

    fun soltar(act: Activity) {
        if (actividad === act) actividad = null
    }

    private fun estado(ctx: Context): Map<String, Any> {
        val bateria = if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) true else try {
            (ctx.getSystemService(Context.POWER_SERVICE) as PowerManager).isIgnoringBatteryOptimizations(ctx.packageName)
        } catch (_: Exception) {
            false
        }
        return mapOf(
            "notificaciones" to NotificacionesCaudal.permitido(ctx),
            "bateria" to bateria,
            "fabricante" to (Build.MANUFACTURER ?: "").lowercase(),
            "disponible" to ServicioAtento.disponible,
            "corriendo" to ServicioAtento.corriendo,
            "conectada" to ConexionAtenta.conectada,
        )
    }

    /** La pregunta del sistema si todavia se puede; si no (o ya la negaron dos veces), sus ajustes. */
    private fun pedirNotificaciones(ctx: Context) {
        val act = actividad
        if (Build.VERSION.SDK_INT >= 33 && act != null &&
            ctx.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            val prefs = ctx.getSharedPreferences("caudal_novedades", Context.MODE_PRIVATE)
            val veces = prefs.getInt("permiso_veces_guia", 0)
            if (veces < 1 || act.shouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS)) {
                prefs.edit().putInt("permiso_veces_guia", veces + 1).apply()
                act.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 7403)
                return
            }
        }
        val intentos = mutableListOf<Intent>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            intentos.add(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, ctx.packageName))
        }
        intentos.add(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${ctx.packageName}")))
        abrirPrimero(ctx, intentos)
    }

    /**
     * El ajuste de «Inicio automático» / batería de cada marca. Son pantallas internas que cambian entre
     * versiones: se prueban en orden y, si ninguna existe, se abre la información de Caudal.
     */
    fun abrirInicioAutomatico(ctx: Context): Boolean {
        val f = (Build.MANUFACTURER ?: "").lowercase()
        val componentes = when {
            f.contains("xiaomi") || f.contains("redmi") || f.contains("poco") -> listOf(
                "com.miui.securitycenter" to "com.miui.permcenter.autostart.AutoStartManagementActivity",
                "com.miui.powerkeeper" to "com.miui.powerkeeper.ui.HiddenAppsConfigActivity")
            f.contains("huawei") || f.contains("honor") -> listOf(
                "com.huawei.systemmanager" to "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
                "com.huawei.systemmanager" to "com.huawei.systemmanager.optimize.process.ProtectActivity",
                "com.hihonor.systemmanager" to "com.hihonor.systemmanager.startupmgr.ui.StartupNormalAppListActivity")
            f.contains("oppo") || f.contains("realme") || f.contains("oneplus") -> listOf(
                "com.coloros.safecenter" to "com.coloros.safecenter.permission.startup.StartupAppListActivity",
                "com.coloros.safecenter" to "com.coloros.safecenter.startupapp.StartupAppListActivity",
                "com.oppo.safe" to "com.oppo.safe.permission.startup.StartupAppListActivity")
            f.contains("vivo") || f.contains("iqoo") -> listOf(
                "com.vivo.permissionmanager" to "com.vivo.permissionmanager.activity.BgStartUpManagerActivity",
                "com.iqoo.secure" to "com.iqoo.secure.ui.phoneoptimize.BgStartUpManager")
            f.contains("samsung") -> listOf(
                "com.samsung.android.lool" to "com.samsung.android.sm.battery.ui.BatteryActivity",
                "com.samsung.android.sm" to "com.samsung.android.sm.battery.ui.BatteryActivity")
            else -> emptyList()
        }
        val intentos = componentes.map { (p, c) -> Intent().setComponent(ComponentName(p, c)) }.toMutableList()
        intentos.add(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${ctx.packageName}")))
        return abrirPrimero(ctx, intentos)
    }

    private fun abrirPrimero(ctx: Context, intentos: List<Intent>): Boolean {
        val desde: Context = actividad ?: ctx
        for (i in intentos) {
            try {
                if (desde !is Activity) i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                desde.startActivity(i)
                return true
            } catch (_: Exception) {
            }
        }
        return false
    }

    /** Con la app a la vista: los avisos se muestran dentro (si la app no responde, como notificacion). */
    object Presentador : PresentadorNovedades {
        override fun mostrar(ctx: Context, lista: List<Novedad>) {
            val c = canal
            if (c == null) {
                NotificacionesCaudal.mostrar(ctx, lista)
                return
            }
            val datos = lista.map {
                mapOf(
                    "tipo" to it.tipo, "titulo" to it.titulo, "texto" to it.texto, "enlace" to it.enlace,
                    "nombre" to it.nombre, "usuario" to it.usuario, "foto_url" to it.fotoUrl,
                    "conv_tipo" to it.convTipo, "conv_id" to it.convId, "es_grupo" to it.esGrupo,
                    "recientes" to it.recientes.map { m ->
                        mapOf("autor" to m.autor, "foto_url" to m.fotoUrl, "texto" to m.texto, "ms" to m.ms)
                    },
                )
            }
            principal.post {
                try {
                    c.invokeMethod("novedad", datos, object : MethodChannel.Result {
                        override fun success(result: Any?) {
                            if (result != true) NotificacionesCaudal.mostrar(ctx, lista)
                        }

                        override fun error(code: String, msg: String?, details: Any?) {
                            NotificacionesCaudal.mostrar(ctx, lista)
                        }

                        override fun notImplemented() {
                            NotificacionesCaudal.mostrar(ctx, lista)
                        }
                    })
                } catch (_: Exception) {
                    NotificacionesCaudal.mostrar(ctx, lista)
                }
            }
        }

        override fun retirar(ctx: Context, ids: List<Int>) = NotificacionesCaudal.retirar(ctx, ids)
    }
}
