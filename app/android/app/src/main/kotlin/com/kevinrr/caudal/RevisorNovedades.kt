package com.kevinrr.caudal

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.TimeUnit

/**
 * Cada 15 minutos (minimo de Android), con internet y aunque Caudal este
 * cerrada, revisa en Supabase:
 *  - avisos del equipo de Caudal (tabla "avisos"),
 *  - lo social de este dispositivo (mensajes, solicitudes, me gusta, nota, mural,
 *    grupos y resumen semanal): ProcesadorNovedades en Novedades.kt.
 *
 * Cada aviso o novedad se notifica una sola vez. La primera vez que corre no
 * notifica avisos viejos: solo guarda el ultimo id visto.
 */
class RevisorNovedades(contexto: Context, parametros: WorkerParameters) : Worker(contexto, parametros) {

    override fun doWork(): Result {
        val ctx = applicationContext
        try {
            revisarAvisos(ctx)
        } catch (_: Exception) {
            // sin red o respuesta rara: se intenta en la siguiente pasada
        }
        // lo social (mensajes, amigos, tu perfil, grupos): Novedades.kt. Si no hubo red, se repite al volver.
        val ok = try {
            ProcesadorNovedades.revisar(ctx)
        } catch (_: Exception) {
            false
        }
        if (!ok && AjustesAviso.token(ctx) != null && tags.contains(ETIQUETA_PERIODICA)) revisarYa(ctx)
        return Result.success()
    }

    companion object {
        private const val TRABAJO = "caudal_revisar_novedades"
        private const val PREFS = "caudal_novedades"

        const val BASE = "https://nztirmwqykbxadidpzzt.supabase.co/rest/v1/"
        const val CLAVE = "sb_publishable_ga4gKRk0czj044G-xPptSQ_BZ_sTZLl"
        private const val URL_AVISOS =
            BASE + "avisos?select=id,titulo,texto,plataformas,activo,caduca&activo=eq.true&order=id.desc&limit=5"

        private const val CANAL_AVISOS = "app.caudal.avisos"


        /** Se llama al abrir la app: si ya estaba programado, no lo duplica. */
        fun programar(contexto: Context) {
            val pedido = PeriodicWorkRequestBuilder<RevisorNovedades>(15, TimeUnit.MINUTES)
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .addTag(ETIQUETA_PERIODICA)
                .build()
            WorkManager.getInstance(contexto)
                .enqueueUniquePeriodicWork(TRABAJO, ExistingPeriodicWorkPolicy.KEEP, pedido)
        }

        private const val TRABAJO_YA = "caudal_revisar_ya"
        private const val ETIQUETA_PERIODICA = "caudal_periodica"

        /**
         * Una revision suelta en cuanto haya internet: al irse la app a segundo plano y cuando una revision
         * fallo por falta de red (asi se revisa justo al volver la conexion, aunque Caudal este cerrada).
         */
        fun revisarYa(contexto: Context) {
            try {
                val pedido = OneTimeWorkRequestBuilder<RevisorNovedades>()
                    .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                    .build()
                WorkManager.getInstance(contexto)
                    .enqueueUniqueWork(TRABAJO_YA, ExistingWorkPolicy.REPLACE, pedido)
            } catch (_: Exception) {
            }
        }

        // ---------- avisos ----------

        private fun revisarAvisos(ctx: Context) {
            val prefs = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val texto = peticion(URL_AVISOS, "GET", null) ?: return
            val lista = JSONArray(texto)
            val primeraVez = !prefs.contains("aviso_max")
            val ultimo = prefs.getLong("aviso_max", 0L)

            var maxVisto = ultimo
            val pendientes = ArrayList<JSONObject>()
            for (i in 0 until lista.length()) {
                val aviso = lista.getJSONObject(i)
                val id = aviso.optLong("id", 0L)
                if (id > maxVisto) maxVisto = id
                if (primeraVez) continue
                if (id <= ultimo) continue
                if (!paraAndroid(aviso.opt("plataformas"))) continue
                val caduca = if (aviso.isNull("caduca")) null else aviso.optString("caduca")
                if (!vigente(caduca)) continue
                pendientes.add(aviso)
            }

            // primera vez: solo se guarda el id mayor, sin notificar nada
            prefs.edit().putLong("aviso_max", maxVisto).apply()

            pendientes.sortedBy { it.optLong("id", 0L) }.forEach { aviso ->
                val id = aviso.optLong("id", 0L)
                notificar(
                    ctx,
                    CANAL_AVISOS,
                    CANAL_AVISOS_NOMBRE,
                    NotificationManager.IMPORTANCE_DEFAULT,
                    (5000 + (id and 0x3FF)).toInt(),
                    aviso.optString("titulo").ifBlank { "Aviso de Caudal" },
                    aviso.optString("texto")
                )
            }
        }

        /** plataformas puede venir como lista JSON o como texto; debe contener "todas" o "android". */
        private fun paraAndroid(plataformas: Any?): Boolean {
            val valores: List<String> = when (plataformas) {
                is JSONArray -> (0 until plataformas.length()).map { plataformas.optString(it) }
                is String -> plataformas.split(',')
                else -> emptyList()
            }
            return valores.map { it.trim().lowercase(Locale.ROOT) }.any { it == "todas" || it == "android" }
        }

        /** caduca null o en el futuro. Si la fecha no se entiende, se muestra. */
        private fun vigente(caduca: String?): Boolean {
            if (caduca.isNullOrBlank()) return true
            val s = caduca.trim()
            val ms = try {
                val fecha = s.length >= 19 && (s[10] == 'T' || s[10] == ' ')
                val formato = SimpleDateFormat(
                    if (fecha) "yyyy-MM-dd'T'HH:mm:ss" else "yyyy-MM-dd",
                    Locale.US
                )
                formato.timeZone = TimeZone.getTimeZone("UTC")
                val texto = if (fecha) s.substring(0, 19).replace(' ', 'T') else s.substring(0, 10)
                formato.parse(texto)?.time
            } catch (_: Exception) {
                null
            }
            return ms == null || ms > System.currentTimeMillis()
        }

        // ---------- notificaciones ----------

        private const val CANAL_AVISOS_NOMBRE = "Avisos de Caudal"

        private fun permitido(ctx: Context): Boolean =
            Build.VERSION.SDK_INT < 33 ||
                ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED

        private fun notificar(
            ctx: Context,
            canalId: String,
            canalNombre: String,
            importancia: Int,
            id: Int,
            titulo: String,
            texto: String
        ) {
            if (!permitido(ctx)) return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val canal = NotificationChannel(canalId, canalNombre, importancia)
                ctx.getSystemService(NotificationManager::class.java).createNotificationChannel(canal)
            }
            val abrir = Intent(ctx, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val toque = PendingIntent.getActivity(
                ctx, id, abrir, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val prioridad = if (importancia >= NotificationManager.IMPORTANCE_HIGH) {
                NotificationCompat.PRIORITY_HIGH
            } else {
                NotificationCompat.PRIORITY_DEFAULT
            }
            val n = NotificationCompat.Builder(ctx, canalId)
                .setSmallIcon(R.drawable.ic_notificacion)
                .setContentTitle(titulo)
                .setContentText(texto)
                .setStyle(NotificationCompat.BigTextStyle().bigText(texto))
                .setPriority(prioridad)
                .setContentIntent(toque)
                .setAutoCancel(true)
                .build()
            try {
                NotificationManagerCompat.from(ctx).notify(id, n)
            } catch (_: SecurityException) {
            }
        }

        // ---------- red ----------

        /** Devuelve el cuerpo de la respuesta, o null si no es 2xx. Timeouts de 10 s. */
        fun peticion(url: String, metodo: String, cuerpo: String?): String? {
            val c = URL(url).openConnection() as HttpURLConnection
            c.connectTimeout = 10000
            c.readTimeout = 10000
            c.requestMethod = metodo
            c.setRequestProperty("apikey", CLAVE)
            c.setRequestProperty("Authorization", "Bearer $CLAVE")
            c.setRequestProperty("Accept", "application/json")
            try {
                if (cuerpo != null) {
                    c.doOutput = true
                    c.setRequestProperty("Content-Type", "application/json")
                    c.outputStream.use { it.write(cuerpo.toByteArray(Charsets.UTF_8)) }
                }
                if (c.responseCode !in 200..299) return null
                return c.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
            } finally {
                c.disconnect()
            }
        }
    }
}
