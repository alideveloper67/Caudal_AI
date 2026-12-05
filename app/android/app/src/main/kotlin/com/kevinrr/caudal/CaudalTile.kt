package com.kevinrr.caudal

import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.view.KeyEvent
import androidx.annotation.RequiresApi

/**
 * El atajo «Caudal» de los Ajustes rápidos (la cortina de arriba, Android 7+).
 *
 *  - Con Caudal abierto o de fondo y algo cargado: play/pausa de lo que suena (lo mismo que el
 *    botón del widget, [CaudalWidget.tocar]). Encendido mientras suena.
 *  - Con Caudal cerrado: lo abre. Nunca pone música sola.
 *  - Android 10+: el título de lo que suena va debajo del nombre.
 *
 * Lo que suena lo lee de las preferencias del widget ([CaudalWidget.Puente]); cada vez que cambian
 * se pide al sistema que lo vuelva a pintar ([refrescar]).
 */
@RequiresApi(Build.VERSION_CODES.N)
class CaudalTile : TileService() {

    override fun onStartListening() {
        super.onStartListening()
        activo = this
        pintar()
    }

    override fun onStopListening() {
        if (activo === this) activo = null
        super.onStopListening()
    }

    override fun onClick() {
        super.onClick()
        val p = CaudalWidget.Puente.prefs(this)
        if (CaudalWidget.Puente.vivo(this) && p.getBoolean("hay", false)) {
            CaudalWidget.tocar(this, "alternar", KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE)
            return
        }
        // Caudal cerrado (o sin nada cargado): se abre, y ahí eliges qué escuchar
        if (isLocked) unlockAndRun { abrir() } else abrir()
    }

    private fun abrir() {
        val i = Intent(this, MainActivity::class.java)
            .setAction(Intent.ACTION_MAIN)
            .addCategory(Intent.CATEGORY_LAUNCHER)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            if (Build.VERSION.SDK_INT >= 34) {
                startActivityAndCollapse(
                    PendingIntent.getActivity(
                        this, 30, i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                    )
                )
            } else {
                @Suppress("DEPRECATION")
                startActivityAndCollapse(i)
            }
        } catch (_: Exception) {
        }
    }

    private fun pintar() {
        val t = qsTile ?: return
        val p = CaudalWidget.Puente.prefs(this)
        val vivo = CaudalWidget.Puente.vivo(this)
        val hay = vivo && p.getBoolean("hay", false)
        val sonando = hay && p.getBoolean("sonando", false)
        val titulo = if (hay) p.getString("titulo", "") ?: "" else ""
        t.label = "Caudal"
        t.icon = Icon.createWithResource(this, R.drawable.ic_notificacion)
        t.state = if (sonando) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            t.subtitle = when {
                !hay -> "Toca para abrir"
                titulo.isBlank() -> if (sonando) "Sonando" else "En pausa"
                sonando -> titulo
                else -> "En pausa · $titulo"
            }
        }
        t.contentDescription = when {
            !hay -> "Caudal. Toca para abrir"
            sonando -> "Caudal, sonando $titulo. Toca para pausar"
            else -> "Caudal, en pausa $titulo. Toca para seguir"
        }
        try {
            t.updateTile()
        } catch (_: Exception) {
        }
    }

    companion object {
        @Volatile
        private var activo: CaudalTile? = null

        /** Cambió lo que suena: que el atajo se vuelva a pintar (si está puesto). */
        fun refrescar(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return
            activo?.let { t -> Handler(Looper.getMainLooper()).post { t.pintar() } }
            try {
                TileService.requestListeningState(context, ComponentName(context, CaudalTile::class.java))
            } catch (_: Exception) {
                // el atajo no está puesto en los Ajustes rápidos: nada que pintar
            }
        }
    }
}
