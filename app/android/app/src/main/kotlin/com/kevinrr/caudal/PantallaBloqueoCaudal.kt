package com.kevinrr.caudal

import android.Manifest
import android.app.KeyguardManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

/**
 * «Letra en la pantalla de bloqueo» (beneficio de donador): la PANTALLA DE BLOQUEO DE CAUDAL.
 *
 * La app (lib/nucleo/pantalla_bloqueo_caudal.dart) manda aquí lo que suena SOLO cuando cambia: la canción,
 * si suena o está en pausa y el verso. Esto guarda el ultimo estado y, mientras el beneficio está encendido,
 * escucha «se encendió la pantalla»: si el teléfono está bloqueado y hay música sonando, abre
 * PantallaBloqueoActivity encima del bloqueo (sin desbloquear nada).
 *
 * Nunca enciende la pantalla por su cuenta: solo se abre cuando la persona la enciende. Si Android o la marca
 * del teléfono no deja abrirla desde segundo plano, se prueba una vez con un aviso de pantalla completa
 * (silencioso, el mismo mecanismo del despertador) y, si tampoco, se le avisa a la app para que lo explique.
 * En todos los casos la música y la notificación de siempre siguen igual.
 */
object PantallaBloqueoCaudal {
    private const val CANAL_AVISO = "caudal_pantalla_bloqueo"
    private const val NOTIF = 7411

    data class Cancion(val clave: String, val titulo: String, val artista: String, val caratula: String,
                       val hayLetra: Boolean)

    data class Verso(val anterior: String, val linea: String, val siguiente: String)

    /** La carátula ya leída y sus colores (para no volver a bajarla al encender la pantalla otra vez). */
    class Arte(val origen: String, val imagen: Bitmap?, val arriba: Int, val abajo: Int, val acento: Int)

    @Volatile var cancion: Cancion? = null
        private set
    @Volatile var verso: Verso? = null
        private set
    @Volatile var sonando: Boolean = false
        private set
    @Volatile var arte: Arte? = null
        private set

    /** ¿Está abierta la pantalla? (la pone PantallaBloqueoActivity) */
    @Volatile var abierta: Boolean = false

    /** La pantalla abierta se apunta aquí para repintarse; `cerrar` le pide que se vaya. */
    @Volatile var alCambiar: (() -> Unit)? = null
    @Volatile var alCerrar: (() -> Unit)? = null

    private var activa = false
    private var receptor: BroadcastReceiver? = null
    private var canal: MethodChannel? = null
    private val manos = Handler(Looper.getMainLooper())
    private val obrero = Executors.newSingleThreadExecutor()
    private var intento = 0

    // ------------------------------------------------------------ canal con la app

    fun registrar(motor: FlutterEngine, contexto: Context) {
        val app = contexto.applicationContext
        val c = MethodChannel(motor.dartExecutor.binaryMessenger, "caudal/pantalla_bloqueo")
        canal = c
        c.setMethodCallHandler { llamada, resultado ->
            val m = llamada.arguments as? Map<*, *> ?: emptyMap<String, Any>()
            when (llamada.method) {
                "configurar" -> configurar(app, m["activa"] == true)
                "cancion" -> ponerCancion(app, Cancion(
                    clave = m["clave"] as? String ?: "",
                    titulo = m["titulo"] as? String ?: "",
                    artista = m["artista"] as? String ?: "",
                    caratula = m["caratula"] as? String ?: "",
                    hayLetra = m["hay_letra"] == true,
                ))
                "verso" -> {
                    verso = Verso(
                        anterior = m["anterior"] as? String ?: "",
                        linea = m["linea"] as? String ?: "",
                        siguiente = m["siguiente"] as? String ?: "",
                    )
                    avisarPantalla()
                }
                "estado" -> {
                    sonando = m["sonando"] == true
                    avisarPantalla()
                }
                "quitar" -> quitar()
                "abrir_ajustes" -> abrirAjustes(app)
                else -> {
                    resultado.notImplemented()
                    return@setMethodCallHandler
                }
            }
            resultado.success(null)
        }
    }

    private fun avisarApp(que: String) {
        manos.post {
            try {
                canal?.invokeMethod("aviso", que)
            } catch (_: Exception) {
            }
        }
    }

    private fun avisarPantalla() {
        alCambiar?.invoke()
    }

    // ------------------------------------------------------------ estado

    private fun ponerCancion(ctx: Context, c: Cancion) {
        val antes = cancion
        cancion = c
        if (antes?.clave != c.clave) verso = null
        if (arte?.origen != c.caratula) {
            arte = null
            // solo se lee la carátula si la pantalla está abierta; si no, al abrirla (nada con la pantalla apagada)
            if (abierta) cargarArte(ctx, c.caratula)
        }
        avisarPantalla()
    }

    private fun quitar() {
        cancion = null
        verso = null
        sonando = false
        alCerrar?.invoke()
    }

    /** Lee la carátula y sus colores en otro hilo; al terminar repinta la pantalla abierta. */
    fun cargarArte(ctx: Context, origen: String) {
        if (arte?.origen == origen) return
        val app = ctx.applicationContext
        obrero.execute {
            val bmp = try {
                leerImagen(app, origen)
            } catch (_: Throwable) {
                null
            }
            val (arriba, abajo, acento) = ColoresCaratula.de(bmp)
            if (cancion?.caratula == origen) {
                arte = Arte(origen, bmp, arriba, abajo, acento)
                manos.post { avisarPantalla() }
            }
        }
    }

    private fun leerImagen(ctx: Context, origen: String): Bitmap? {
        if (origen.isBlank()) return null
        val opciones = BitmapFactory.Options().apply { inPreferredConfig = Bitmap.Config.ARGB_8888 }
        if (origen.startsWith("http")) {
            val con = URL(origen).openConnection() as HttpURLConnection
            con.connectTimeout = 5000
            con.readTimeout = 6000
            return try {
                con.inputStream.use { entrada ->
                    val bytes = entrada.readBytes()
                    if (bytes.size > 4 * 1024 * 1024) null else reducir(BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opciones))
                }
            } finally {
                con.disconnect()
            }
        }
        val ruta = if (origen.startsWith("file://")) Uri.parse(origen).path ?: return null else origen
        val f = File(ruta)
        if (!f.isFile || f.length() > 8 * 1024 * 1024) return null
        return reducir(BitmapFactory.decodeFile(f.absolutePath, opciones))
    }

    /** Una carátula de más de 720 px no se ve mejor en la pantalla y ocupa memoria. */
    private fun reducir(b: Bitmap?): Bitmap? {
        if (b == null) return null
        val lado = maxOf(b.width, b.height)
        if (lado <= 720) return b
        val k = 720f / lado
        return Bitmap.createScaledBitmap(b, (b.width * k).toInt().coerceAtLeast(1), (b.height * k).toInt().coerceAtLeast(1), true)
    }

    // ------------------------------------------------------------ al encender la pantalla

    private fun configurar(ctx: Context, si: Boolean) {
        if (si == activa) return
        activa = si
        if (si) {
            val r = object : BroadcastReceiver() {
                override fun onReceive(c: Context, i: Intent) {
                    if (i.action == Intent.ACTION_SCREEN_ON) alEncender(c.applicationContext)
                }
            }
            try {
                ContextCompat.registerReceiver(ctx, r, IntentFilter(Intent.ACTION_SCREEN_ON), ContextCompat.RECEIVER_EXPORTED) // avisos protegidos: solo los manda el sistema
                receptor = r
            } catch (_: Exception) {
                activa = false
            }
        } else {
            try {
                receptor?.let { ctx.unregisterReceiver(it) }
            } catch (_: Exception) {
            }
            receptor = null
            quitar()
        }
    }

    private fun bloqueado(ctx: Context): Boolean = try {
        (ctx.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager).isKeyguardLocked
    } catch (_: Exception) {
        false
    }

    private fun encendida(ctx: Context): Boolean = try {
        (ctx.getSystemService(Context.POWER_SERVICE) as PowerManager).isInteractive
    } catch (_: Exception) {
        false
    }

    private fun alEncender(ctx: Context) {
        if (!activa || !sonando || cancion == null || abierta || !bloqueado(ctx)) return
        val este = ++intento
        val abrir = Intent(ctx, PantallaBloqueoActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION)
        try {
            ctx.startActivity(abrir)
        } catch (_: Exception) {
        }
        // si Android no la dejó abrir desde segundo plano, se prueba con el aviso de pantalla completa
        manos.postDelayed({
            if (este != intento || abierta) return@postDelayed
            if (!encendida(ctx) || !bloqueado(ctx) || !sonando) return@postDelayed
            val puesto = avisoPantallaCompleta(ctx)
            manos.postDelayed({
                cancelarAviso(ctx)
                if (este == intento && !abierta && encendida(ctx) && bloqueado(ctx)) avisarApp("bloqueada")
            }, if (puesto) 2500L else 0L)
        }, 800)
    }

    /** La pantalla se abrió bien: se quita el aviso (si se usó) y la app deja de explicar el bloqueo. */
    fun alAbrir(ctx: Context) {
        abierta = true
        cancelarAviso(ctx)
        avisarApp("abierta")
        cancion?.let { cargarArte(ctx, it.caratula) }
    }

    private fun avisoPantallaCompleta(ctx: Context): Boolean {
        try {
            if (Build.VERSION.SDK_INT >= 33 &&
                ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
            ) return false
            val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (Build.VERSION.SDK_INT >= 34 && !nm.canUseFullScreenIntent()) return false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && nm.getNotificationChannel(CANAL_AVISO) == null) {
                // importancia alta (la pide la pantalla completa) pero sin sonido ni vibración: dura un instante
                nm.createNotificationChannel(NotificationChannel(CANAL_AVISO, "Pantalla de bloqueo de Caudal",
                    NotificationManager.IMPORTANCE_HIGH).apply {
                    description = "Abre la letra en vivo al encender la pantalla"
                    setSound(null, null)
                    enableVibration(false)
                    enableLights(false)
                    setShowBadge(false)
                })
            }
            val pantalla = PendingIntent.getActivity(ctx, 7412,
                Intent(ctx, PantallaBloqueoActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            val c = cancion
            val n = NotificationCompat.Builder(ctx, CANAL_AVISO)
                .setSmallIcon(R.drawable.ic_notificacion)
                .setContentTitle(c?.titulo?.ifBlank { null } ?: "Caudal")
                .setContentText("Letra en vivo")
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_STATUS)
                .setSilent(true)
                .setOnlyAlertOnce(true)
                .setAutoCancel(true)
                .setTimeoutAfter(4000)
                .setContentIntent(pantalla)
                .setFullScreenIntent(pantalla, true)
                .build()
            NotificationManagerCompat.from(ctx).notify(NOTIF, n)
            return true
        } catch (_: Exception) {
            return false
        }
    }

    private fun cancelarAviso(ctx: Context) {
        try {
            NotificationManagerCompat.from(ctx).cancel(NOTIF)
        } catch (_: Exception) {
        }
    }

    private fun abrirAjustes(ctx: Context) {
        try {
            ctx.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${ctx.packageName}"))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (_: Exception) {
        }
    }
}

/** Los colores del fondo salen de la carátula: un tono vivo arriba, uno hondo abajo y un acento. */
object ColoresCaratula {
    private const val BASE = 0xFF1A1030.toInt()

    fun de(b: Bitmap?): Triple<Int, Int, Int> {
        if (b == null) return Triple(BASE, 0xFF06070A.toInt(), 0xFF22D3EE.toInt())
        val p = try {
            Bitmap.createScaledBitmap(b, 24, 24, true)
        } catch (_: Throwable) {
            return Triple(BASE, 0xFF06070A.toInt(), 0xFF22D3EE.toInt())
        }
        var sr = 0L
        var sg = 0L
        var sb = 0L
        var n = 0
        var vivo = 0
        var mejor = -1f
        val hsv = FloatArray(3)
        for (y in 0 until p.height) for (x in 0 until p.width) {
            val c = p.getPixel(x, y)
            val r = (c shr 16) and 0xFF
            val g = (c shr 8) and 0xFF
            val bl = c and 0xFF
            sr += r; sg += g; sb += bl; n++
            android.graphics.Color.RGBToHSV(r, g, bl, hsv)
            // lo más vivo: saturado y ni muy oscuro ni muy claro
            val nota = hsv[1] * (1f - kotlin.math.abs(hsv[2] - 0.65f))
            if (nota > mejor) {
                mejor = nota
                vivo = c
            }
        }
        if (p != b) p.recycle()
        val prom = android.graphics.Color.rgb((sr / n).toInt(), (sg / n).toInt(), (sb / n).toInt())
        if (mejor < 0.12f) vivo = prom
        val arriba = mezclar(vivo, 0xFF000000.toInt(), 0.42f)
        val abajo = mezclar(prom, 0xFF000000.toInt(), 0.86f)
        android.graphics.Color.RGBToHSV((vivo shr 16) and 0xFF, (vivo shr 8) and 0xFF, vivo and 0xFF, hsv)
        hsv[1] = hsv[1].coerceAtMost(0.75f)
        hsv[2] = hsv[2].coerceAtLeast(0.85f)
        return Triple(arriba, abajo, android.graphics.Color.HSVToColor(hsv))
    }

    fun mezclar(a: Int, b: Int, t: Float): Int {
        fun canal(x: Int, y: Int) = (x + (y - x) * t).toInt().coerceIn(0, 255)
        return android.graphics.Color.rgb(
            canal((a shr 16) and 0xFF, (b shr 16) and 0xFF),
            canal((a shr 8) and 0xFF, (b shr 8) and 0xFF),
            canal(a and 0xFF, b and 0xFF))
    }
}
