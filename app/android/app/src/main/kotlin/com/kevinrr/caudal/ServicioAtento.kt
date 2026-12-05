package com.kevinrr.caudal

import android.app.AlarmManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.os.SystemClock
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat

/**
 * «Avisos al instante»: servicio en primer plano, propio (no depende del motor de Flutter ni del servicio
 * de musica), que mantiene abierta [ConexionAtenta] para que los avisos lleguen al momento con Caudal
 * cerrada. Lleva una notificacion fija discreta (canal de importancia minima, plegada) con «Apagar».
 *
 * Tipo specialUse (Android 14+): no es sincronizacion de datos (dataSync tiene tope de 6 h en Android 15)
 * ni reproduccion. Solo existe en la version «directo» (su manifiesto); en la de Play no se arranca.
 *
 * Con la pantalla apagada los relojes normales se duermen: una alarma ([AlarmaAtenta]) despierta el
 * telefono ~cada 45 s un instante para el latido de la conexion. Arranca al activarlo, al abrir la app,
 * tras reiniciar el telefono y al actualizar Caudal ([ArranqueAtento]); se apaga al cerrar sesion o con
 * el interruptor.
 */
class ServicioAtento : Service() {

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACCION_APAGAR) {
            guardarActivo(this, false)
            detenerTodo()
            return START_NOT_STICKY
        }
        if (!debeCorrer(this)) {
            detenerTodo()
            return START_NOT_STICKY
        }
        try {
            NotificacionesCaudal.crearCanales(this)
            val tipo = if (Build.VERSION.SDK_INT >= 34) ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE else 0
            ServiceCompat.startForeground(this, ID_NOTIF, notificacion(), tipo)
        } catch (_: Exception) {
            // Android no dejo ponerlo en primer plano (p. ej. arrancado de fondo sin exencion de bateria)
            stopSelf()
            return START_NOT_STICKY
        }
        corriendo = true
        ConexionAtenta.motivo(this, "servicio", true)
        AlarmaAtenta.programar(this)
        return START_STICKY
    }

    override fun onDestroy() {
        corriendo = false
        ConexionAtenta.motivo(this, "servicio", false)
        AlarmaAtenta.cancelar(this)
        super.onDestroy()
    }

    private fun detenerTodo() {
        corriendo = false
        ConexionAtenta.motivo(this, "servicio", false)
        AlarmaAtenta.cancelar(this)
        try {
            ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        } catch (_: Exception) {
        }
        stopSelf()
    }

    private fun notificacion() = NotificationCompat.Builder(this, NotificacionesCaudal.CANAL_ATENTO)
        .setSmallIcon(R.drawable.ic_notificacion)
        .setContentTitle("Caudal está atento a tus mensajes")
        .setContentText("Te avisa al momento. Toca para elegir qué avisos quieres.")
        .setPriority(NotificationCompat.PRIORITY_MIN)
        .setCategory(NotificationCompat.CATEGORY_SERVICE)
        .setOngoing(true)
        .setShowWhen(false)
        .setSilent(true)
        .setContentIntent(NotificacionesCaudal.alTocar(this, "caudal://aviso?ir=ajustes", ID_NOTIF))
        .addAction(0, "Apagar", PendingIntent.getService(this, 1,
            Intent(this, ServicioAtento::class.java).setAction(ACCION_APAGAR),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
        .build()

    companion object {
        const val ID_NOTIF = 30999
        private const val ACCION_APAGAR = "com.kevinrr.caudal.ATENTO_APAGAR"

        @Volatile
        var corriendo = false
            private set

        /** Solo la version que se reparte fuera de la tienda lleva el servicio. */
        val disponible: Boolean get() = BuildConfig.FLAVOR != "play"

        fun activo(ctx: Context) = AjustesAviso.activo(ctx, "instante", false)

        fun guardarActivo(ctx: Context, si: Boolean) {
            ctx.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                .edit().putBoolean("flutter.caudal_notif_instante", si).apply()
        }

        fun debeCorrer(ctx: Context) = disponible && activo(ctx) && AjustesAviso.token(ctx) != null

        /** Lo arranca si corresponde. Nunca falla: si Android no deja, queda el revisor de 15 min. */
        fun arrancar(ctx: Context) {
            if (!debeCorrer(ctx)) return
            try {
                val i = Intent(ctx, ServicioAtento::class.java)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) ctx.startForegroundService(i) else ctx.startService(i)
            } catch (_: Exception) {
            }
        }

        fun parar(ctx: Context) {
            try {
                ctx.stopService(Intent(ctx, ServicioAtento::class.java))
            } catch (_: Exception) {
            }
            AlarmaAtenta.cancelar(ctx)
        }
    }
}

/** La alarma que despierta al telefono ~cada 45 s para el latido mientras el servicio esta encendido. */
class AlarmaAtenta : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (!ServicioAtento.debeCorrer(context)) return
        try {
            // un instante despierto para mandar el latido (o reconectar)
            (context.getSystemService(Context.POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "Caudal::latido")
                .apply { setReferenceCounted(false) }
                .acquire(8_000L)
        } catch (_: Exception) {
        }
        if (!ServicioAtento.corriendo) ServicioAtento.arrancar(context)
        ConexionAtenta.despertar(context)
        programar(context)
    }

    companion object {
        private const val CADA_MS = 45_000L

        private fun pendiente(ctx: Context) = PendingIntent.getBroadcast(
            ctx, 7411, Intent(ctx, AlarmaAtenta::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

        fun programar(ctx: Context) {
            try {
                val am = ctx.getSystemService(AlarmManager::class.java) ?: return
                val cuando = SystemClock.elapsedRealtime() + CADA_MS
                val exacta = Build.VERSION.SDK_INT < 31 || am.canScheduleExactAlarms()
                if (exacta) {
                    am.setExactAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, cuando, pendiente(ctx))
                } else {
                    am.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, cuando, pendiente(ctx))
                }
            } catch (_: Exception) {
            }
        }

        fun cancelar(ctx: Context) {
            try {
                ctx.getSystemService(AlarmManager::class.java)?.cancel(pendiente(ctx))
            } catch (_: Exception) {
            }
        }
    }
}

/** Tras reiniciar el telefono o actualizar Caudal: vuelve el modo al instante y el revisor de 15 min. */
class ArranqueAtento : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED -> {
                try {
                    RevisorNovedades.programar(context)
                } catch (_: Exception) {
                }
                ServicioAtento.arrancar(context)
            }
        }
    }
}
