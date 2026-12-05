package com.kevinrr.caudal

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Handler
import android.os.Looper
import android.view.View
import android.widget.RemoteViews
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

/**
 * El widget grande (4x2, se puede agrandar) con la letra en vivo: la carátula difuminada de
 * fondo, título y artista, el verso que suena en grande y el siguiente más tenue, y play/pausa
 * y siguiente.
 *
 * Lo que suena (título, carátula, si está sonando) lo comparte con el widget pequeño
 * ([CaudalWidget.Puente], preferencias `caudal_widget`). El verso llega de Dart por el canal
 * `caudal/widget_letra` (reproduccion/widget_letra.dart), con la misma lógica que la letra de la
 * pantalla bloqueada: solo cuando CAMBIA de verso, y entonces solo se cambian los dos textos
 * (partiallyUpdateAppWidget), sin volver a mandar la imagen. Dart solo calcula versos mientras
 * haya un widget de estos puesto (se lo avisan [onEnabled] y [onDisabled]).
 */
class CaudalWidgetLetra : AppWidgetProvider() {

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        pintar(context, manager, ids)
    }

    override fun onEnabled(context: Context) {
        Puente.avisarHay(true)
    }

    override fun onDisabled(context: Context) {
        Puente.avisarHay(false)
    }

    companion object {
        /** Cuánto se enseña «Buscando la letra…» tras cambiar de canción antes de «Sin letra». */
        private const val BUSCANDO_MS = 5000L

        /** Se hizo al menos un pintado completo en este proceso (sin él, el parcial no vale). */
        @Volatile
        private var pintado = false

        private fun ids(context: Context): IntArray = try {
            AppWidgetManager.getInstance(context)
                .getAppWidgetIds(ComponentName(context, CaudalWidgetLetra::class.java))
        } catch (_: Exception) {
            IntArray(0)
        }

        fun hay(context: Context) = ids(context).isNotEmpty()

        /** Todo de nuevo (otra canción, play/pausa, otra carátula). */
        fun refrescar(context: Context) {
            val ids = ids(context)
            if (ids.isNotEmpty()) pintar(context, AppWidgetManager.getInstance(context), ids)
        }

        /** Solo cambió el verso: se cambian los dos textos y nada más. */
        fun refrescarVerso(context: Context) {
            val ids = ids(context)
            if (ids.isEmpty()) return
            val manager = AppWidgetManager.getInstance(context)
            if (!pintado) {
                pintar(context, manager, ids)
                return
            }
            val v = RemoteViews(context.packageName, R.layout.widget_caudal_letra)
            ponerVerso(context, v)
            try {
                manager.partiallyUpdateAppWidget(ids, v)
            } catch (_: Exception) {
                pintar(context, manager, ids)
            }
        }

        private fun prefsLetra(context: Context) =
            context.applicationContext.getSharedPreferences("caudal_widget_letra", Context.MODE_PRIVATE)

        /** (verso, siguiente, ¿es un verso de verdad?) según lo que suena y lo último que llegó. */
        private fun verso(context: Context): Triple<String, String, Boolean> {
            val p = CaudalWidget.Puente.prefs(context)
            if (!p.getBoolean("hay", false)) {
                return Triple("Tu música, con la letra en vivo", "Toca para abrir Caudal", false)
            }
            val l = prefsLetra(context)
            val linea = l.getString("linea", "") ?: ""
            val deEsta = (l.getString("titulo", "") ?: "") == (p.getString("titulo", "") ?: "")
            if (linea.isNotBlank() && deEsta) {
                return Triple(linea, l.getString("siguiente", "") ?: "", true)
            }
            val desde = l.getLong("quitada", 0L)
            return if (System.currentTimeMillis() - desde < BUSCANDO_MS) {
                Triple("Buscando la letra…", "", false)
            } else {
                Triple("Sin letra para esta canción", "Disfruta la música ♪", false)
            }
        }

        private fun ponerVerso(context: Context, v: RemoteViews) {
            val (linea, siguiente, deVerdad) = verso(context)
            v.setTextViewText(R.id.letra_linea, linea)
            v.setTextColor(R.id.letra_linea, if (deVerdad) 0xFFFFFFFF.toInt() else 0xCCFFFFFF.toInt())
            v.setTextViewText(R.id.letra_siguiente, siguiente)
            v.setViewVisibility(R.id.letra_siguiente, if (siguiente.isBlank()) View.GONE else View.VISIBLE)
        }

        private fun abrirApp(context: Context): PendingIntent = PendingIntent.getActivity(
            context, 20,
            Intent(context, MainActivity::class.java)
                .setAction(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_LAUNCHER),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        /** Los botones los atiende el widget pequeño (CaudalWidget.onReceive): misma lógica. */
        private fun difusion(context: Context, accion: String, codigo: Int): PendingIntent =
            PendingIntent.getBroadcast(
                context, codigo,
                Intent(context, CaudalWidget::class.java).setAction(accion),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )

        private fun pintar(context: Context, manager: AppWidgetManager, ids: IntArray) {
            val p = CaudalWidget.Puente.prefs(context)
            val vivo = CaudalWidget.Puente.vivo(context)
            val hay = p.getBoolean("hay", false)
            val sonando = vivo && p.getBoolean("sonando", false)
            val v = RemoteViews(context.packageName, R.layout.widget_caudal_letra)

            v.setTextViewText(R.id.letra_titulo, if (hay) p.getString("titulo", "") else "Caudal")
            val artista = if (hay) p.getString("artista", "") ?: "" else "Letra en vivo"
            v.setTextViewText(R.id.letra_artista, if (hay && !sonando) "En pausa · $artista" else artista)

            val caratula = if (hay) CaudalWidget.Puente.caratula(context) else null
            if (caratula != null) {
                v.setImageViewBitmap(R.id.letra_caratula, caratula)
            } else {
                v.setImageViewResource(R.id.letra_caratula, R.mipmap.ic_launcher)
            }
            val fondo = if (hay) fondo(context) else null
            if (fondo != null) {
                v.setImageViewBitmap(R.id.letra_fondo, fondo)
                v.setViewVisibility(R.id.letra_fondo, View.VISIBLE)
            } else {
                v.setViewVisibility(R.id.letra_fondo, View.GONE)
            }
            ponerVerso(context, v)

            v.setImageViewResource(
                R.id.letra_alternar,
                if (sonando) R.drawable.ic_widget_pausa else R.drawable.ic_widget_play
            )
            v.setContentDescription(R.id.letra_alternar, if (sonando) "Pausar" else "Reproducir")
            v.setViewVisibility(R.id.letra_siguiente_boton, if (hay) View.VISIBLE else View.GONE)

            val abrir = abrirApp(context)
            v.setOnClickPendingIntent(R.id.letra_raiz, abrir)
            // sin la app corriendo, play abre la app (no pone música sola)
            v.setOnClickPendingIntent(
                R.id.letra_alternar,
                if (vivo && hay) difusion(context, CaudalWidget.ACCION_ALTERNAR, 21) else abrir
            )
            v.setOnClickPendingIntent(
                R.id.letra_siguiente_boton,
                difusion(context, CaudalWidget.ACCION_SIGUIENTE, 22)
            )
            try {
                manager.updateAppWidget(ids, v)
                pintado = true
            } catch (_: Exception) {
            }
        }

        // ---------- la carátula difuminada ----------

        private fun archivoFondo(context: Context) = File(context.filesDir, "widget_letra_fondo.png")

        private fun fondo(context: Context): Bitmap? {
            val f = archivoFondo(context)
            return if (f.exists()) BitmapFactory.decodeFile(f.path) else null
        }

        /**
         * La carátula muy pequeña y desenfocada (se guarda una vez por canción, desde el hilo que
         * guarda la carátula). Al estirarla en el widget queda un fondo suave de sus colores; el
         * velo oscuro del diseño hace que la letra se lea siempre.
         */
        fun prepararFondo(context: Context, bmp: Bitmap?) {
            val destino = archivoFondo(context)
            if (bmp == null) {
                destino.delete()
                return
            }
            try {
                val chica = Bitmap.createScaledBitmap(bmp, 48, 48, true).copy(Bitmap.Config.ARGB_8888, true)
                desenfocar(chica, 4)
                FileOutputStream(destino).use { chica.compress(Bitmap.CompressFormat.PNG, 100, it) }
            } catch (_: Exception) {
                destino.delete()
            }
        }

        /** Desenfoque de caja, tres pasadas (casi gaussiano). Sobre 48x48 es instantáneo. */
        private fun desenfocar(b: Bitmap, radio: Int) {
            val w = b.width
            val h = b.height
            val px = IntArray(w * h)
            b.getPixels(px, 0, w, 0, 0, w, h)
            val tmp = IntArray(w * h)
            repeat(3) {
                pasada(px, tmp, w, h, radio, horizontal = true)
                pasada(tmp, px, w, h, radio, horizontal = false)
            }
            b.setPixels(px, 0, w, 0, 0, w, h)
        }

        private fun pasada(de: IntArray, a: IntArray, w: Int, h: Int, r: Int, horizontal: Boolean) {
            val largo = if (horizontal) w else h
            val filas = if (horizontal) h else w
            for (f in 0 until filas) {
                for (i in 0 until largo) {
                    var sr = 0
                    var sg = 0
                    var sb = 0
                    var n = 0
                    for (k in -r..r) {
                        val j = (i + k).coerceIn(0, largo - 1)
                        val c = if (horizontal) de[f * w + j] else de[j * w + f]
                        sr += (c shr 16) and 0xFF
                        sg += (c shr 8) and 0xFF
                        sb += c and 0xFF
                        n++
                    }
                    val color = (0xFF shl 24) or ((sr / n) shl 16) or ((sg / n) shl 8) or (sb / n)
                    if (horizontal) a[f * w + i] = color else a[i * w + f] = color
                }
            }
        }
    }

    /** El canal con Dart (reproduccion/widget_letra.dart). */
    object Puente {
        private var canal: MethodChannel? = null
        private val principal = Handler(Looper.getMainLooper())

        fun registrar(engine: FlutterEngine, context: Context) {
            val app = context.applicationContext
            val c = MethodChannel(engine.dartExecutor.binaryMessenger, "caudal/widget_letra")
            c.setMethodCallHandler { llamada, resultado ->
                when (llamada.method) {
                    "hay" -> resultado.success(hay(app))
                    "mostrar" -> {
                        val m = llamada.arguments as? Map<*, *> ?: emptyMap<String, Any>()
                        prefsLetra(app).edit()
                            .putString("titulo", m["titulo"] as? String ?: "")
                            .putString("linea", m["linea"] as? String ?: "")
                            .putString("siguiente", m["siguiente"] as? String ?: "")
                            .apply()
                        refrescarVerso(app)
                        resultado.success(null)
                    }
                    "quitar" -> {
                        prefsLetra(app).edit()
                            .putString("linea", "")
                            .putString("siguiente", "")
                            .putLong("quitada", System.currentTimeMillis())
                            .apply()
                        refrescarVerso(app)
                        // pasado el rato de «Buscando la letra…», si no llegó ninguna: «Sin letra»
                        principal.postDelayed({ refrescarVerso(app) }, BUSCANDO_MS + 200)
                        resultado.success(null)
                    }
                    else -> resultado.notImplemented()
                }
            }
            canal = c
        }

        /** Se puso el primer widget grande o se quitó el último: Dart enciende o apaga los versos. */
        fun avisarHay(hay: Boolean) {
            val c = canal ?: return
            principal.post {
                try {
                    c.invokeMethod("hay", hay)
                } catch (_: Exception) {
                }
            }
        }
    }
}
