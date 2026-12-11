package com.kevinrr.caudal

import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import org.json.JSONArray
import org.json.JSONObject

/**
 * La fuente de hoy: pregunta a Supabase (rpc/novedades_dispositivo_v6; si no existe, v5, v4, v3 y luego v2) con
 * el token del dispositivo, sin
 * sesion. Aqui vive el «una sola vez por evento» y la agrupacion («3 personas le dieron me gusta…»).
 *
 * Lo que recuerda (preferencias «caudal_novedades», compartidas con el revisor de siempre):
 *  - cursores del servidor (me gusta, reacciones, mural, resumen semanal),
 *  - el ultimo mensaje avisado de cada chat y de cada grupo (chat_<id>, grupo_<id>),
 *  - a quien ya se aviso por me gusta o reaccion (si alguien quita y vuelve a dar me gusta, no se repite).
 */
object FuenteSondeo : FuenteNovedades {
    private const val PREFS = "caudal_novedades"
    private const val URL_RPC = RevisorNovedades.BASE + "rpc/novedades_dispositivo_v2"
    // v3 = v2 + me gusta a mis historias (likes_respuestas.sql); si el servidor aun no la tiene, se usa la v2
    private const val URL_RPC_V3 = RevisorNovedades.BASE + "rpc/novedades_dispositivo_v3"
    // v4 = v3 + foto y ultimos mensajes de cada chat/grupo (notificacion tipo conversacion) + etiquetas
    // (etiquetas_y_respuestas.sql)
    private const val URL_RPC_V4 = RevisorNovedades.BASE + "rpc/novedades_dispositivo_v4"
    // v5 = v4 + seguidores nuevos, juegos, Momento Caudal y emisoras en vivo (novedades_v5.sql)
    private const val URL_RPC_V5 = RevisorNovedades.BASE + "rpc/novedades_dispositivo_v5"
    // v6 = v5 + musica nueva de quien sigues y amigos, y el resumen del dia (musica_nueva_avisos.sql)
    private const val URL_RPC_V6 = RevisorNovedades.BASE + "rpc/novedades_dispositivo_v6"
    private const val TOPE_RECUERDOS = 200

    // ids fijas: una notificacion por tipo, que se reemplaza (agrupada)
    const val ID_LIKES = 30001
    const val ID_REACCIONES = 30002
    const val ID_MURAL = 30003
    const val ID_RESUMEN = 30004
    const val ID_LIKES_HISTORIA = 30005
    const val ID_ETIQUETAS = 30006
    const val ID_SEGUIDORES = 30007
    const val ID_RETOS = 30008
    const val ID_VOTAR = 30009
    const val ID_INSIGNIAS = 30010
    const val ID_MOMENTO = 30011
    const val ID_PARTIDAS = 30012
    const val ID_EN_VIVO = 30013
    const val ID_MUSICA = 30014
    const val ID_MUSICA_RESUMEN = 30015

    /** Hasta cuantas etiquetas sueltas (una notificacion cada una); con mas, una sola agrupada. */
    private const val TOPE_ETIQUETAS_SUELTAS = 3

    fun idChat(chat: String) = 9000 + (chat.hashCode() and 0x3FF)
    fun idGrupo(grupo: String) = 31000 + (grupo.hashCode() and 0x3FF)
    fun idSolicitud(id: Long) = (20000 + (id and 0x3FFF)).toInt()
    fun idEtiqueta(id: String) = 32000 + (id.hashCode() and 0x3FF)
    fun idReto(id: Long) = (33000 + (id and 0x3FF)).toInt()
    fun idPartida(id: Long) = (34000 + (id and 0x3FF)).toInt()
    fun idEnVivo(emisora: String) = 35000 + (emisora.hashCode() and 0x3FF)
    /** Una notificacion de musica nueva por persona: si sube mas, se reemplaza («Beto subió 3 canciones»). */
    fun idMusica(usuario: String) = 36000 + (usuario.hashCode() and 0x3FF)

    /** Hasta cuantos avisos sueltos de un mismo tipo (retos, partidas, emisoras); con mas, uno agrupado. */
    private const val TOPE_SUELTOS = 3

    override fun traer(ctx: Context): ResultadoNovedades? {
        val token = AjustesAviso.token(ctx) ?: return null
        val prefs = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val cursores = try {
            JSONObject(prefs.getString("cursores_v2", null) ?: "{}")
        } catch (_: Exception) {
            JSONObject()
        }
        val cuerpo = JSONObject().put("p_token", token).put("p_desde", cursores).toString()
        val texto = (RevisorNovedades.peticion(URL_RPC_V6, "POST", cuerpo)
            ?: RevisorNovedades.peticion(URL_RPC_V5, "POST", cuerpo)
            ?: RevisorNovedades.peticion(URL_RPC_V4, "POST", cuerpo)
            ?: RevisorNovedades.peticion(URL_RPC_V3, "POST", cuerpo)
            ?: RevisorNovedades.peticion(URL_RPC, "POST", cuerpo))?.trim() ?: return null
        if (texto.isEmpty() || texto == "null") return ResultadoNovedades(emptyList())
        return armar(JSONObject(texto), prefs)
    }

    /** Convierte la respuesta del servidor en novedades nuevas (y guarda lo ya avisado). */
    fun armar(r: JSONObject, prefs: SharedPreferences): ResultadoNovedades {
        val e = prefs.edit()
        val nuevas = ArrayList<Novedad>()
        val retirar = ArrayList<Int>()

        // ---- solicitudes de amistad: una por id
        val avisadas = HashSet(prefs.getStringSet("solicitudes_avisadas", emptySet()) ?: emptySet())
        val sol = r.optJSONArray("solicitudes") ?: JSONArray()
        for (i in 0 until sol.length()) {
            val s = sol.optJSONObject(i) ?: continue
            val id = s.optLong("id", 0L)
            if (id <= 0L || !avisadas.add(id.toString())) continue
            nuevas.add(Novedad("solicitud", "Nueva solicitud de amistad",
                "${nombre(s)} quiere ser tu amigo en Caudal", enlace("solicitudes"), idSolicitud(id)))
        }
        e.putStringSet("solicitudes_avisadas",
            avisadas.mapNotNull { it.toLongOrNull() }.sorted().takeLast(50).map { it.toString() }.toSet())

        // ---- mensajes: una por chat; se retira la de los chats que ya se leyeron
        val chatsAntes = prefs.getStringSet("chats_mostrados", emptySet()) ?: emptySet()
        val chatsAhora = HashSet<String>()
        val men = r.optJSONArray("mensajes") ?: JSONArray()
        for (i in 0 until men.length()) {
            val m = men.optJSONObject(i) ?: continue
            val chat = m.optString("chat")
            if (chat.isBlank()) continue
            chatsAhora.add(chat)
            val ultimo = m.optLong("ultimo", 0L)
            if (ultimo <= prefs.getLong("chat_$chat", 0L)) continue
            e.putLong("chat_$chat", ultimo)
            val cuantos = m.optInt("cuantos", 1)
            val t = m.optString("texto")
            val quien = nombre(m)
            val foto = m.optString("foto_url")
            val recientes = (m.optJSONArray("recientes") ?: JSONArray()).objetos()
                .map { MensajeAviso(quien, foto, it.optString("texto"), it.optLong("ms")) }
                .filter { it.texto.isNotBlank() }
            nuevas.add(Novedad("mensaje", quien,
                if (cuantos > 1) "$t (+${cuantos - 1} más)" else t,
                enlace("chat", "chat" to chat, "usuario" to m.optString("usuario")), idChat(chat),
                convTipo = "chat", convId = chat, nombre = quien, usuario = m.optString("usuario"),
                fotoUrl = foto, recientes = recientes, tono = tonoDe(m)))
        }
        (chatsAntes - chatsAhora).forEach { retirar.add(idChat(it)) }
        e.putStringSet("chats_mostrados", chatsAhora)

        // ---- me gusta a mi perfil: una vez por persona, agrupados
        val likesVistos = lista(prefs, "likes_avisados")
        val likesCrudos = (r.optJSONArray("likes") ?: JSONArray()).objetos()
        val likes = likesCrudos.filter { likesVistos.add(it.optString("usuario")) }
        if (likes.isNotEmpty()) {
            // el servidor manda como mucho 20 nombres; los que no vinieron cuentan en el total
            val total = likes.size + maxOf(0, r.optInt("likes_total", 0) - likesCrudos.size)
            val (titulo, cuerpo) = textoLikes(likes.map { nombre(it) }, total)
            nuevas.add(Novedad("like", titulo, cuerpo, enlace("perfil"), ID_LIKES))
        }
        guardarLista(e, "likes_avisados", likesVistos)

        // ---- reacciones a mi nota: una vez por persona y nota
        val reacVistas = lista(prefs, "reac_avisadas")
        val reac = (r.optJSONArray("reacciones") ?: JSONArray()).objetos()
            .filter { reacVistas.add("${it.optLong("nota")}:${it.optString("usuario")}") }
        if (reac.isNotEmpty()) {
            val (titulo, cuerpo) = textoReacciones(reac.map { nombre(it) to it.optString("emoji") })
            nuevas.add(Novedad("reaccion", titulo, cuerpo, enlace("perfil"), ID_REACCIONES))
        }
        guardarLista(e, "reac_avisadas", reacVistas)

        // ---- me gusta a mis historias: una vez por persona e historia
        val lhVistos = lista(prefs, "likes_hist_avisados")
        val lh = (r.optJSONArray("likes_historias") ?: JSONArray()).objetos()
            .filter { lhVistos.add("${it.optLong("historia")}:${it.optString("usuario")}") }
        if (lh.isNotEmpty()) {
            val (titulo, cuerpo) = textoLikesHistoria(lh.map { nombre(it) })
            nuevas.add(Novedad("reaccion", titulo, cuerpo, enlace("perfil"), ID_LIKES_HISTORIA))
        }
        guardarLista(e, "likes_hist_avisados", lhVistos)

        // ---- mural (el cursor del servidor ya evita repetir)
        val mural = (r.optJSONArray("mural") ?: JSONArray()).objetos()
        if (mural.isNotEmpty()) {
            val (titulo, cuerpo) = textoMural(mural)
            nuevas.add(Novedad("mural", titulo, cuerpo, enlace("mural"), ID_MURAL))
        }

        // ---- grupos: una por grupo; mencion aparte; se retira al leerlo
        val gruposAntes = prefs.getStringSet("grupos_mostrados", emptySet()) ?: emptySet()
        val gruposAhora = HashSet<String>()
        val gru = r.optJSONArray("grupos") ?: JSONArray()
        for (i in 0 until gru.length()) {
            val g = gru.optJSONObject(i) ?: continue
            val id = g.optString("grupo")
            if (id.isBlank()) continue
            gruposAhora.add(id)
            val ultimo = g.optLong("ultimo", 0L)
            val menciones = g.optInt("menciones", 0)
            val mencionNueva = menciones > prefs.getInt("grupo_menc_$id", 0)
            e.putInt("grupo_menc_$id", menciones)
            if (ultimo <= prefs.getLong("grupo_$id", 0L)) continue
            e.putLong("grupo_$id", ultimo)
            val cuantos = g.optInt("cuantos", 1)
            val linea = "${g.optString("autor").ifBlank { "Alguien" }}: ${g.optString("texto")}" +
                if (cuantos > 1) " (+${cuantos - 1} más)" else ""
            val nombreGrupo = g.optString("nombre").ifBlank { "Tu grupo" }
            val recientesJson = (g.optJSONArray("recientes") ?: JSONArray()).objetos()
            val recientes = recientesJson
                .map {
                    MensajeAviso(it.optString("autor").ifBlank { "Alguien" }, it.optString("foto_url"),
                        it.optString("texto"), it.optLong("ms"))
                }
                .filter { it.texto.isNotBlank() }
            val base = Novedad("grupo", nombreGrupo, linea, enlace("grupo", "id" to id), idGrupo(id),
                convTipo = "grupo", convId = id, nombre = nombreGrupo,
                fotoUrl = recientes.lastOrNull()?.fotoUrl ?: "", recientes = recientes, esGrupo = true,
                // el tono del ultimo autor (el servidor lo manda en el grupo y en cada reciente)
                tono = tonoDe(g).ifBlank { recientesJson.lastOrNull()?.let { tonoDe(it) } ?: "" })
            nuevas.add(if (mencionNueva) base.copy(tipo = "mencion", titulo = "Te mencionaron en $nombreGrupo") else base)
        }
        (gruposAntes - gruposAhora).forEach {
            retirar.add(idGrupo(it))
            e.remove("grupo_menc_$it")
        }
        e.putStringSet("grupos_mostrados", gruposAhora)

        // ---- etiquetas en historias y notas (el cursor del servidor ya evita repetir; esto es por si acaso)
        val etVistas = lista(prefs, "etiquetas_avisadas")
        val et = (r.optJSONArray("etiquetas") ?: JSONArray()).objetos()
            .filter { it.optString("id").isNotBlank() && etVistas.add(it.optString("id")) }
        if (et.size in 1..TOPE_ETIQUETAS_SUELTAS) {
            for (x in et) {
                val (titulo, cuerpo) = textoEtiqueta(nombre(x), x.optString("tipo"))
                nuevas.add(Novedad("etiqueta", titulo, cuerpo, enlaceEtiqueta(x), idEtiqueta(x.optString("id")),
                    nombre = nombre(x), usuario = x.optString("usuario"), fotoUrl = x.optString("foto_url")))
            }
        } else if (et.isNotEmpty()) {
            val ultima = et.last()
            val nombres = et.map { nombre(it) }.distinct()
            nuevas.add(Novedad("etiqueta", "${et.size} etiquetas nuevas", if (nombres.size == 1) "${nombres[0]} te etiquetó ${et.size} veces"
                else juntar(nombres, nombres.size) + " te etiquetaron",
                enlaceEtiqueta(ultima), ID_ETIQUETAS, nombre = nombre(ultima), usuario = ultima.optString("usuario"),
                fotoUrl = ultima.optString("foto_url")))
        }
        guardarLista(e, "etiquetas_avisadas", etVistas)

        // ---- v5: seguidores, juegos, Momento Caudal y emisoras en vivo
        armarV5(r, prefs, e, nuevas)

        // ---- v6: musica nueva de quien sigues y amigos, y el resumen del dia
        armarMusica(r, prefs, e, nuevas)

        // ---- resumen semanal (el servidor lo manda una vez por semana)
        r.optJSONObject("resumen")?.let { s ->
            textoResumen(s.optInt("visitas"), s.optInt("escuchas"), s.optInt("reacciones"))?.let {
                nuevas.add(Novedad("resumen", "Tu semana en Caudal", it, enlace("perfil"), ID_RESUMEN))
            }
        }

        r.optJSONObject("cursores")?.let { e.putString("cursores_v2", it.toString()) }
        e.apply()
        return ResultadoNovedades(nuevas, retirar)
    }

    /** Lo nuevo de novedades_dispositivo_v5 (si el servidor es viejo, no viene nada y no pasa nada). */
    private fun armarV5(r: JSONObject, prefs: SharedPreferences, e: SharedPreferences.Editor, nuevas: MutableList<Novedad>) {
        // ---- «Ana empezó a seguirte» (el cursor del servidor ya evita repetir; esto es por si acaso)
        val segVistos = lista(prefs, "seguidores_avisados")
        val segCrudos = (r.optJSONArray("seguidores") ?: JSONArray()).objetos()
        val seg = segCrudos.filter { it.optString("id").isNotBlank() && segVistos.add(it.optString("id")) }
        if (seg.isNotEmpty()) {
            val total = seg.size + maxOf(0, r.optInt("seguidores_total", 0) - segCrudos.size)
            val (titulo, cuerpo) = textoSeguidores(seg.map { nombre(it) }, total)
            val x = seg.first()
            nuevas.add(Novedad("seguidor", titulo, cuerpo,
                if (total == 1) enlace("seguidor", "usuario" to x.optString("usuario")) else enlace("seguidores"),
                ID_SEGUIDORES, nombre = nombre(x), usuario = x.optString("usuario"), fotoUrl = x.optString("foto_url")))
        }
        guardarLista(e, "seguidores_avisados", segVistos)

        // ---- juegos
        val j = r.optJSONObject("juegos")
        if (j != null) {
            val jVistos = lista(prefs, "juegos_avisados")
            val retos = (j.optJSONArray("retos") ?: JSONArray()).objetos()
                .filter { jVistos.add("r" + it.optString("id")) }
            if (retos.size in 1..TOPE_SUELTOS) {
                for (x in retos) {
                    nuevas.add(Novedad("juego", textoReto(nombre(x)), "Toca para jugar tu turno",
                        enlace("jugar", "juego" to "adivina"), idReto(x.optLong("id")),
                        nombre = nombre(x), usuario = x.optString("usuario"), fotoUrl = x.optString("foto_url")))
                }
            } else if (retos.isNotEmpty()) {
                val nombres = retos.map { nombre(it) }.distinct()
                nuevas.add(Novedad("juego", "Tienes ${retos.size} retos de Adivina la canción",
                    "De " + juntar(nombres, nombres.size), enlace("jugar", "juego" to "adivina"), ID_RETOS))
            }
            val partidas = (j.optJSONArray("grupos") ?: JSONArray()).objetos()
                .filter { jVistos.add("g" + it.optString("id")) }
            if (partidas.size in 1..TOPE_SUELTOS) {
                for (x in partidas) {
                    val (titulo, cuerpo) = textoPartidaGrupo(nombre(x), x.optString("grupo_nombre"))
                    nuevas.add(Novedad("juego", titulo, cuerpo, enlace("jugar", "juego" to "adivina"),
                        idPartida(x.optLong("id")), nombre = nombre(x), usuario = x.optString("usuario")))
                }
            } else if (partidas.isNotEmpty()) {
                nuevas.add(Novedad("juego", "${partidas.size} partidas nuevas en tus grupos",
                    "Adivina la canción: tienes 24 horas para jugarlas", enlace("jugar", "juego" to "adivina"), ID_PARTIDAS))
            }
            j.optJSONObject("votar")?.let {
                nuevas.add(Novedad("juego", "Te toca votar el duelo de hoy",
                    "¿Cuál canción pasa a la siguiente ronda? Tu voto cuenta", enlace("jugar", "juego" to "duelos"), ID_VOTAR))
            }
            val ins = (j.optJSONArray("insignias") ?: JSONArray()).objetos()
                .filter { jVistos.add("i" + it.optString("clave")) }
            if (ins.isNotEmpty()) {
                val (titulo, cuerpo) = textoInsignias(ins.map { it.optString("titulo") to it.optString("detalle") })
                nuevas.add(Novedad("juego", titulo, cuerpo, enlace("jugar", "juego" to "insignias"), ID_INSIGNIAS))
            }
            guardarLista(e, "juegos_avisados", jVistos)
        }

        // ---- Momento Caudal (el servidor lo manda una vez por día, mientras esta activo)
        r.optJSONObject("momento")?.let { m ->
            val dia = m.optString("dia")
            if (dia.isNotBlank() && prefs.getString("momento_avisado", "") != dia) {
                e.putString("momento_avisado", dia)
                val (titulo, cuerpo) = textoMomento(m.optLong("empezo"), m.optLong("ahora"))
                nuevas.add(Novedad("momento", titulo, cuerpo, enlace("momento"), ID_MOMENTO))
            }
        }

        // ---- emisoras en vivo (una vez por emisora)
        val vivoVistos = lista(prefs, "en_vivo_avisados")
        val vivo = (r.optJSONArray("en_vivo") ?: JSONArray()).objetos()
            .filter { it.optString("emisora_id").isNotBlank() && vivoVistos.add(it.optString("emisora_id")) }
        if (vivo.size in 1..TOPE_SUELTOS) {
            for (x in vivo) {
                nuevas.add(Novedad("en_vivo", textoEnVivo(nombre(x), x.optString("titulo")), "Toca para escuchar",
                    enlace("emisora", "id" to x.optString("emisora_id"), "usuario" to x.optString("usuario")),
                    idEnVivo(x.optString("emisora_id")), nombre = nombre(x), usuario = x.optString("usuario"),
                    fotoUrl = x.optString("foto_url")))
            }
        } else if (vivo.isNotEmpty()) {
            val nombres = vivo.map { nombre(it) }.distinct()
            nuevas.add(Novedad("en_vivo", "${vivo.size} emisoras en vivo ahora", juntar(nombres, nombres.size) + " están en vivo",
                enlace("emisora", "usuario" to vivo.first().optString("usuario"), "id" to vivo.first().optString("emisora_id")),
                ID_EN_VIVO))
        }
        guardarLista(e, "en_vivo_avisados", vivoVistos)
    }

    /**
     * Lo nuevo de novedades_dispositivo_v6 (si el servidor es viejo, no viene nada). El servidor ya agrupa por
     * persona, respeta el tope diario y no repite (cursor); aqui ademas se recuerda cada cancion avisada.
     */
    private fun armarMusica(r: JSONObject, prefs: SharedPreferences, e: SharedPreferences.Editor, nuevas: MutableList<Novedad>) {
        val vistas = lista(prefs, "musica_avisada")
        val grupos = (r.optJSONArray("musica") ?: JSONArray()).objetos().mapNotNull { g ->
            val canciones = (g.optJSONArray("canciones") ?: JSONArray()).objetos()
                .filter { it.optString("id").isNotBlank() }
            val nuevasDeEl = canciones.filter { vistas.add(it.optString("id")) }
            if (g.optString("usuario").isBlank() || nuevasDeEl.isEmpty()) null else g to nuevasDeEl
        }
        if (grupos.size in 1..TOPE_SUELTOS) {
            for ((g, canciones) in grupos) {
                val total = maxOf(g.optInt("total", 0), g.optInt("nuevas", 0), canciones.size)
                val (titulo, cuerpo) = textoMusicaNueva(nombre(g), canciones.map { it.optString("titulo") }, total)
                val u = g.optString("usuario")
                nuevas.add(Novedad("musica", titulo, cuerpo,
                    if (total == 1) enlace("musica", "id" to canciones[0].optString("id"), "usuario" to u)
                    else enlace("musica", "usuario" to u),
                    idMusica(u), nombre = nombre(g), usuario = u, fotoUrl = g.optString("foto_url")))
            }
        } else if (grupos.isNotEmpty()) {
            val nombres = grupos.map { nombre(it.first) }
            val canciones = grupos.sumOf { maxOf(it.first.optInt("nuevas", 0), it.second.size) }
            nuevas.add(Novedad("musica", "Música nueva de " + juntar(nombres, nombres.size),
                "$canciones canciones nuevas · Escúchalas en Caudal", enlace("musica"), ID_MUSICA))
        }
        guardarLista(e, "musica_avisada", vistas)

        // ---- el resumen del dia para lo demas de la comunidad (sin nombres; el servidor lo manda una vez al dia)
        r.optJSONObject("musica_resumen")?.let { s ->
            textoMusicaResumen(s.optInt("canciones"), s.optInt("personas"))?.let { (titulo, cuerpo) ->
                nuevas.add(Novedad("musica", titulo, cuerpo, enlace("musica"), ID_MUSICA_RESUMEN))
            }
        }
    }

    // ---------- textos (cortos y naturales) ----------

    /** «Beto subió “Luna”» / «Beto subió 3 canciones nuevas». */
    fun textoMusicaNueva(quien: String, titulos: List<String>, total: Int): Pair<String, String> {
        val t = titulos.map { it.trim() }.filter { it.isNotEmpty() }
        if (total <= 1) {
            return (if (t.isEmpty()) "$quien subió una canción nueva" else "$quien subió “${t[0]}”") to "Escúchala en Caudal"
        }
        val lista = t.take(2).joinToString(", ") { "“$it”" }
        val resto = total - minOf(t.size, 2)
        val detalle = when {
            lista.isEmpty() -> ""
            resto > 0 -> "$lista y $resto más · "
            else -> "$lista · "
        }
        return "$quien subió $total canciones nuevas" to "${detalle}Escúchalas en Caudal"
    }

    /** «Música nueva en la comunidad» · «5 canciones de 3 personas». */
    fun textoMusicaResumen(canciones: Int, personas: Int): Pair<String, String>? {
        if (canciones <= 0) return null
        val c = if (canciones == 1) "1 canción" else "$canciones canciones"
        val p = if (personas == 1) "1 persona" else "$personas personas"
        return "Música nueva en la comunidad" to "$c de $p · Escúchalas en Caudal"
    }

    /** «Ana empezó a seguirte» / «Ana y Beto empezaron a seguirte» / «Ana y 3 más empezaron a seguirte». */
    fun textoSeguidores(nombres: List<String>, total: Int): Pair<String, String> = when {
        total <= 1 -> "${nombres[0]} empezó a seguirte" to "Toca para ver su perfil"
        total == 2 && nombres.size >= 2 -> "${nombres[0]} y ${nombres[1]} empezaron a seguirte" to "Toca para ver tus seguidores"
        else -> "${nombres[0]} y ${total - 1} más empezaron a seguirte" to "Toca para ver tus seguidores"
    }

    fun textoReto(quien: String) = "$quien te retó a Adivina la canción"

    fun textoPartidaGrupo(quien: String, grupo: String): Pair<String, String> =
        "Partida nueva en ${grupo.ifBlank { "tu grupo" }}" to "$quien armó una de Adivina la canción. Tienes 24 horas"

    fun textoInsignias(i: List<Pair<String, String>>): Pair<String, String> =
        if (i.size == 1) "Ganaste una insignia: ${i[0].first}" to i[0].second.ifBlank { "Toca para verla" }
        else "Ganaste ${i.size} insignias" to i.joinToString(", ") { it.first }

    /** El texto del Momento: a tiempo, o cuánto lleva ya si llega tarde. */
    fun textoMomento(empezo: Long, ahora: Long): Pair<String, String> {
        val min = if (empezo > 0 && ahora > empezo) ((ahora - empezo) / 60000L).toInt() else 0
        return if (min < 2) "¡Es el Momento Caudal!" to "Comparte lo que suena en 2 minutos"
        else "¡Es el Momento Caudal!" to "Empezó hace $min min. Aún puedes compartir lo que suena"
    }

    fun textoEnVivo(quien: String, titulo: String) =
        if (titulo.isBlank()) "$quien está en vivo" else "$quien está en vivo: $titulo"

    fun textoLikes(nombres: List<String>, total: Int): Pair<String, String> = when {
        total <= 1 -> "A ${nombres[0]} le gustó tu perfil" to "Toca para ver tu perfil"
        total == 2 && nombres.size >= 2 -> "A ${nombres[0]} y ${nombres[1]} les gustó tu perfil" to "Toca para ver tu perfil"
        else -> "$total personas le dieron me gusta a tu perfil" to juntar(nombres, total)
    }

    // las notas ya no se reaccionan con emojis: cada reaccion (vieja o nueva) es un «me gusta»
    fun textoReacciones(r: List<Pair<String, String>>): Pair<String, String> =
        if (r.size == 1) "A ${r[0].first} le gustó tu nota" to "Toca para verla"
        else "A ${r.size} personas les gustó tu nota" to juntar(r.map { it.first }, r.size)

    fun textoLikesHistoria(nombres: List<String>): Pair<String, String> =
        if (nombres.size == 1) "A ${nombres[0]} le gustó tu historia" to "Toca para ver tu perfil"
        else "A ${nombres.size} personas les gustó tu historia" to juntar(nombres, nombres.size)

    fun textoMural(m: List<JSONObject>): Pair<String, String> {
        if (m.size == 1) {
            val x = m[0]
            val titulo = if (x.optBoolean("de_cumple")) "${nombre(x)} te dedicó una canción por tu cumple 🎂"
            else "${nombre(x)} te dejó una canción en tu mural"
            val cancion = x.optString("titulo").let { if (it.isBlank()) "" else "♪ $it" }
            val mensaje = x.optString("mensaje")
            return titulo to listOf(cancion, mensaje).filter { it.isNotBlank() }.joinToString(" — ").ifBlank { "Toca para escucharla" }
        }
        val nombres = m.map { nombre(it) }.distinct()
        return "${m.size} canciones nuevas en tu mural" to "De " + juntar(nombres, nombres.size)
    }

    fun textoResumen(visitas: Int, escuchas: Int, reacciones: Int): String? {
        val partes = ArrayList<String>()
        if (visitas > 0) partes.add(if (visitas == 1) "1 persona vio tu perfil" else "$visitas personas vieron tu perfil")
        if (escuchas > 0) partes.add(if (escuchas == 1) "1 escuchó tu música" else "$escuchas escucharon tu música")
        if (reacciones > 0) partes.add(if (reacciones == 1) "a 1 le gustó tu nota" else "a $reacciones les gustó tu nota")
        return if (partes.isEmpty()) null else "Esta semana " + partes.joinToString(", ")
    }

    /** «Ana te etiquetó en su historia» / «… en su nota». */
    fun textoEtiqueta(quien: String, tipo: String): Pair<String, String> =
        if (tipo == "nota") "$quien te etiquetó en su nota" to "Toca para verla"
        else "$quien te etiquetó en su historia" to "Toca para verla"

    private fun enlaceEtiqueta(x: JSONObject) =
        enlace("etiqueta", "usuario" to x.optString("usuario"), "tipo" to (if (x.optString("tipo") == "nota") "nota" else "historia"))

    /** «Ana, Beto y 3 más» */
    fun juntar(nombres: List<String>, total: Int): String {
        val v = nombres.take(2)
        val resto = total - v.size
        return when {
            resto > 0 -> v.joinToString(", ") + " y $resto más"
            v.size == 2 -> "${v[0]} y ${v[1]}"
            else -> v.firstOrNull() ?: ""
        }
    }

    // ---------- ayudas ----------

    /** El tono de donador que trae [o] (`tono`), o "" si no trae (null, servidor viejo o clave desconocida). */
    fun tonoDe(o: JSONObject): String =
        if (o.isNull("tono")) "" else o.optString("tono").trim().lowercase().takeIf { it in NotificacionesCaudal.TONOS } ?: ""

    private fun nombre(o: JSONObject) = o.optString("nombre").ifBlank { o.optString("usuario") }.ifBlank { "Alguien" }

    fun enlace(ir: String, vararg datos: Pair<String, String>): String {
        val b = Uri.Builder().scheme("caudal").authority("aviso").appendQueryParameter("ir", ir)
        for ((k, v) in datos) if (v.isNotBlank()) b.appendQueryParameter(k, v)
        return b.build().toString()
    }

    private fun JSONArray.objetos(): List<JSONObject> = (0 until length()).mapNotNull { optJSONObject(it) }

    private fun lista(prefs: SharedPreferences, clave: String): LinkedHashSet<String> {
        val s = LinkedHashSet<String>()
        try {
            val a = JSONArray(prefs.getString(clave, null) ?: "[]")
            for (i in 0 until a.length()) s.add(a.optString(i))
        } catch (_: Exception) {
        }
        return s
    }

    private fun guardarLista(e: SharedPreferences.Editor, clave: String, s: LinkedHashSet<String>) {
        e.putString(clave, JSONArray(s.toList().takeLast(TOPE_RECUERDOS)).toString())
    }
}
