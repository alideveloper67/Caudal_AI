package com.kevinrr.caudal

import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import org.json.JSONArray
import org.json.JSONObject

/**
 * La fuente de hoy: pregunta a Supabase (rpc/novedades_dispositivo_v2) con el token del dispositivo, sin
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
    private const val TOPE_RECUERDOS = 200

    // ids fijas: una notificacion por tipo, que se reemplaza (agrupada)
    const val ID_LIKES = 30001
    const val ID_REACCIONES = 30002
    const val ID_MURAL = 30003
    const val ID_RESUMEN = 30004
    const val ID_LIKES_HISTORIA = 30005

    fun idChat(chat: String) = 9000 + (chat.hashCode() and 0x3FF)
    fun idGrupo(grupo: String) = 31000 + (grupo.hashCode() and 0x3FF)
    fun idSolicitud(id: Long) = (20000 + (id and 0x3FFF)).toInt()

    override fun traer(ctx: Context): ResultadoNovedades? {
        val token = AjustesAviso.token(ctx) ?: return null
        val prefs = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val cursores = try {
            JSONObject(prefs.getString("cursores_v2", null) ?: "{}")
        } catch (_: Exception) {
            JSONObject()
        }
        val cuerpo = JSONObject().put("p_token", token).put("p_desde", cursores).toString()
        val texto = (RevisorNovedades.peticion(URL_RPC_V3, "POST", cuerpo)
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
            nuevas.add(Novedad("mensaje", nombre(m),
                if (cuantos > 1) "$t (+${cuantos - 1} más)" else t,
                enlace("chat", "chat" to chat, "usuario" to m.optString("usuario")), idChat(chat)))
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
            nuevas.add(
                if (mencionNueva) Novedad("mencion", "Te mencionaron en $nombreGrupo", linea,
                    enlace("grupo", "id" to id), idGrupo(id))
                else Novedad("grupo", nombreGrupo, linea, enlace("grupo", "id" to id), idGrupo(id))
            )
        }
        (gruposAntes - gruposAhora).forEach {
            retirar.add(idGrupo(it))
            e.remove("grupo_menc_$it")
        }
        e.putStringSet("grupos_mostrados", gruposAhora)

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

    // ---------- textos (cortos y naturales) ----------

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
