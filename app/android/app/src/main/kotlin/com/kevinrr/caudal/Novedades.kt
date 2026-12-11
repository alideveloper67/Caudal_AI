package com.kevinrr.caudal

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/**
 * Notificaciones sociales de Caudal, en tres piezas separadas:
 *
 *  1. DE DONDE LLEGA la novedad: una [FuenteNovedades]. Hoy es [FuenteSondeo] (pregunta a Supabase con
 *     el token del dispositivo: novedades_dispositivo_v6, o v5/v4/v3/v2 si el servidor es viejo). Quien la despierta: el revisor de WorkManager
 *     (cada ~15 min), la app al irse a segundo plano o al volver la red, y [ConexionAtenta] (un ping de
 *     Supabase Realtime, al instante). Un push real (p. ej. FCM) solo tendria que llamar a
 *     [ProcesadorNovedades.recibir] con las novedades ya armadas.
 *  2. QUE SE DEJA PASAR: los interruptores de Ajustes › Notificaciones ([AjustesAviso]).
 *  3. COMO SE MUESTRA: un [PresentadorNovedades]. Con la app a la vista, aviso dentro de la app
 *     ([PuenteNovedades]); si no, notificacion de Android ([NotificacionesCaudal]).
 */
data class Novedad(
    /** mensaje, solicitud, like, reaccion, mural, grupo, mencion, resumen, etiqueta, seguidor, juego, momento, en_vivo, musica */
    val tipo: String,
    val titulo: String,
    val texto: String,
    /** caudal://aviso?ir=... : la pantalla que abre al tocarla */
    val enlace: String,
    /** id de la notificacion de Android (la misma id reemplaza a la anterior) */
    val idNotif: Int,
    /** La conversacion de la que viene (para responder desde la notificacion): "chat" | "grupo" | "". */
    val convTipo: String = "",
    /** id del chat o del grupo. */
    val convId: String = "",
    /** La persona (en chats, quien escribe; en etiquetas, quien etiqueta) o el nombre del grupo. */
    val nombre: String = "",
    val usuario: String = "",
    val fotoUrl: String = "",
    /** Los ultimos mensajes sin leer, del mas viejo al mas nuevo (vacio si el servidor es viejo). */
    val recientes: List<MensajeAviso> = emptyList(),
    val esGrupo: Boolean = false,
    /**
     * El tono de donador de quien escribe (clave de [NotificacionesCaudal.TONOS]; en grupos, el del ultimo
     * autor). Vacio = el sonido normal. Lo manda novedades_dispositivo_v5 (supabase/tono_donador.sql).
     */
    val tono: String = "",
) {
    /** ¿Se puede responder desde la notificacion? (solo con el servidor nuevo, que manda los recientes) */
    val conversable: Boolean
        get() = (convTipo == "chat" || convTipo == "grupo") && convId.isNotBlank() && recientes.isNotEmpty()

    fun aJson(): JSONObject = JSONObject()
        .put("tipo", tipo).put("titulo", titulo).put("texto", texto).put("enlace", enlace)
        .put("idNotif", idNotif).put("convTipo", convTipo).put("convId", convId).put("nombre", nombre)
        .put("usuario", usuario).put("fotoUrl", fotoUrl).put("esGrupo", esGrupo).put("tono", tono)
        .put("recientes", JSONArray(recientes.map { it.aJson() }))

    companion object {
        fun desdeJson(o: JSONObject): Novedad {
            val r = o.optJSONArray("recientes") ?: JSONArray()
            return Novedad(
                tipo = o.optString("tipo"), titulo = o.optString("titulo"), texto = o.optString("texto"),
                enlace = o.optString("enlace"), idNotif = o.optInt("idNotif"),
                convTipo = o.optString("convTipo"), convId = o.optString("convId"), nombre = o.optString("nombre"),
                usuario = o.optString("usuario"), fotoUrl = o.optString("fotoUrl"), esGrupo = o.optBoolean("esGrupo"),
                tono = o.optString("tono"),
                recientes = (0 until r.length()).mapNotNull { r.optJSONObject(it)?.let(MensajeAviso::desdeJson) },
            )
        }
    }
}

/** Un mensaje de la conversacion que se ve en la notificacion. [yo] = lo escribi yo (respuesta desde el aviso). */
data class MensajeAviso(
    val autor: String,
    val fotoUrl: String,
    val texto: String,
    val ms: Long,
    val yo: Boolean = false,
) {
    fun aJson(): JSONObject =
        JSONObject().put("autor", autor).put("foto_url", fotoUrl).put("texto", texto).put("ms", ms).put("yo", yo)

    companion object {
        fun desdeJson(o: JSONObject) = MensajeAviso(
            o.optString("autor"), o.optString("foto_url"), o.optString("texto"), o.optLong("ms"), o.optBoolean("yo"),
        )
    }
}

/** Lo que trae una fuente: novedades nuevas y notificaciones que ya no hacen falta (chat leido...). */
data class ResultadoNovedades(val nuevas: List<Novedad>, val retirar: List<Int> = emptyList())

interface FuenteNovedades {
    /** null si no se pudo preguntar (sin red, sin token, servidor caido). */
    fun traer(ctx: Context): ResultadoNovedades?
}

interface PresentadorNovedades {
    fun mostrar(ctx: Context, lista: List<Novedad>)
    fun retirar(ctx: Context, ids: List<Int>)
}

/** Los interruptores de Ajustes › Notificaciones. Los escribe la app (shared_preferences). */
object AjustesAviso {
    private const val PREFS_FLUTTER = "FlutterSharedPreferences"

    fun activo(ctx: Context, clave: String, porDefecto: Boolean = true): Boolean =
        try {
            ctx.getSharedPreferences(PREFS_FLUTTER, Context.MODE_PRIVATE)
                .getBoolean("flutter.caudal_notif_$clave", porDefecto)
        } catch (_: Exception) {
            porDefecto
        }

    /** ¿Esta novedad pasa el filtro de la persona? */
    fun deja(ctx: Context, n: Novedad): Boolean = when (n.tipo) {
        "mensaje" -> activo(ctx, "mensajes")
        "solicitud" -> activo(ctx, "amigos")
        "like" -> activo(ctx, "likes")
        "reaccion" -> activo(ctx, "reacciones")
        "mural" -> activo(ctx, "mural")
        "resumen" -> activo(ctx, "resumen")
        "etiqueta" -> activo(ctx, "etiquetas")
        "seguidor" -> activo(ctx, "seguidores")
        "juego" -> activo(ctx, "juegos")
        "momento" -> activo(ctx, "momento")
        "en_vivo" -> activo(ctx, "en_vivo")
        "musica" -> activo(ctx, "musica")
        "mencion" -> activo(ctx, "grupos")
        "grupo" -> activo(ctx, "grupos") && !activo(ctx, "grupos_solo_menciones", false)
        else -> true
    }

    fun token(ctx: Context): String? =
        ctx.getSharedPreferences(PREFS_FLUTTER, Context.MODE_PRIVATE)
            .getString("flutter.caudal_token_aviso", null)
            ?.trim()?.lowercase()
            ?.takeIf { it.isNotBlank() }
}

object ProcesadorNovedades {
    /** Hoy: sondeo. Mañana se puede cambiar (o sumar un push) sin tocar lo demas. */
    @Volatile
    var fuente: FuenteNovedades = FuenteSondeo

    /**
     * Pregunta a la fuente y muestra lo nuevo. Devuelve false si no se pudo (para reintentar al volver
     * la red). Sincronizado: el revisor, el servicio y la app nunca preguntan a la vez (no se duplica).
     */
    @Synchronized
    fun revisar(ctx: Context): Boolean {
        val app = ctx.applicationContext
        val r = try {
            fuente.traer(app)
        } catch (_: Exception) {
            null
        } ?: return false
        presentador(app).retirar(app, r.retirar)
        recibir(app, r.nuevas)
        return true
    }

    /** Entrada comun: filtra con los ajustes y muestra. (Un push real entraria por aqui.) */
    fun recibir(ctx: Context, lista: List<Novedad>) {
        val pasan = lista.filter { AjustesAviso.deja(ctx, it) }
        if (pasan.isEmpty()) return
        presentador(ctx).mostrar(ctx, pasan)
    }

    private fun presentador(ctx: Context): PresentadorNovedades =
        if (PuenteNovedades.appVisible) PuenteNovedades.Presentador else NotificacionesCaudal
}
