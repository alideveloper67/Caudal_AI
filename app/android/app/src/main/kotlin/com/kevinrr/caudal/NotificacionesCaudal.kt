package com.kevinrr.caudal

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat

/**
 * Como se muestra una novedad con la app cerrada o de fondo: notificacion de Android.
 *
 * Canales separados para que la persona apague en Android lo que no quiera (ademas de los interruptores
 * de Ajustes › Notificaciones dentro de Caudal): Mensajes, Amigos, Tu perfil, Grupos, Avisos de Caudal y
 * el de «Avisos al instante» (importancia minima, solo para la notificacion fija del servicio).
 */
object NotificacionesCaudal : PresentadorNovedades {
    const val CANAL_MENSAJES = "app.caudal.mensajes"
    const val CANAL_AMIGOS = "app.caudal.amigos"
    const val CANAL_PERFIL = "app.caudal.perfil"
    const val CANAL_GRUPOS = "app.caudal.grupos"
    const val CANAL_AVISOS = "app.caudal.avisos"
    const val CANAL_ATENTO = "app.caudal.atento"

    private data class Canal(val id: String, val nombre: String, val descripcion: String, val importancia: Int)

    private val canales = listOf(
        Canal(CANAL_MENSAJES, "Mensajes", "Cuando un amigo te escribe", NotificationManager.IMPORTANCE_HIGH),
        Canal(CANAL_AMIGOS, "Amigos", "Solicitudes de amistad", NotificationManager.IMPORTANCE_DEFAULT),
        Canal(CANAL_PERFIL, "Tu perfil", "Me gusta a tu perfil, tu nota y tus historias, tu mural y tu resumen semanal",
            NotificationManager.IMPORTANCE_DEFAULT),
        Canal(CANAL_GRUPOS, "Grupos", "Mensajes y menciones en tus grupos", NotificationManager.IMPORTANCE_DEFAULT),
        Canal(CANAL_AVISOS, "Avisos de Caudal", "Novedades del equipo de Caudal", NotificationManager.IMPORTANCE_DEFAULT),
        Canal(CANAL_ATENTO, "Avisos al instante", "La notificación fija mientras Caudal está atento",
            NotificationManager.IMPORTANCE_MIN),
    )

    fun canalDe(tipo: String): String = when (tipo) {
        "mensaje" -> CANAL_MENSAJES
        "solicitud" -> CANAL_AMIGOS
        "like", "reaccion", "mural", "resumen" -> CANAL_PERFIL
        "grupo", "mencion" -> CANAL_GRUPOS
        else -> CANAL_AVISOS
    }

    /** Crea (o renombra) todos los canales. Barato: Android ignora los que ya existen igual. */
    fun crearCanales(ctx: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = ctx.getSystemService(NotificationManager::class.java) ?: return
        for (c in canales) {
            try {
                val canal = NotificationChannel(c.id, c.nombre, c.importancia).apply {
                    description = c.descripcion
                    if (c.id == CANAL_ATENTO) {
                        setShowBadge(false)
                        setSound(null, null)
                        enableVibration(false)
                    }
                }
                nm.createNotificationChannel(canal)
            } catch (_: Exception) {
            }
        }
    }

    fun permitido(ctx: Context): Boolean =
        (Build.VERSION.SDK_INT < 33 ||
            ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED) &&
            NotificationManagerCompat.from(ctx).areNotificationsEnabled()

    /** Abrir Caudal en la pantalla justa (el enlace caudal://aviso?... lo atiende la app). */
    fun alTocar(ctx: Context, enlace: String, id: Int): PendingIntent {
        val abrir = Intent(Intent.ACTION_VIEW, Uri.parse(enlace), ctx, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        return PendingIntent.getActivity(ctx, id, abrir, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    override fun mostrar(ctx: Context, lista: List<Novedad>) {
        if (lista.isEmpty() || !permitido(ctx)) return
        crearCanales(ctx)
        for (n in lista) {
            val canal = canalDe(n.tipo)
            val alta = canal == CANAL_MENSAJES || n.tipo == "mencion"
            val notif = NotificationCompat.Builder(ctx, canal)
                .setSmallIcon(R.drawable.ic_notificacion)
                .setContentTitle(n.titulo)
                .setContentText(n.texto)
                .setStyle(NotificationCompat.BigTextStyle().bigText(n.texto))
                .setPriority(if (alta) NotificationCompat.PRIORITY_HIGH else NotificationCompat.PRIORITY_DEFAULT)
                .setCategory(if (canal == CANAL_MENSAJES) NotificationCompat.CATEGORY_MESSAGE else NotificationCompat.CATEGORY_SOCIAL)
                .setContentIntent(alTocar(ctx, n.enlace, n.idNotif))
                .setAutoCancel(true)
                .build()
            try {
                NotificationManagerCompat.from(ctx).notify(n.idNotif, notif)
            } catch (_: SecurityException) {
            }
        }
    }

    override fun retirar(ctx: Context, ids: List<Int>) {
        if (ids.isEmpty()) return
        val nm = NotificationManagerCompat.from(ctx)
        ids.forEach {
            try {
                nm.cancel(it)
            } catch (_: Exception) {
            }
        }
    }
}
