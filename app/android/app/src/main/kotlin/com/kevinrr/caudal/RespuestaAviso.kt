package com.kevinrr.caudal

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.RemoteInput
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

/**
 * Las acciones de la notificacion de un chat o grupo, sin abrir Caudal:
 *  - «Responder»: manda el texto con rpc/responder_desde_aviso (con el token del dispositivo). Si sale bien,
 *    rehace la notificacion con tu mensaje como «Tú» (sin sonar otra vez) y anota el chat como ya avisado
 *    (el servidor lo deja leido). Si falla, la notificacion muestra el error y se puede reintentar.
 *  - «Marcar como leído»: rpc/leer_desde_aviso y la notificacion se quita.
 */
class RespuestaAviso : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        val ctx = context.applicationContext
        val accion = intent.action ?: return
        val idNotif = intent.getIntExtra(EXTRA_ID, 0)
        val tipo = intent.getStringExtra(EXTRA_TIPO) ?: return
        val id = intent.getStringExtra(EXTRA_CONV) ?: return
        val texto = if (accion == ACCION_RESPONDER) {
            RemoteInput.getResultsFromIntent(intent)?.getCharSequence(NotificacionesCaudal.CLAVE_RESPUESTA)
                ?.toString()?.trim().orEmpty()
        } else ""
        val pendiente = goAsync()
        Thread {
            try {
                when (accion) {
                    ACCION_RESPONDER -> responder(ctx, idNotif, tipo, id, texto)
                    ACCION_LEIDO -> leer(ctx, idNotif, tipo, id)
                }
            } catch (_: Throwable) {
            } finally {
                pendiente.finish()
            }
        }.start()
    }

    private fun responder(ctx: Context, idNotif: Int, tipo: String, id: String, texto: String) {
        val guardada = NotificacionesCaudal.leerGuardada(ctx, idNotif)
        if (texto.isEmpty()) {
            // Android deja la notificacion «enviando…» hasta que se rehace
            guardada?.let { NotificacionesCaudal.publicar(ctx, it, silenciosa = true, error = "Escribe algo para responder.") }
            return
        }
        val token = AjustesAviso.token(ctx)
        val r = if (token == null) Resultado(false, null, "abre Caudal e inicia sesión.")
        else llamar(URL_RESPONDER, JSONObject().put("p_token", token).put("p_tipo", tipo).put("p_id", id).put("p_texto", texto))

        if (r.ok) {
            // el chat queda como ya avisado hasta mi mensaje: el siguiente sondeo no lo repite
            val idMensaje = r.cuerpo?.let { leerId(it) } ?: 0L
            val prefs = ctx.getSharedPreferences("caudal_novedades", Context.MODE_PRIVATE)
            val clave = if (tipo == "grupo") "grupo_$id" else "chat_$id"
            if (idMensaje > prefs.getLong(clave, 0L)) prefs.edit().putLong(clave, idMensaje).apply()
            if (guardada != null) {
                val conMio = guardada.copy(
                    recientes = guardada.recientes + MensajeAviso("Tú", "", texto, System.currentTimeMillis(), yo = true)
                )
                NotificacionesCaudal.publicar(ctx, conMio, silenciosa = true)
            } else {
                NotificationManagerCompat.from(ctx).cancel(idNotif)
            }
        } else if (guardada != null) {
            NotificacionesCaudal.publicar(ctx, guardada, silenciosa = true,
                error = "No se pudo enviar «${texto.take(60)}»: ${r.error ?: "inténtalo de nuevo."}")
        }
    }

    private fun leer(ctx: Context, idNotif: Int, tipo: String, id: String) {
        val token = AjustesAviso.token(ctx)
        if (token != null) llamar(URL_LEER, JSONObject().put("p_token", token).put("p_tipo", tipo).put("p_id", id))
        // se quita aunque no haya red: lo ya avisado no se repite (el cursor del chat ya va por ese mensaje)
        try {
            NotificationManagerCompat.from(ctx).cancel(idNotif)
        } catch (_: Exception) {
        }
        NotificacionesCaudal.olvidar(ctx, idNotif)
    }

    data class Resultado(val ok: Boolean, val cuerpo: String?, val error: String?)

    companion object {
        const val ACCION_RESPONDER = "com.kevinrr.caudal.aviso.RESPONDER"
        const val ACCION_LEIDO = "com.kevinrr.caudal.aviso.LEIDO"
        private const val EXTRA_ID = "id_notif"
        private const val EXTRA_TIPO = "conv_tipo"
        private const val EXTRA_CONV = "conv_id"

        private const val URL_RESPONDER = RevisorNovedades.BASE + "rpc/responder_desde_aviso"
        private const val URL_LEER = RevisorNovedades.BASE + "rpc/leer_desde_aviso"

        fun intento(ctx: Context, accion: String, n: Novedad): Intent =
            Intent(ctx, RespuestaAviso::class.java).setAction(accion)
                .putExtra(EXTRA_ID, n.idNotif)
                .putExtra(EXTRA_TIPO, n.convTipo)
                .putExtra(EXTRA_CONV, n.convId)

        /** {ok, id}: el id puede venir como numero o texto. */
        fun leerId(cuerpo: String): Long = try {
            val o = JSONObject(cuerpo)
            o.optLong("id", o.optString("id").toLongOrNull() ?: 0L)
        } catch (_: Exception) {
            0L
        }

        /** El texto legible de un error de PostgREST ({message: "..."}), o null. */
        fun mensajeDeError(cuerpo: String?): String? = try {
            cuerpo?.let { JSONObject(it).optString("message").trim().takeIf { m -> m.isNotEmpty() } }
        } catch (_: Exception) {
            null
        }

        /** Peticion corta (goAsync da ~10 s en total), con el error legible si el servidor lo manda. */
        fun llamar(url: String, cuerpo: JSONObject): Resultado {
            val c = try {
                URL(url).openConnection() as HttpURLConnection
            } catch (_: Exception) {
                return Resultado(false, null, "sin conexión.")
            }
            c.connectTimeout = 4000
            c.readTimeout = 4500
            c.requestMethod = "POST"
            c.setRequestProperty("apikey", RevisorNovedades.CLAVE)
            c.setRequestProperty("Authorization", "Bearer ${RevisorNovedades.CLAVE}")
            c.setRequestProperty("Accept", "application/json")
            c.setRequestProperty("Content-Type", "application/json")
            return try {
                c.doOutput = true
                c.outputStream.use { it.write(cuerpo.toString().toByteArray(Charsets.UTF_8)) }
                val codigo = c.responseCode
                if (codigo in 200..299) {
                    Resultado(true, c.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }, null)
                } else {
                    val err = c.errorStream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() }
                    Resultado(false, err, mensajeDeError(err) ?: "el servidor respondió $codigo.")
                }
            } catch (_: IOException) {
                Resultado(false, null, "sin conexión.")
            } catch (_: Exception) {
                Resultado(false, null, null)
            } finally {
                c.disconnect()
            }
        }
    }
}
