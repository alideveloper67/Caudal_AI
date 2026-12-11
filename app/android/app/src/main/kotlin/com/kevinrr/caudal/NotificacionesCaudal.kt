package com.kevinrr.caudal

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationChannelGroup
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.Person
import androidx.core.app.RemoteInput
import androidx.core.content.ContextCompat
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import org.json.JSONObject
import java.util.concurrent.Executors

/**
 * Como se muestra una novedad con la app cerrada o de fondo: notificacion de Android.
 *
 * Canales separados para que la persona apague en Android lo que no quiera (ademas de los interruptores
 * de Ajustes › Notificaciones dentro de Caudal): Mensajes, Amigos, Tu perfil, Grupos, Juegos, Momento Caudal,
 * En vivo, Música nueva, Avisos de Caudal y
 * el de «Avisos al instante» (importancia minima, solo para la notificacion fija del servicio).
 *
 * Mensajes y grupos salen como en WhatsApp: estilo conversacion (foto de cada persona y los ultimos
 * mensajes), «Responder» escribiendo en la propia notificacion, «Marcar como leído» ([RespuestaAviso]) y un
 * atajo de conversacion para que Android 11+ la ponga en la seccion «Conversaciones».
 *
 * Tonos de donadores: un canal por tono («Mensajes · tono Gota»…, grupo «Tonos de donadores») porque en
 * Android 8+ el sonido es del canal y no se puede cambiar por notificacion. El mensaje de un donador que
 * eligio tono sale en el canal de su tono ([canalPara]), salvo que quien recibe haya apagado «Tonos de
 * donadores» en Ajustes › Notificaciones, que tenga silenciado o apagado el canal normal (Mensajes o Grupos)
 * o que haya apagado ese canal de tono (entonces sale en el normal). Si silencia un canal de tono, se respeta.
 */
object NotificacionesCaudal : PresentadorNovedades {
    const val CANAL_MENSAJES = "app.caudal.mensajes"
    const val CANAL_AMIGOS = "app.caudal.amigos"
    const val CANAL_PERFIL = "app.caudal.perfil"
    const val CANAL_GRUPOS = "app.caudal.grupos"
    const val CANAL_AVISOS = "app.caudal.avisos"
    const val CANAL_JUEGOS = "app.caudal.juegos"
    const val CANAL_MOMENTO = "app.caudal.momento"
    const val CANAL_EN_VIVO = "app.caudal.envivo"
    const val CANAL_MUSICA = "app.caudal.musica"
    const val CANAL_ATENTO = "app.caudal.atento"

    /** Los tonos de donador (las mismas claves que supabase/tono_donador.sql y lib/nucleo/tonos_aviso.dart). */
    val TONOS: Map<String, Pair<String, Int>> = linkedMapOf(
        "gota" to ("Gota" to R.raw.tono_gota),
        "campanita" to ("Campanita" to R.raw.tono_campanita),
        "burbujas" to ("Burbujas" to R.raw.tono_burbujas),
        "arpa" to ("Arpa" to R.raw.tono_arpa),
        "marimba" to ("Marimba" to R.raw.tono_marimba),
        "estrella" to ("Estrella fugaz" to R.raw.tono_estrella),
        "pixel" to ("Píxel" to R.raw.tono_pixel),
        "cristal" to ("Cristal" to R.raw.tono_cristal),
        "silbido" to ("Silbido" to R.raw.tono_silbido),
        "acorde" to ("Acorde feliz" to R.raw.tono_acorde),
        "kalimba" to ("Kalimba" to R.raw.tono_kalimba),
    )

    /** Grupo de canales de los tonos en los ajustes de Android. */
    private const val GRUPO_TONOS = "app.caudal.tonos"

    /**
     * Id del canal de un tono. Lleva version: si algun dia cambia el sonido de un tono hay que subirla
     * (Android no deja cambiar el sonido de un canal que ya existe).
     */
    fun canalTono(clave: String) = "app.caudal.tono1.$clave"

    private fun sonidoTono(ctx: Context, clave: String): Uri? =
        TONOS[clave]?.let { Uri.parse("android.resource://${ctx.packageName}/${it.second}") }

    /** La clave del texto que se escribe en «Responder». */
    const val CLAVE_RESPUESTA = "caudal_respuesta"

    /** Donde se guarda lo que muestra cada notificacion de conversacion (para rehacerla al responder). */
    private const val PREFS_CONV = "caudal_avisos_conv"

    private data class Canal(val id: String, val nombre: String, val descripcion: String, val importancia: Int)

    private val canales = listOf(
        Canal(CANAL_MENSAJES, "Mensajes", "Cuando un amigo te escribe", NotificationManager.IMPORTANCE_HIGH),
        Canal(CANAL_AMIGOS, "Amigos", "Solicitudes de amistad y nuevos seguidores", NotificationManager.IMPORTANCE_DEFAULT),
        Canal(CANAL_PERFIL, "Tu perfil",
            "Me gusta a tu perfil, tu nota y tus historias, etiquetas, tu mural y tu resumen semanal",
            NotificationManager.IMPORTANCE_DEFAULT),
        Canal(CANAL_GRUPOS, "Grupos", "Mensajes y menciones en tus grupos", NotificationManager.IMPORTANCE_DEFAULT),
        Canal(CANAL_JUEGOS, "Juegos", "Retos, partidas de tus grupos, duelos por votar e insignias",
            NotificationManager.IMPORTANCE_DEFAULT),
        Canal(CANAL_MOMENTO, "Momento Caudal", "Una vez al día, a una hora sorpresa: comparte lo que suena",
            NotificationManager.IMPORTANCE_HIGH),
        Canal(CANAL_EN_VIVO, "En vivo", "Cuando alguien que sigues empieza una emisora en vivo",
            NotificationManager.IMPORTANCE_DEFAULT),
        Canal(CANAL_MUSICA, "Música nueva",
            "Cuando alguien que sigues o un amigo sube música, y un resumen al día de la comunidad",
            NotificationManager.IMPORTANCE_DEFAULT),
        Canal(CANAL_AVISOS, "Avisos de Caudal", "Novedades del equipo de Caudal", NotificationManager.IMPORTANCE_DEFAULT),
        Canal(CANAL_ATENTO, "Avisos al instante", "La notificación fija mientras Caudal está atento",
            NotificationManager.IMPORTANCE_MIN),
    )

    /** Las fotos se bajan de internet: nunca en el hilo principal. */
    private val trabajo = Executors.newSingleThreadExecutor()

    fun canalDe(tipo: String): String = when (tipo) {
        "mensaje" -> CANAL_MENSAJES
        "solicitud", "seguidor" -> CANAL_AMIGOS
        "juego" -> CANAL_JUEGOS
        "momento" -> CANAL_MOMENTO
        "en_vivo" -> CANAL_EN_VIVO
        "musica" -> CANAL_MUSICA
        "like", "reaccion", "mural", "resumen", "etiqueta" -> CANAL_PERFIL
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
        crearCanalesTono(ctx, nm)
    }

    private fun crearCanalesTono(ctx: Context, nm: NotificationManager) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        try {
            nm.createNotificationChannelGroup(NotificationChannelGroup(GRUPO_TONOS, "Tonos de donadores"))
        } catch (_: Exception) {
        }
        val audio = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION_COMMUNICATION_INSTANT)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
        for ((clave, t) in TONOS) {
            try {
                val canal = NotificationChannel(canalTono(clave), "Mensajes · tono ${t.first}",
                    NotificationManager.IMPORTANCE_HIGH).apply {
                    description = "Cuando te escribe un donador que eligió el tono «${t.first}»"
                    group = GRUPO_TONOS
                    setSound(sonidoTono(ctx, clave), audio)
                }
                nm.createNotificationChannel(canal)
            } catch (_: Exception) {
            }
        }
    }

    /**
     * El tono con el que debe sonar [n] en este telefono, o null (el sonido normal): solo mensajes de chat y
     * grupo con un tono conocido, con «Tonos de donadores» encendido y sin saltarse lo que la persona apago
     * o silencio en Android (el canal normal) ni un canal de tono apagado.
     */
    fun tonoPara(ctx: Context, n: Novedad): String? {
        if (n.tipo != "mensaje" && n.tipo != "grupo" && n.tipo != "mencion") return null
        val clave = n.tono.takeIf { it in TONOS } ?: return null
        if (!AjustesAviso.activo(ctx, "tonos_donador")) return null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = ctx.getSystemService(NotificationManager::class.java) ?: return null
            val base = nm.getNotificationChannel(canalDe(n.tipo))
            if (base != null && base.importance < NotificationManager.IMPORTANCE_DEFAULT) return null
            val propio = nm.getNotificationChannel(canalTono(clave))
            if (propio != null && propio.importance == NotificationManager.IMPORTANCE_NONE) return null
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
                nm.getNotificationChannelGroup(GRUPO_TONOS)?.isBlocked == true) return null
        }
        return clave
    }

    /** El canal donde se publica [n]: el de su tono de donador o el de siempre. */
    fun canalPara(ctx: Context, n: Novedad): String = tonoPara(ctx, n)?.let { canalTono(it) } ?: canalDe(n.tipo)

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
        val app = ctx.applicationContext
        // desde el puente (respuesta de Flutter) puede llegar en el hilo principal: las fotos, en otro hilo
        if (Looper.myLooper() == Looper.getMainLooper()) {
            trabajo.execute { publicarTodas(app, lista) }
        } else {
            publicarTodas(app, lista)
        }
    }

    private fun publicarTodas(ctx: Context, lista: List<Novedad>) {
        crearCanales(ctx)
        for (n in lista) {
            try {
                publicar(ctx, n)
            } catch (_: Exception) {
            }
        }
    }

    /**
     * Publica (o rehace) una novedad. [silenciosa] = sin sonido ni vibracion (al agregar mi respuesta).
     * [error] = la respuesta no salio: se ve en la conversacion y se puede reintentar.
     * Hace red (fotos): no llamar desde el hilo principal.
     */
    fun publicar(ctx: Context, n: Novedad, silenciosa: Boolean = false, error: String? = null) {
        val tono = tonoPara(ctx, n)
        val canal = tono?.let { canalTono(it) } ?: canalDe(n.tipo)
        val alta = canal == CANAL_MENSAJES || tono != null || n.tipo == "mencion" || n.tipo == "momento"
        val b = NotificationCompat.Builder(ctx, canal)
            .setSmallIcon(R.drawable.ic_notificacion)
            .setContentTitle(n.titulo)
            .setContentText(n.texto)
            .setPriority(if (alta) NotificationCompat.PRIORITY_HIGH else NotificationCompat.PRIORITY_DEFAULT)
            .setCategory(
                if (canal == CANAL_MENSAJES || tono != null || n.conversable) NotificationCompat.CATEGORY_MESSAGE
                else NotificationCompat.CATEGORY_SOCIAL
            )
            .setContentIntent(alTocar(ctx, n.enlace, n.idNotif))
            .setAutoCancel(true)
            .setOnlyAlertOnce(silenciosa)
        // Android 7 o menos: sin canales, el sonido va en la notificacion
        if (tono != null && Build.VERSION.SDK_INT < Build.VERSION_CODES.O && !silenciosa) {
            sonidoTono(ctx, tono)?.let { b.setSound(it) }
        }

        if (n.conversable) {
            conversacion(ctx, b, n, error)
            guardar(ctx, n)
        } else {
            b.setStyle(NotificationCompat.BigTextStyle().bigText(n.texto))
            // etiquetas y demas: la foto de quien lo hizo, si la hay
            if (n.fotoUrl.isNotBlank() || n.tipo == "etiqueta" || n.tipo == "seguidor" || n.tipo == "en_vivo" ||
                (n.tipo == "musica" && n.usuario.isNotBlank())) {
                FotosAviso.circulo(ctx, n.nombre.ifBlank { n.titulo }, n.fotoUrl, FotosAviso.Plazo())
                    ?.let { b.setLargeIcon(it) }
            }
        }
        try {
            NotificationManagerCompat.from(ctx).notify(n.idNotif, b.build())
        } catch (_: SecurityException) {
        }
    }

    /** Estilo conversacion + acciones + atajo de conversacion. */
    private fun conversacion(ctx: Context, b: NotificationCompat.Builder, n: Novedad, error: String?) {
        val plazo = FotosAviso.Plazo()
        val yo = Person.Builder().setName("Tú").setKey("yo").build()
        val estilo = NotificationCompat.MessagingStyle(yo)
        val personas = HashMap<String, Person>()
        fun persona(nombre: String, key: String, foto: String): Person = personas.getOrPut(key) {
            val bmp = FotosAviso.circulo(ctx, nombre, foto, plazo)
            Person.Builder().setName(nombre).setKey(key)
                .apply { if (bmp != null) setIcon(IconCompat.createWithBitmap(bmp)) }
                .build()
        }

        // la persona del chat (o el grupo) para el atajo y el icono grande
        val principal: Person = if (n.esGrupo) {
            val bmp = FotosAviso.circulo(ctx, n.nombre, "", plazo)
            Person.Builder().setName(n.nombre).setKey("grupo:${n.convId}")
                .apply { if (bmp != null) setIcon(IconCompat.createWithBitmap(bmp)) }.build()
        } else {
            persona(n.nombre, "u:${n.usuario.ifBlank { n.convId }}", n.fotoUrl)
        }

        if (n.esGrupo) {
            estilo.setConversationTitle(if (n.tipo == "mencion") "${n.nombre} · te mencionaron" else n.nombre)
            estilo.setGroupConversation(true)
        }
        for (m in n.recientes) {
            val quien = when {
                m.yo -> yo
                n.esGrupo -> persona(m.autor, "a:${m.autor}", m.fotoUrl)
                else -> principal
            }
            estilo.addMessage(NotificationCompat.MessagingStyle.Message(m.texto, m.ms, quien))
        }
        if (error != null) {
            val caudal = Person.Builder().setName("Caudal").setKey("caudal").build()
            estilo.addMessage(NotificationCompat.MessagingStyle.Message(error, System.currentTimeMillis(), caudal))
        }
        b.setStyle(estilo)
        // en Android 10 o menos el icono grande ayuda a ver de quien es
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            val bmp = if (n.esGrupo) FotosAviso.circulo(ctx, n.nombre, "", plazo)
            else FotosAviso.circulo(ctx, n.nombre, n.fotoUrl, plazo)
            bmp?.let { b.setLargeIcon(it) }
        }

        // «Responder» (escribiendo en la notificacion) y «Marcar como leído»
        val entrada = RemoteInput.Builder(CLAVE_RESPUESTA).setLabel("Escribe un mensaje").build()
        val mutable = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0
        val responder = PendingIntent.getBroadcast(ctx, n.idNotif,
            RespuestaAviso.intento(ctx, RespuestaAviso.ACCION_RESPONDER, n),
            PendingIntent.FLAG_UPDATE_CURRENT or mutable)
        val leer = PendingIntent.getBroadcast(ctx, n.idNotif,
            RespuestaAviso.intento(ctx, RespuestaAviso.ACCION_LEIDO, n),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        b.addAction(
            NotificationCompat.Action.Builder(R.drawable.ic_notificacion, "Responder", responder)
                .addRemoteInput(entrada)
                .setAllowGeneratedReplies(true)
                .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_REPLY)
                .setShowsUserInterface(false)
                .build()
        )
        b.addAction(
            NotificationCompat.Action.Builder(R.drawable.ic_notificacion, "Marcar como leído", leer)
                .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_MARK_AS_READ)
                .setShowsUserInterface(false)
                .build()
        )

        // atajo de conversacion (Android 11+: seccion «Conversaciones»). Si algo falla, sale igual.
        try {
            val idAtajo = "conv_${n.convTipo}_${n.convId}"
            val abrir = Intent(Intent.ACTION_VIEW, Uri.parse(n.enlace), ctx, MainActivity::class.java)
            val atajo = ShortcutInfoCompat.Builder(ctx, idAtajo)
                .setShortLabel(n.nombre.ifBlank { n.titulo }.take(24))
                .setLongLabel(n.nombre.ifBlank { n.titulo })
                .setIntent(abrir)
                .setLongLived(true)
                .setIsConversation()
                .setPerson(principal)
                .apply { principal.icon?.let { setIcon(it) } }
                .build()
            ShortcutManagerCompat.pushDynamicShortcut(ctx, atajo)
            b.setShortcutId(idAtajo)
        } catch (_: Exception) {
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
            olvidar(ctx, it)
        }
    }

    // ---------- lo que muestra cada conversacion (para rehacerla al responder) ----------

    private fun guardar(ctx: Context, n: Novedad) {
        try {
            ctx.getSharedPreferences(PREFS_CONV, Context.MODE_PRIVATE).edit()
                .putString("n_${n.idNotif}", n.aJson().toString()).apply()
        } catch (_: Exception) {
        }
    }

    fun leerGuardada(ctx: Context, idNotif: Int): Novedad? = try {
        ctx.getSharedPreferences(PREFS_CONV, Context.MODE_PRIVATE).getString("n_$idNotif", null)
            ?.let { Novedad.desdeJson(JSONObject(it)) }
    } catch (_: Exception) {
        null
    }

    fun olvidar(ctx: Context, idNotif: Int) {
        try {
            ctx.getSharedPreferences(PREFS_CONV, Context.MODE_PRIVATE).edit().remove("n_$idNotif").apply()
        } catch (_: Exception) {
        }
    }

    /** Al cerrar sesion: nada de la cuenta anterior. */
    fun olvidarTodo(ctx: Context) {
        try {
            ctx.getSharedPreferences(PREFS_CONV, Context.MODE_PRIVATE).edit().clear().apply()
        } catch (_: Exception) {
        }
    }
}
