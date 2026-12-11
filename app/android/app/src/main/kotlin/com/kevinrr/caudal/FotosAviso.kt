package com.kevinrr.caudal

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Shader
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

/**
 * Las fotos redondas de las notificaciones (como en WhatsApp). Se bajan con un plazo corto, se recortan en
 * circulo y se guardan en la cache de la app (por hash de la url) para no bajarlas en cada aviso. Si no hay
 * foto o falla, un circulo de color con la inicial. Hace red: nunca desde el hilo principal.
 */
object FotosAviso {
    private const val LADO = 192
    private const val VIGENCIA_MS = 24L * 60 * 60 * 1000

    /** Tiempo total para bajar fotos en una notificacion (un grupo puede traer varias personas). */
    class Plazo(ms: Long = 6000) {
        private val hasta = System.currentTimeMillis() + ms
        fun quedaMs(): Long = hasta - System.currentTimeMillis()
    }

    private val colores = intArrayOf(
        0xFF22D3EE.toInt(), 0xFFA78BFA.toInt(), 0xFFF472B6.toInt(), 0xFF34D399.toInt(),
        0xFFFBBF24.toInt(), 0xFFF87171.toInt(), 0xFF60A5FA.toInt(), 0xFFFB923C.toInt(),
    )

    /** La foto redonda de [url]; si no se puede, la inicial de [nombre] en un circulo de color. */
    fun circulo(ctx: Context, nombre: String, url: String, plazo: Plazo): Bitmap? = try {
        (if (url.startsWith("http")) foto(ctx, url, plazo) else null) ?: inicial(nombre)
    } catch (_: Throwable) {
        null
    }

    private fun foto(ctx: Context, url: String, plazo: Plazo): Bitmap? {
        val dir = File(ctx.cacheDir, "avisos_fotos").apply { mkdirs() }
        val archivo = File(dir, hash(url) + ".png")
        if (archivo.exists() && System.currentTimeMillis() - archivo.lastModified() < VIGENCIA_MS) {
            BitmapFactory.decodeFile(archivo.path)?.let { return it }
        }
        val queda = plazo.quedaMs()
        if (queda < 500) return if (archivo.exists()) BitmapFactory.decodeFile(archivo.path) else null
        val bytes = try {
            bajar(url, minOf(queda, 4000L).toInt())
        } catch (_: Exception) {
            null
        } ?: return if (archivo.exists()) BitmapFactory.decodeFile(archivo.path) else null
        val crudo = decodificar(bytes) ?: return null
        val redondo = recortar(crudo)
        try {
            FileOutputStream(archivo).use { redondo.compress(Bitmap.CompressFormat.PNG, 100, it) }
        } catch (_: Exception) {
        }
        return redondo
    }

    private fun bajar(url: String, ms: Int): ByteArray? {
        val c = URL(url).openConnection() as HttpURLConnection
        c.connectTimeout = ms
        c.readTimeout = ms
        c.instanceFollowRedirects = true
        try {
            if (c.responseCode !in 200..299) return null
            // tope de 3 MB: una foto de perfil no pesa mas
            if (c.contentLengthLong > 3_000_000L) return null
            return c.inputStream.use { it.readBytes() }.takeIf { it.size <= 3_000_000 }
        } finally {
            c.disconnect()
        }
    }

    private fun decodificar(bytes: ByteArray): Bitmap? {
        val o = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, o)
        if (o.outWidth <= 0 || o.outHeight <= 0) return null
        var muestra = 1
        while (minOf(o.outWidth, o.outHeight) / (muestra * 2) >= LADO) muestra *= 2
        return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = muestra })
    }

    /** Recorte cuadrado centrado y circulo de LADO x LADO. */
    fun recortar(src: Bitmap): Bitmap {
        val salida = Bitmap.createBitmap(LADO, LADO, Bitmap.Config.ARGB_8888)
        val lado = minOf(src.width, src.height).toFloat()
        val escala = LADO / lado
        val m = Matrix().apply {
            postTranslate(-(src.width - lado) / 2f, -(src.height - lado) / 2f)
            postScale(escala, escala)
        }
        val pincel = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG).apply {
            shader = BitmapShader(src, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).apply { setLocalMatrix(m) }
        }
        Canvas(salida).drawCircle(LADO / 2f, LADO / 2f, LADO / 2f, pincel)
        return salida
    }

    /** Circulo de color (segun el nombre) con la inicial en blanco. */
    fun inicial(nombre: String): Bitmap {
        val n = nombre.trim()
        val letra = if (n.isEmpty()) "?" else n.substring(0, n.offsetByCodePoints(0, 1)).uppercase()
        val salida = Bitmap.createBitmap(LADO, LADO, Bitmap.Config.ARGB_8888)
        val c = Canvas(salida)
        val fondo = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = colores[(n.hashCode() and 0x7FFFFFFF) % colores.size] }
        c.drawCircle(LADO / 2f, LADO / 2f, LADO / 2f, fondo)
        val texto = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            textSize = LADO * 0.46f
            textAlign = Paint.Align.CENTER
            isFakeBoldText = true
        }
        val y = LADO / 2f - (texto.descent() + texto.ascent()) / 2f
        c.drawText(letra, LADO / 2f, y, texto)
        return salida
    }

    private fun hash(s: String): String =
        MessageDigest.getInstance("SHA-1").digest(s.toByteArray()).joinToString("") { "%02x".format(it) }
}
