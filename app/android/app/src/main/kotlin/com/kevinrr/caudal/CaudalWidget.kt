package com.kevinrr.caudal

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.util.SizeF
import android.view.KeyEvent
import android.view.View
import android.widget.RemoteViews
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import kotlin.concurrent.thread

/**
 * Widget de la pantalla de inicio. Dos tamaños, el lanzador elige según el espacio:
 *
 * - **Compacto (4x1):** carátula, título, anterior / play-pausa / siguiente.
 * - **Grande (4x2 o más):** al estilo de los reproductores grandes, pero nuestro: el fondo es un
 *   degradado con el color de la carátula, la mascotita elegida baila en la esquina mientras suena
 *   (y se queda quieta en pausa), y abajo va la fila «A continuación» con las 5 que siguen: tocar
 *   una la pone a sonar. Sin nada sonando, invita a abrir Caudal.
 *
 * Dart (widget_inicio.dart) publica lo que suena por el canal `caudal/widget`; aquí se guarda en
 * preferencias y se pinta. Los botones vuelven a Dart por el mismo canal mientras la app está viva.
 * Si el proceso murió, el botón de play abre la app (arrancar el servicio de música en frío desde
 * un widget no es fiable en Android 12+). Todo lo que falle al pintar deja el widget como estaba:
 * nunca se toca la reproducción desde aquí.
 */
class CaudalWidget : AppWidgetProvider() {

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        pintar(context, manager, ids)
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, opciones: Bundle) {
        // lo agrandaron o achicaron: otro diseño y otro tamaño de fondo
        pintar(context, manager, intArrayOf(id))
    }

    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            ACCION_ALTERNAR -> tocar(context, "alternar", KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE)
            ACCION_SIGUIENTE -> tocar(context, "siguiente", KeyEvent.KEYCODE_MEDIA_NEXT)
            ACCION_ANTERIOR -> tocar(context, "anterior", KeyEvent.KEYCODE_MEDIA_PREVIOUS)
            ACCION_SALTAR -> saltar(context, intent.getIntExtra(EXTRA_INDICE, -1))
            else -> super.onReceive(context, intent)
        }
    }

    companion object {
        const val ACCION_ALTERNAR = "com.kevinrr.caudal.widget.ALTERNAR"
        const val ACCION_SIGUIENTE = "com.kevinrr.caudal.widget.SIGUIENTE"
        const val ACCION_ANTERIOR = "com.kevinrr.caudal.widget.ANTERIOR"
        const val ACCION_SALTAR = "com.kevinrr.caudal.widget.SALTAR"
        private const val EXTRA_INDICE = "indice"
        private const val MAX_PROXIMAS = 5

        private val idsProximas = intArrayOf(
            R.id.widget_prox0, R.id.widget_prox1, R.id.widget_prox2, R.id.widget_prox3, R.id.widget_prox4
        )
        private val idsCuadros = intArrayOf(
            R.id.widget_mascota_c0, R.id.widget_mascota_c1, R.id.widget_mascota_c2, R.id.widget_mascota_c3
        )

        /**
         * Un toque de play/pausa, anterior o siguiente (de este widget, del grande con la letra o del
         * atajo de Ajustes rápidos): a Dart si la app está viva; si no, abre la app.
         */
        fun tocar(context: Context, metodo: String, tecla: Int) {
            val canal = Puente.canal
            if (Puente.vivo(context) && canal != null) {
                Handler(Looper.getMainLooper()).post { canal.invokeMethod(metodo, null) }
                return
            }
            if (Puente.vivo(context)) {
                // motor sin actividad (p. ej. lo arranco Android Auto): tecla multimedia
                mandarTecla(context, tecla)
                return
            }
            // la app no esta corriendo: abrirla y dejar el widget en reposo
            Puente.marcarDormido(context)
            try {
                context.startActivity(abrirApp(context).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            } catch (_: Exception) {
            }
            refrescar(context)
        }

        /** Un toque en una canción de «A continuación»: Dart comprueba que siga ahí antes de saltar. */
        private fun saltar(context: Context, indice: Int) {
            val canal = Puente.canal
            if (indice < 0 || !Puente.vivo(context) || canal == null) {
                tocar(context, "alternar", KeyEvent.KEYCODE_MEDIA_PLAY)
                return
            }
            val claves = Puente.leerLista(Puente.prefs(context).getString("proximas_claves", "[]"))
            val clave = claves.getOrNull(indice) ?: return
            Handler(Looper.getMainLooper()).post {
                canal.invokeMethod("saltar", mapOf("indice" to indice, "clave" to clave))
            }
        }

        /** Una tecla multimedia al servicio de música (pulsar y soltar), como unos audífonos. */
        fun mandarTecla(context: Context, tecla: Int) {
            val receptor = ComponentName(context.packageName, "com.ryanheise.audioservice.MediaButtonReceiver")
            for (accion in intArrayOf(KeyEvent.ACTION_DOWN, KeyEvent.ACTION_UP)) {
                context.sendBroadcast(
                    Intent(Intent.ACTION_MEDIA_BUTTON)
                        .setComponent(receptor)
                        .putExtra(Intent.EXTRA_KEY_EVENT, KeyEvent(accion, tecla))
                )
            }
        }

        fun refrescar(context: Context) {
            try {
                val manager = AppWidgetManager.getInstance(context)
                val ids = manager.getAppWidgetIds(ComponentName(context, CaudalWidget::class.java))
                if (ids.isNotEmpty()) pintar(context, manager, ids)
            } catch (_: Exception) {
            }
            // lo mismo para el widget grande con la letra y el atajo de Ajustes rápidos
            CaudalWidgetLetra.refrescar(context)
            CaudalTile.refrescar(context)
        }

        private fun abrirApp(context: Context): Intent =
            Intent(context, MainActivity::class.java)
                .setAction(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_LAUNCHER)

        private fun difusion(context: Context, accion: String, codigo: Int, indice: Int = -1): PendingIntent {
            val intent = Intent(context, CaudalWidget::class.java).setAction(accion)
            if (indice >= 0) intent.putExtra(EXTRA_INDICE, indice)
            return PendingIntent.getBroadcast(
                context, codigo, intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }

        private fun pintar(context: Context, manager: AppWidgetManager, ids: IntArray) {
            for (id in ids) {
                try {
                    val opciones = manager.getAppWidgetOptions(id)
                    val vistas = if (Build.VERSION.SDK_INT >= 31) {
                        // el lanzador elige el diseño según el espacio que tenga en cada momento
                        val (ancho, alto) = tamano(context, opciones)
                        RemoteViews(
                            mapOf(
                                SizeF(110f, 40f) to compacto(context),
                                SizeF(180f, 100f) to grande(context, ancho, alto)
                            )
                        )
                    } else {
                        val (ancho, alto) = tamano(context, opciones)
                        if (alto >= 100) grande(context, ancho, alto) else compacto(context)
                    }
                    manager.updateAppWidget(id, vistas)
                } catch (_: Exception) {
                    // si algo falla al pintar, el widget se queda como estaba
                }
            }
        }

        /** Ancho y alto (dp) del widget en vertical; si el lanzador no lo dice, el 4x2 de siempre. */
        private fun tamano(context: Context, o: Bundle?): Pair<Int, Int> {
            val ancho = o?.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 0) ?: 0
            val alto = o?.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 0) ?: 0
            return Pair(if (ancho > 0) ancho else 300, if (alto > 0) alto else 150)
        }

        private fun abrirPendiente(context: Context) = PendingIntent.getActivity(
            context, 0, abrirApp(context),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        /** Lo común a los dos tamaños: textos, carátula y los tres botones. */
        private fun base(context: Context, v: RemoteViews, playOscuro: Boolean) {
            val p = Puente.prefs(context)
            val vivo = Puente.vivo(context)
            val hay = p.getBoolean("hay", false)
            val sonando = vivo && p.getBoolean("sonando", false)

            v.setTextViewText(R.id.widget_titulo, if (hay) p.getString("titulo", "") else "Caudal")
            v.setTextViewText(
                R.id.widget_artista,
                if (hay) p.getString("artista", "") else "Toca para escuchar música"
            )
            val caratula = if (hay) Puente.caratulaRedonda(context) else null
            if (caratula != null) {
                v.setImageViewBitmap(R.id.widget_caratula, caratula)
            } else {
                v.setImageViewResource(R.id.widget_caratula, R.mipmap.ic_launcher)
            }
            v.setImageViewResource(
                R.id.widget_alternar,
                when {
                    playOscuro && sonando -> R.drawable.ic_widget_pausa_oscuro
                    playOscuro -> R.drawable.ic_widget_play_oscuro
                    sonando -> R.drawable.ic_widget_pausa
                    else -> R.drawable.ic_widget_play
                }
            )
            v.setContentDescription(R.id.widget_alternar, if (sonando) "Pausar" else "Reproducir")
            v.setViewVisibility(R.id.widget_siguiente, if (hay) View.VISIBLE else View.GONE)
            v.setViewVisibility(R.id.widget_anterior, if (hay) View.VISIBLE else View.GONE)

            val abrir = abrirPendiente(context)
            v.setOnClickPendingIntent(R.id.widget_raiz, abrir)
            // sin la app corriendo, play abre la app directamente
            v.setOnClickPendingIntent(
                R.id.widget_alternar,
                if (vivo && hay) difusion(context, ACCION_ALTERNAR, 1) else abrir
            )
            v.setOnClickPendingIntent(R.id.widget_siguiente, difusion(context, ACCION_SIGUIENTE, 2))
            v.setOnClickPendingIntent(R.id.widget_anterior, difusion(context, ACCION_ANTERIOR, 3))
        }

        private fun compacto(context: Context): RemoteViews {
            val v = RemoteViews(context.packageName, R.layout.widget_caudal)
            base(context, v, playOscuro = false)
            return v
        }

        private fun grande(context: Context, anchoDp: Int, altoDp: Int): RemoteViews {
            val v = RemoteViews(context.packageName, R.layout.widget_caudal_grande)
            base(context, v, playOscuro = true)
            val p = Puente.prefs(context)
            val hay = p.getBoolean("hay", false)
            val vivo = Puente.vivo(context)
            val sonando = vivo && p.getBoolean("sonando", false)

            // el fondo: degradado con el color de la carátula (o el de Caudal)
            try {
                val color = if (hay) p.getInt("color", COLOR_CAUDAL) else COLOR_CAUDAL
                v.setImageViewBitmap(R.id.widget_fondo, Puente.fondo(context, color, anchoDp, altoDp))
            } catch (_: Exception) {
            }

            // sin canción: «Abrir Caudal» y el lema; con canción: controles y lo que sigue
            v.setViewVisibility(R.id.widget_controles, if (hay) View.VISIBLE else View.GONE)
            v.setViewVisibility(R.id.widget_abrir, if (hay) View.GONE else View.VISIBLE)
            v.setOnClickPendingIntent(R.id.widget_abrir, abrirPendiente(context))

            val proximas = Puente.proximas(context)
            val hayFila = hay && vivo && proximas.isNotEmpty()
            v.setViewVisibility(R.id.widget_fila, if (hayFila) View.VISIBLE else View.GONE)
            v.setViewVisibility(R.id.widget_sigue_titulo, if (hayFila) View.VISIBLE else View.GONE)
            v.setViewVisibility(R.id.widget_lema, if (hayFila) View.GONE else View.VISIBLE)
            v.setTextViewText(
                R.id.widget_lema,
                if (hay) "Pon una lista o un álbum y aquí verás lo que sigue"
                else "Tu música, tus letras y tu mascotita en un solo lugar"
            )
            for (i in idsProximas.indices) {
                val id = idsProximas[i]
                if (i < proximas.size) {
                    v.setViewVisibility(id, View.VISIBLE)
                    val bmp = Puente.miniatura(context, i)
                    if (bmp != null) v.setImageViewBitmap(id, bmp) else v.setImageViewResource(id, R.mipmap.ic_launcher)
                    v.setContentDescription(id, "Poner ${proximas[i]}")
                    v.setOnClickPendingIntent(id, difusion(context, ACCION_SALTAR, 10 + i, i))
                } else {
                    // hueco vacío para que la fila no se estire
                    v.setViewVisibility(id, View.INVISIBLE)
                }
            }

            // la mascotita: baila mientras suena, quieta en pausa; sin mascota, solo la marca
            val cuadros = Puente.cuadrosMascota(context)
            if (cuadros.isEmpty()) {
                v.setViewVisibility(R.id.widget_mascota_baile, View.GONE)
                v.setViewVisibility(R.id.widget_mascota_quieta, View.GONE)
            } else {
                for (i in idsCuadros.indices) {
                    v.setImageViewBitmap(idsCuadros[i], cuadros[i % cuadros.size])
                }
                v.setImageViewBitmap(R.id.widget_mascota_quieta, cuadros[0])
                v.setViewVisibility(R.id.widget_mascota_baile, if (sonando) View.VISIBLE else View.GONE)
                v.setViewVisibility(R.id.widget_mascota_quieta, if (sonando) View.GONE else View.VISIBLE)
            }
            return v
        }

        private const val COLOR_CAUDAL = 0xFF3A2F8F.toInt()
    }

    /** Lo que comparte el widget con el lado Dart. */
    object Puente {
        var canal: MethodChannel? = null
        private var arteCargado: String? = null
        private var proximasCargadas: String? = null

        fun prefs(context: Context) =
            context.applicationContext.getSharedPreferences("caudal_widget", Context.MODE_PRIVATE)

        /** El proceso que publico sigue vivo (si murio, el PID guardado es de otro). */
        fun vivo(context: Context) = prefs(context).getInt("pid", -1) == Process.myPid()

        fun marcarDormido(context: Context) {
            prefs(context).edit().putBoolean("sonando", false).putInt("pid", -1).apply()
        }

        fun registrar(engine: FlutterEngine, context: Context) {
            val app = context.applicationContext
            val c = MethodChannel(engine.dartExecutor.binaryMessenger, "caudal/widget")
            c.setMethodCallHandler { llamada, resultado ->
                if (llamada.method == "publicar") {
                    try {
                        publicar(app, llamada.arguments as? Map<*, *> ?: emptyMap<String, Any>())
                    } catch (_: Exception) {
                    }
                    resultado.success(null)
                } else {
                    resultado.notImplemented()
                }
            }
            canal = c
            // que Dart repita lo ultimo por si lo envio antes de conectarnos
            c.invokeMethod("pedir", null)
        }

        fun leerLista(texto: String?): List<String> = try {
            val a = JSONArray(texto ?: "[]")
            List(a.length()) { a.optString(it) }
        } catch (_: Exception) {
            emptyList()
        }

        /** Los títulos de la fila «A continuación» (para la accesibilidad y para saber cuántas hay). */
        fun proximas(context: Context): List<String> = try {
            val a = JSONArray(prefs(context).getString("proximas", "[]"))
            List(minOf(a.length(), MAX_PROXIMAS)) { a.optJSONObject(it)?.optString("titulo") ?: "" }
        } catch (_: Exception) {
            emptyList()
        }

        private fun publicar(context: Context, d: Map<*, *>) {
            val arte = d["arte"] as? String ?: ""
            val antes = prefs(context).getString("arte", "")
            val proximas = JSONArray()
            for (x in (d["proximas"] as? List<*>).orEmpty()) {
                val m = x as? Map<*, *> ?: continue
                proximas.put(
                    JSONObject()
                        .put("titulo", m["titulo"] as? String ?: "")
                        .put("artista", m["artista"] as? String ?: "")
                        .put("arte", m["arte"] as? String ?: "")
                )
            }
            val claves = JSONArray()
            for (x in (d["proximasClaves"] as? List<*>).orEmpty()) claves.put(x as? String ?: "")
            val mascota = JSONArray()
            for (x in (d["mascota"] as? List<*>).orEmpty()) mascota.put(x as? String ?: "")
            val textoProximas = proximas.toString()

            prefs(context).edit()
                .putInt("pid", Process.myPid())
                .putBoolean("hay", d["hay"] == true)
                .putBoolean("sonando", d["sonando"] == true)
                .putString("titulo", d["titulo"] as? String ?: "")
                .putString("artista", d["artista"] as? String ?: "")
                .putString("arte", arte)
                .putString("proximas", textoProximas)
                .putString("proximas_claves", claves.toString())
                .putString("mascota", mascota.toString())
                .apply()
            refrescar(context)
            if (arte != antes || arteCargado != arte) {
                arteCargado = arte
                thread(name = "caudal-widget-caratula") {
                    guardarCaratula(context, arte)
                    Handler(Looper.getMainLooper()).post { refrescar(context) }
                }
            }
            if (textoProximas != proximasCargadas) {
                proximasCargadas = textoProximas
                thread(name = "caudal-widget-proximas") {
                    guardarMiniaturas(context, textoProximas)
                    Handler(Looper.getMainLooper()).post { refrescar(context) }
                }
            }
        }

        // ------------------------------------------------------------ carátula

        private fun archivo(context: Context) = File(context.filesDir, "widget_caratula.png")

        fun caratula(context: Context): Bitmap? {
            val f = archivo(context)
            return if (f.exists()) BitmapFactory.decodeFile(f.path) else null
        }

        /** La carátula con las esquinas redondeadas (las de los widgets de Android 12 lo son). */
        fun caratulaRedonda(context: Context): Bitmap? = caratula(context)?.let { redondear(it, 0.12f) }

        private fun guardarCaratula(context: Context, arte: String) {
            val destino = archivo(context)
            val bmp = try {
                cargar(arte)
            } catch (_: Exception) {
                null
            }
            // si otra cancion empezo mientras tanto, esta caratula ya no vale
            if (prefs(context).getString("arte", "") != arte) return
            if (bmp == null) {
                destino.delete()
                CaudalWidgetLetra.prepararFondo(context, null)
                return
            }
            val chica = reducir(bmp, 256)
            FileOutputStream(destino).use { chica.compress(Bitmap.CompressFormat.PNG, 100, it) }
            prefs(context).edit().putInt("color", colorDe(chica)).apply()
            CaudalWidgetLetra.prepararFondo(context, chica)
        }

        // ------------------------------------------------------------ «A continuación»

        private fun archivoMiniatura(context: Context, i: Int) = File(context.filesDir, "widget_prox_$i.png")

        fun miniatura(context: Context, i: Int): Bitmap? {
            val f = archivoMiniatura(context, i)
            return if (f.exists()) BitmapFactory.decodeFile(f.path) else null
        }

        private fun guardarMiniaturas(context: Context, texto: String) {
            val a = try {
                JSONArray(texto)
            } catch (_: Exception) {
                JSONArray()
            }
            for (i in 0 until MAX_PROXIMAS) {
                // la cola cambió otra vez: lo que se está bajando ya no vale
                if (prefs(context).getString("proximas", "") != texto) return
                val destino = archivoMiniatura(context, i)
                val arte = a.optJSONObject(i)?.optString("arte") ?: ""
                val bmp = try {
                    if (arte.isEmpty()) null else cargar(arte)
                } catch (_: Exception) {
                    null
                }
                if (bmp == null) {
                    destino.delete()
                    continue
                }
                try {
                    val chica = redondear(recortarCuadrado(reducir(bmp, 140)), 0.16f)
                    FileOutputStream(destino).use { chica.compress(Bitmap.CompressFormat.PNG, 100, it) }
                } catch (_: Exception) {
                    destino.delete()
                }
            }
        }

        // ------------------------------------------------------------ mascotita

        /** Los cuadros de la mascota que Dart dejó en archivos (vacío si no hay o falta alguno). */
        fun cuadrosMascota(context: Context): List<Bitmap> {
            val rutas = leerLista(prefs(context).getString("mascota", "[]"))
            if (rutas.isEmpty()) return emptyList()
            val lista = ArrayList<Bitmap>(rutas.size)
            for (r in rutas.take(4)) {
                val f = File(r)
                if (!f.exists()) return emptyList()
                val b = BitmapFactory.decodeFile(f.path) ?: return emptyList()
                lista.add(b)
            }
            return lista
        }

        // ------------------------------------------------------------ dibujo

        /**
         * El fondo del widget grande: el color de la carátula, oscurecido para que el texto blanco se
         * lea siempre, que baja en diagonal hacia el casi negro, con un brillo suave arriba a la
         * izquierda. Se dibuja a la medida del widget, con las esquinas ya redondeadas.
         */
        fun fondo(context: Context, color: Int, anchoDp: Int, altoDp: Int): Bitmap {
            val escala = 1.0f
            val w = (anchoDp * escala).toInt().coerceIn(120, 900)
            val h = (altoDp * escala).toInt().coerceIn(60, 700)
            val b = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            val c = Canvas(b)
            val hsv = FloatArray(3)
            Color.colorToHSV(color, hsv)
            hsv[1] = minOf(hsv[1], 0.72f)
            hsv[2] = 0.36f
            val arriba = Color.HSVToColor(hsv)
            hsv[2] = 0.13f
            val abajo = Color.HSVToColor(hsv)
            val pintura = Paint(Paint.ANTI_ALIAS_FLAG)
            pintura.shader = LinearGradient(0f, 0f, w * 0.55f, h.toFloat(), arriba, abajo, Shader.TileMode.CLAMP)
            val radio = 24 * escala
            val rect = RectF(0f, 0f, w.toFloat(), h.toFloat())
            c.drawRoundRect(rect, radio, radio, pintura)
            val brillo = Paint(Paint.ANTI_ALIAS_FLAG)
            brillo.shader = RadialGradient(
                w * 0.12f, h * 0.05f, maxOf(w, h) * 0.6f,
                Color.argb(46, 255, 255, 255), Color.TRANSPARENT, Shader.TileMode.CLAMP
            )
            c.drawRoundRect(rect, radio, radio, brillo)
            return b
        }

        /** El color con más vida de la imagen (no el gris promedio): pesa más lo saturado. */
        private fun colorDe(bmp: Bitmap): Int {
            val chica = Bitmap.createScaledBitmap(bmp, 24, 24, true)
            var r = 0.0
            var g = 0.0
            var bl = 0.0
            var peso = 0.0
            val hsv = FloatArray(3)
            for (y in 0 until chica.height) for (x in 0 until chica.width) {
                val px = chica.getPixel(x, y)
                Color.colorToHSV(px, hsv)
                val p = 0.05 + hsv[1] * hsv[2]
                r += Color.red(px) * p
                g += Color.green(px) * p
                bl += Color.blue(px) * p
                peso += p
            }
            if (peso <= 0) return COLOR_CAUDAL
            return Color.rgb((r / peso).toInt(), (g / peso).toInt(), (bl / peso).toInt())
        }

        private fun reducir(bmp: Bitmap, lado: Int): Bitmap {
            val escala = lado.toFloat() / maxOf(bmp.width, bmp.height)
            return if (escala < 1f) {
                Bitmap.createScaledBitmap(bmp, (bmp.width * escala).toInt().coerceAtLeast(1), (bmp.height * escala).toInt().coerceAtLeast(1), true)
            } else bmp
        }

        private fun recortarCuadrado(bmp: Bitmap): Bitmap {
            val m = minOf(bmp.width, bmp.height)
            return Bitmap.createBitmap(bmp, (bmp.width - m) / 2, (bmp.height - m) / 2, m, m)
        }

        private fun redondear(bmp: Bitmap, fraccion: Float): Bitmap {
            val salida = Bitmap.createBitmap(bmp.width, bmp.height, Bitmap.Config.ARGB_8888)
            val c = Canvas(salida)
            val p = Paint(Paint.ANTI_ALIAS_FLAG)
            p.shader = BitmapShader(bmp, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
            val radio = minOf(bmp.width, bmp.height) * fraccion
            c.drawRoundRect(RectF(0f, 0f, bmp.width.toFloat(), bmp.height.toFloat()), radio, radio, p)
            return salida
        }

        private fun cargar(arte: String): Bitmap? = when {
            arte.isEmpty() -> null
            arte.startsWith("http") -> descargar(arte)
            else -> BitmapFactory.decodeFile(android.net.Uri.parse(arte).path ?: arte)
        }

        private fun descargar(url: String): Bitmap? {
            val con = URL(url).openConnection() as HttpURLConnection
            con.connectTimeout = 8000
            con.readTimeout = 8000
            return try {
                con.inputStream.use { BitmapFactory.decodeStream(it) }
            } finally {
                con.disconnect()
            }
        }
    }
}
