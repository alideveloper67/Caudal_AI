package com.kevinrr.caudal

import android.content.Context

/**
 * Notificaciones sociales de Caudal, en tres piezas separadas:
 *
 *  1. DE DONDE LLEGA la novedad: una [FuenteNovedades]. Hoy es [FuenteSondeo] (pregunta a Supabase con
 *     el token del dispositivo: novedades_dispositivo_v2). Quien la despierta: el revisor de WorkManager
 *     (cada ~15 min), la app al irse a segundo plano o al volver la red, y [ConexionAtenta] (un ping de
 *     Supabase Realtime, al instante). Un push real (p. ej. FCM) solo tendria que llamar a
 *     [ProcesadorNovedades.recibir] con las novedades ya armadas.
 *  2. QUE SE DEJA PASAR: los interruptores de Ajustes › Notificaciones ([AjustesAviso]).
 *  3. COMO SE MUESTRA: un [PresentadorNovedades]. Con la app a la vista, aviso dentro de la app
 *     ([PuenteNovedades]); si no, notificacion de Android ([NotificacionesCaudal]).
 */
data class Novedad(
    /** mensaje, solicitud, like, reaccion, mural, grupo, mencion, resumen */
    val tipo: String,
    val titulo: String,
    val texto: String,
    /** caudal://aviso?ir=... : la pantalla que abre al tocarla */
    val enlace: String,
    /** id de la notificacion de Android (la misma id reemplaza a la anterior) */
    val idNotif: Int,
)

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
