package com.kevinrr.caudal

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONObject
import java.security.MessageDigest
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/**
 * El aviso «al instante» sin Firebase: una conexion ligera con Supabase Realtime (Broadcast, protocolo de
 * Phoenix) al tema de ESTE dispositivo. El servidor (notificaciones_v2.sql) manda ahi un ping vacio cuando
 * pasa algo; al oirlo se llama a [ProcesadorNovedades.revisar] (que pregunta lo nuevo y lo muestra).
 *
 * Solo esta abierta mientras haya un motivo, y se cierra sola cuando no queda ninguno:
 *  - "app": Caudal esta a la vista (el aviso sale dentro de la app),
 *  - "musica": suena musica (el proceso ya esta vivo y despierto por el servicio de audio),
 *  - "servicio": el modo «Avisos al instante» ([ServicioAtento]).
 *
 * Gasto: un latido de ~60 bytes cada 25 s (lo que pide Realtime para no cerrar la conexion) y una consulta
 * solo cuando llega un ping. Si Realtime no responde, plan B: una consulta cada 60 s mientras siga caida.
 * Reconecta con espera creciente (2 s … 5 min) y en el acto al volver la red.
 */
object ConexionAtenta {
    private const val WS = "wss://nztirmwqykbxadidpzzt.supabase.co/realtime/v1/websocket"
    private const val LATIDO_S = 25L
    private const val PLAN_B_S = 60L
    private const val ESPERA_MAX_S = 300L

    private val motivos = HashSet<String>()
    private val hilo = Executors.newSingleThreadScheduledExecutor { r -> Thread(r, "caudal-atento").apply { isDaemon = true } }
    // las consultas van en otro hilo: una consulta lenta no frena los latidos
    private val trabajo = Executors.newSingleThreadScheduledExecutor { r -> Thread(r, "caudal-novedades").apply { isDaemon = true } }
    private val cliente: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(0, TimeUnit.MILLISECONDS)
            .build()
    }

    private var app: Context? = null
    private var ws: WebSocket? = null
    private var tema: String? = null
    private var unido = false
    private var ref = 0
    private var latidoPendiente: String? = null
    private var latidoDesde = 0L
    private var intentos = 0
    private var latido: ScheduledFuture<*>? = null
    private var reintento: ScheduledFuture<*>? = null
    private var planB: ScheduledFuture<*>? = null
    private var revision: ScheduledFuture<*>? = null
    private var redOyente: ConnectivityManager.NetworkCallback? = null

    /** ¿Esta la conexion abierta y unida al tema? (para el estado en Ajustes) */
    @Volatile
    var conectada = false
        private set

    /** Enciende o apaga un motivo. Con al menos uno, conecta; sin ninguno, cierra. */
    fun motivo(ctx: Context, nombre: String, activo: Boolean) {
        val c = ctx.applicationContext
        hilo.execute {
            app = c
            val antes = motivos.isNotEmpty()
            if (activo) motivos.add(nombre) else motivos.remove(nombre)
            val ahora = motivos.isNotEmpty()
            if (ahora && (!antes || ws == null)) abrir()
            if (!ahora && antes) cerrar()
        }
    }

    /** Vuelve a entrar con el token actual (al iniciar o cerrar sesion). */
    fun reiniciar(ctx: Context) {
        app = ctx.applicationContext
        hilo.execute {
            if (motivos.isEmpty()) return@execute
            cerrar()
            abrir()
        }
    }

    fun temaDe(token: String): String {
        val h = MessageDigest.getInstance("SHA-256").digest(("caudal-aviso:" + token.lowercase()).toByteArray(Charsets.UTF_8))
        return "av-" + h.joinToString("") { "%02x".format(it) }
    }

    // ---------- conexion (todo en el hilo propio) ----------

    private fun abrir() {
        val c = app ?: return
        val token = AjustesAviso.token(c) ?: return
        escucharRed(c)
        tema = "realtime:" + temaDe(token)
        reintento?.cancel(false)
        reintento = null
        ws?.cancel()
        unido = false
        conectada = false
        val pedido = Request.Builder().url("$WS?apikey=${RevisorNovedades.CLAVE}&vsn=1.0.0").build()
        ws = cliente.newWebSocket(pedido, Oyente())
        // si en 20 s no se unio, plan B (sondeo) hasta que se una
        programarPlanB()
    }

    private fun cerrar() {
        latido?.cancel(false); latido = null
        reintento?.cancel(false); reintento = null
        planB?.cancel(false); planB = null
        try {
            ws?.close(1000, null)
        } catch (_: Exception) {
        }
        ws = null
        unido = false
        conectada = false
        dejarDeEscucharRed()
    }

    private fun enviar(evento: String, datos: JSONObject, topic: String? = tema): String {
        val r = (++ref).toString()
        val m = JSONObject().put("topic", topic).put("event", evento).put("payload", datos).put("ref", r)
        if (topic == tema) m.put("join_ref", "1")
        ws?.send(m.toString())
        return r
    }

    private fun unirse() {
        val config = JSONObject()
            .put("broadcast", JSONObject().put("self", false).put("ack", false))
            .put("presence", JSONObject().put("key", "").put("enabled", false))
            .put("postgres_changes", org.json.JSONArray())
            .put("private", false)
        ref = 0
        enviar("phx_join", JSONObject().put("config", config))
        latido?.cancel(false)
        latidoPendiente = null
        latido = hilo.scheduleWithFixedDelay({ latir() }, LATIDO_S, LATIDO_S, TimeUnit.SECONDS)
    }

    private fun latir() {
        val ahora = android.os.SystemClock.elapsedRealtime()
        if (latidoPendiente != null) {
            // el anterior no volvio en 20 s: la conexion esta muerta aunque no lo parezca
            if (ahora - latidoDesde > 20_000L) caida()
            return
        }
        latidoDesde = ahora
        latidoPendiente = enviar("heartbeat", JSONObject(), "phoenix")
    }

    private fun caida() {
        latido?.cancel(false); latido = null
        try {
            ws?.cancel()
        } catch (_: Exception) {
        }
        ws = null
        unido = false
        conectada = false
        if (motivos.isEmpty()) return
        programarPlanB()
        reintento?.cancel(false)
        val espera = minOf(ESPERA_MAX_S, 2L shl minOf(intentos, 8))
        intentos++
        reintento = hilo.schedule({ if (motivos.isNotEmpty() && ws == null) abrir() }, espera, TimeUnit.SECONDS)
    }

    private fun programarPlanB() {
        if (planB != null) return
        planB = hilo.scheduleWithFixedDelay({
            if (!unido && motivos.isNotEmpty() && hayRed()) revisarPronto(0)
        }, 20, PLAN_B_S, TimeUnit.SECONDS)
    }

    /** Junta varios pings seguidos en una sola consulta. */
    private fun revisarPronto(retrasoMs: Long) {
        val c = app ?: return
        if (revision?.isDone == false) return
        // el teléfono no se duerme a mitad de la consulta (máximo 30 s)
        val cpu = despierto(c, 30_000L)
        revision = trabajo.schedule({
            try {
                ProcesadorNovedades.revisar(c)
            } catch (_: Exception) {
            } finally {
                try {
                    if (cpu?.isHeld == true) cpu.release()
                } catch (_: Exception) {
                }
            }
        }, retrasoMs, TimeUnit.MILLISECONDS)
    }

    private class Oyente : WebSocketListener() {
        override fun onOpen(webSocket: WebSocket, response: Response) {
            hilo.execute { if (webSocket === ws) unirse() }
        }

        override fun onMessage(webSocket: WebSocket, text: String) {
            hilo.execute {
                if (webSocket !== ws) return@execute
                val m = try {
                    JSONObject(text)
                } catch (_: Exception) {
                    return@execute
                }
                when (m.optString("event")) {
                    "phx_reply" -> {
                        val r = m.optString("ref")
                        if (r == latidoPendiente) {
                            latidoPendiente = null
                        } else if (r == "1" && m.optJSONObject("payload")?.optString("status") == "ok") {
                            unido = true
                            conectada = true
                            intentos = 0
                            planB?.cancel(false); planB = null
                            // al (re)unirse puede haber pasado algo mientras no estaba: una consulta
                            revisarPronto(500)
                        } else if (r == "1") {
                            caida()
                        }
                    }
                    "broadcast" -> revisarPronto(1500)
                    "phx_error", "phx_close" -> caida()
                }
            }
        }

        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
            hilo.execute { if (webSocket === ws) caida() }
        }

        override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
            hilo.execute { if (webSocket === ws) caida() }
        }
    }

    /**
     * Lo llama la alarma del servicio (cada ~45 s, también con el teléfono en reposo): con la pantalla apagada
     * los relojes normales se duermen, así que aquí se manda el latido (o se reconecta si se cayó).
     */
    fun despertar(ctx: Context) {
        app = ctx.applicationContext
        hilo.execute {
            if (motivos.isEmpty()) return@execute
            if (ws == null) {
                reintento?.cancel(false); reintento = null
                abrir()
            } else if (unido) {
                latir()
            }
        }
    }

    private fun despierto(c: Context, ms: Long): android.os.PowerManager.WakeLock? = try {
        (c.getSystemService(Context.POWER_SERVICE) as android.os.PowerManager)
            .newWakeLock(android.os.PowerManager.PARTIAL_WAKE_LOCK, "Caudal::novedades")
            .apply { setReferenceCounted(false); acquire(ms) }
    } catch (_: Exception) {
        null
    }

    // ---------- red ----------

    private fun hayRed(): Boolean {
        val c = app ?: return false
        return try {
            val cm = c.getSystemService(ConnectivityManager::class.java)
            val caps = cm.getNetworkCapabilities(cm.activeNetwork)
            caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true
        } catch (_: Exception) {
            true
        }
    }

    private fun escucharRed(c: Context) {
        if (redOyente != null || Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return
        val oyente = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                hilo.execute {
                    if (motivos.isEmpty()) return@execute
                    // volvio la red: reconectar ya (sin esperar el reintento) y ponerse al dia
                    if (!unido && ws == null) {
                        intentos = 0
                        reintento?.cancel(false); reintento = null
                        ws?.cancel(); ws = null
                        abrir()
                    }
                }
            }
        }
        try {
            c.getSystemService(ConnectivityManager::class.java).registerDefaultNetworkCallback(oyente)
            redOyente = oyente
        } catch (_: Exception) {
        }
    }

    private fun dejarDeEscucharRed() {
        val o = redOyente ?: return
        redOyente = null
        try {
            app?.getSystemService(ConnectivityManager::class.java)?.unregisterNetworkCallback(o)
        } catch (_: Exception) {
        }
    }
}
