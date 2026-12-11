package com.kevinrr.caudal

import android.app.Activity
import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Color
import android.graphics.Outline
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewGroup
import android.view.ViewOutlineProvider
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextClock
import android.widget.TextView
import androidx.core.content.ContextCompat
import kotlin.math.abs

/**
 * La pantalla de bloqueo de Caudal (beneficio de donador): encima del bloqueo, sin desbloquear nada.
 * La carátula, un fondo con sus colores, la hora, la letra en vivo verso a verso (el que suena en grande,
 * el anterior y el siguiente tenues) y anterior / pausa / siguiente. Se cierra deslizando hacia arriba
 * (el teléfono pide entonces su PIN o su huella, como siempre) o sola al desbloquear.
 *
 * Gasto: solo existe mientras la pantalla está encendida y bloqueada; no mantiene la pantalla encendida
 * (se apaga sola como el bloqueo normal) y las animaciones son las del cambio de verso, nada en bucle.
 * Lo que dibuja llega de PantallaBloqueoCaudal (la app manda la letra ya sincronizada con su desfase).
 */
class PantallaBloqueoActivity : Activity() {
    private lateinit var raiz: FrameLayout
    private lateinit var contenido: LinearLayout
    private lateinit var fondo: GradientDrawable
    private lateinit var caratula: ImageView
    private lateinit var titulo: TextView
    private lateinit var artista: TextView
    private lateinit var bloqueLetra: LinearLayout
    private lateinit var anterior: TextView
    private lateinit var linea: TextView
    private lateinit var siguiente: TextView
    private lateinit var sinLetra: TextView
    private lateinit var pausa: ImageButton
    private var visible = false
    private var lineaPuesta = ""
    private var arteOrigen: String? = null
    private var sonandoVisto: Boolean? = null

    private val alDesbloquear = object : BroadcastReceiver() {
        override fun onReceive(c: Context, i: Intent) {
            if (i.action == Intent.ACTION_USER_PRESENT) finish()
        }
    }

    private fun dp(v: Float) = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, resources.displayMetrics)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            // la pantalla la enciende la persona, nunca esta pantalla
            setTurnScreenOn(false)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED)
        }
        window.statusBarColor = Color.TRANSPARENT
        window.navigationBarColor = Color.TRANSPARENT
        @Suppress("DEPRECATION")
        window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
            View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
        construir()
        setContentView(raiz)
        try {
            ContextCompat.registerReceiver(this, alDesbloquear, IntentFilter(Intent.ACTION_USER_PRESENT),
                ContextCompat.RECEIVER_EXPORTED) // avisos protegidos: solo los manda el sistema
        } catch (_: Exception) {
        }
        PantallaBloqueoCaudal.alCambiar = { runOnUiThread { pintar(animar = visible) } }
        PantallaBloqueoCaudal.alCerrar = { runOnUiThread { finish() } }
        PantallaBloqueoCaudal.alAbrir(this)
        pintar(animar = false)
    }

    override fun onResume() {
        super.onResume()
        visible = true
        // si mientras estaba apagada se desbloqueó (huella), no queda encima
        if (!(getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager).isKeyguardLocked) {
            finish()
            return
        }
        pintar(animar = false)
    }

    override fun onPause() {
        visible = false
        linea.animate().cancel()
        contenido.animate().cancel()
        super.onPause()
    }

    override fun onDestroy() {
        PantallaBloqueoCaudal.abierta = false
        PantallaBloqueoCaudal.alCambiar = null
        PantallaBloqueoCaudal.alCerrar = null
        try {
            unregisterReceiver(alDesbloquear)
        } catch (_: Exception) {
        }
        super.onDestroy()
    }

    // ------------------------------------------------------------ vistas

    private fun texto(sp: Float, color: Int, negrita: Boolean = false, lineas: Int = 1): TextView = TextView(this).apply {
        setTextColor(color)
        setTextSize(TypedValue.COMPLEX_UNIT_SP, sp)
        typeface = Typeface.create(if (negrita) "sans-serif-black" else "sans-serif-medium", Typeface.NORMAL)
        gravity = Gravity.CENTER
        maxLines = lineas
        ellipsize = TextUtils.TruncateAt.END
        includeFontPadding = false
    }

    private fun construir() {
        fondo = GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, intArrayOf(0xFF1A1030.toInt(), 0xFF06070A.toInt()))
        raiz = FrameLayout(this).apply { background = fondo }
        // un velo para que el texto blanco se lea siempre, aunque la carátula sea clara
        raiz.addView(View(this).apply {
            background = GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,
                intArrayOf(0x33000000, 0x00000000, 0x66000000))
        }, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))

        contenido = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(dp(28f).toInt(), dp(56f).toInt(), dp(28f).toInt(), dp(28f).toInt())
        }
        raiz.addView(contenido, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))

        // la hora y la fecha (las cuenta el sistema: no hay relojes propios)
        contenido.addView(TextClock(this).apply {
            format12Hour = "h:mm"
            format24Hour = "H:mm"
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 58f)
            typeface = Typeface.create("sans-serif-thin", Typeface.NORMAL)
            gravity = Gravity.CENTER
            includeFontPadding = false
        })
        contenido.addView(TextClock(this).apply {
            format12Hour = "EEEE d 'de' MMMM"
            format24Hour = "EEEE d 'de' MMMM"
            setTextColor(0xB3FFFFFF.toInt())
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
            gravity = Gravity.CENTER
            setPadding(0, dp(4f).toInt(), 0, dp(26f).toInt())
        })

        // carátula + título y artista
        val fila = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        caratula = ImageView(this).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            setBackgroundColor(0x33FFFFFF)
            outlineProvider = object : ViewOutlineProvider() {
                override fun getOutline(v: View, o: Outline) = o.setRoundRect(0, 0, v.width, v.height, dp(14f))
            }
            clipToOutline = true
            elevation = dp(10f)
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }
        val lado = dp(76f).toInt()
        fila.addView(caratula, LinearLayout.LayoutParams(lado, lado))
        val textos = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(16f).toInt(), 0, 0, 0)
        }
        titulo = texto(19f, Color.WHITE, negrita = true).apply { gravity = Gravity.START }
        artista = texto(15f, 0xB3FFFFFF.toInt()).apply { gravity = Gravity.START; setPadding(0, dp(4f).toInt(), 0, 0) }
        textos.addView(titulo)
        textos.addView(artista)
        fila.addView(textos, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        contenido.addView(fila, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        // la letra: ocupa todo el alto que queda
        bloqueLetra = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
        }
        anterior = texto(17f, 0x61FFFFFF, lineas = 2)
        linea = texto(31f, Color.WHITE, negrita = true, lineas = 4).apply {
            setPadding(0, dp(18f).toInt(), 0, dp(18f).toInt())
            setLineSpacing(0f, 1.08f)
        }
        siguiente = texto(20f, 0x9EFFFFFF.toInt(), lineas = 3)
        bloqueLetra.addView(anterior)
        bloqueLetra.addView(linea)
        bloqueLetra.addView(siguiente)
        sinLetra = texto(15f, 0x8CFFFFFF.toInt(), lineas = 2).apply {
            text = "Esta canción no tiene letra sincronizada"
            visibility = View.GONE
        }
        bloqueLetra.addView(sinLetra)
        contenido.addView(bloqueLetra, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))

        // controles
        val controles = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
        }
        controles.addView(boton(R.drawable.ic_widget_anterior, "Canción anterior", KeyEvent.KEYCODE_MEDIA_PREVIOUS, false))
        pausa = boton(R.drawable.ic_widget_pausa_oscuro, "Pausar", KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, true)
        controles.addView(pausa)
        controles.addView(boton(R.drawable.ic_widget_siguiente, "Canción siguiente", KeyEvent.KEYCODE_MEDIA_NEXT, false))
        contenido.addView(controles)

        contenido.addView(texto(12.5f, 0x80FFFFFF.toInt()).apply {
            text = "Desliza hacia arriba para cerrar"
            setPadding(0, dp(18f).toInt(), 0, 0)
        })
        raiz.contentDescription = "Pantalla de bloqueo de Caudal. Desliza hacia arriba para cerrar."
    }

    private fun boton(icono: Int, nombre: String, tecla: Int, grande: Boolean): ImageButton {
        val lado = dp(if (grande) 72f else 60f).toInt()
        return ImageButton(this).apply {
            setImageResource(icono)
            contentDescription = nombre
            scaleType = ImageView.ScaleType.CENTER_INSIDE
            val p = dp(if (grande) 20f else 16f).toInt()
            setPadding(p, p, p, p)
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(if (grande) Color.WHITE else 0x1FFFFFFF)
            }
            layoutParams = LinearLayout.LayoutParams(lado, lado).apply {
                val m = dp(14f).toInt()
                setMargins(m, 0, m, 0)
            }
            setOnClickListener { tecla(tecla) }
        }
    }

    /** Las órdenes van como las teclas multimedia de unos audífonos: llegan a la sesión de Caudal. */
    private fun tecla(codigo: Int) {
        try {
            val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            val t = SystemClock.uptimeMillis()
            am.dispatchMediaKeyEvent(KeyEvent(t, t, KeyEvent.ACTION_DOWN, codigo, 0))
            am.dispatchMediaKeyEvent(KeyEvent(t, t, KeyEvent.ACTION_UP, codigo, 0))
        } catch (_: Exception) {
        }
        if (codigo == KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE) ponerPausa(!PantallaBloqueoCaudal.sonando)
    }

    private fun ponerPausa(sonando: Boolean) {
        pausa.setImageResource(if (sonando) R.drawable.ic_widget_pausa_oscuro else R.drawable.ic_widget_play_oscuro)
        pausa.contentDescription = if (sonando) "Pausar" else "Reproducir"
    }

    // ------------------------------------------------------------ pintar

    private fun pintar(animar: Boolean) {
        val c = PantallaBloqueoCaudal.cancion
        if (c == null) {
            finish()
            return
        }
        titulo.text = c.titulo
        artista.text = c.artista
        artista.visibility = if (c.artista.isBlank()) View.GONE else View.VISIBLE
        if (sonandoVisto != PantallaBloqueoCaudal.sonando) {
            sonandoVisto = PantallaBloqueoCaudal.sonando
            ponerPausa(PantallaBloqueoCaudal.sonando)
        }

        val a = PantallaBloqueoCaudal.arte
        if (a == null) {
            PantallaBloqueoCaudal.cargarArte(this, c.caratula)
        } else if (a.origen != arteOrigen) {
            arteOrigen = a.origen
            if (a.imagen != null) caratula.setImageBitmap(a.imagen) else caratula.setImageResource(R.drawable.ic_notificacion)
            fondo.colors = intArrayOf(a.arriba, a.abajo)
            pausa.background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(a.acento)
            }
        }

        val v = PantallaBloqueoCaudal.verso
        val hay = c.hayLetra && v != null
        anterior.visibility = if (hay && !v!!.anterior.isBlank()) View.VISIBLE else View.INVISIBLE
        siguiente.visibility = if (hay && !v!!.siguiente.isBlank()) View.VISIBLE else View.INVISIBLE
        linea.visibility = if (hay) View.VISIBLE else View.GONE
        sinLetra.visibility = if (c.hayLetra) View.GONE else View.VISIBLE
        if (!hay) return
        anterior.text = v!!.anterior
        siguiente.text = v.siguiente
        if (v.linea == lineaPuesta) return
        lineaPuesta = v.linea
        linea.text = v.linea
        linea.contentDescription = v.linea
        if (animar) {
            // el verso nuevo sube un poco y aparece (solo con la pantalla encendida y visible)
            linea.animate().cancel()
            linea.alpha = 0f
            linea.translationY = dp(16f)
            linea.animate().alpha(1f).translationY(0f).setDuration(280).start()
        } else {
            linea.alpha = 1f
            linea.translationY = 0f
        }
    }

    // ------------------------------------------------------------ deslizar para cerrar

    private var desdeY = 0f
    private var arrastrando = false
    private var velocidad: VelocityTracker? = null

    override fun dispatchTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                desdeY = e.rawY
                arrastrando = false
                velocidad?.recycle()
                velocidad = VelocityTracker.obtain().also { it.addMovement(e) }
            }
            MotionEvent.ACTION_MOVE -> {
                velocidad?.addMovement(e)
                val dy = e.rawY - desdeY
                if (!arrastrando && dy < -dp(12f)) {
                    arrastrando = true
                    // los botones dejan de recibir este toque: es un deslizamiento
                    val cancelar = MotionEvent.obtain(e).apply { action = MotionEvent.ACTION_CANCEL }
                    super.dispatchTouchEvent(cancelar)
                    cancelar.recycle()
                }
                if (arrastrando) {
                    contenido.translationY = minOf(0f, dy)
                    contenido.alpha = (1f + dy / (raiz.height * 0.6f)).coerceIn(0.2f, 1f)
                    return true
                }
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                if (arrastrando) {
                    velocidad?.addMovement(e)
                    velocidad?.computeCurrentVelocity(1000)
                    val vy = velocidad?.yVelocity ?: 0f
                    val dy = e.rawY - desdeY
                    velocidad?.recycle()
                    velocidad = null
                    arrastrando = false
                    if (e.actionMasked == MotionEvent.ACTION_UP && (dy < -raiz.height * 0.22f || (vy < -dp(900f) && abs(dy) > dp(40f)))) {
                        cerrar()
                    } else {
                        contenido.animate().translationY(0f).alpha(1f).setDuration(200).start()
                    }
                    return true
                }
                velocidad?.recycle()
                velocidad = null
            }
        }
        return super.dispatchTouchEvent(e)
    }

    /** Se va hacia arriba y, si el teléfono tiene PIN o huella, Android los pide (aquí no se salta nada). */
    private fun cerrar() {
        contenido.animate().translationY(-raiz.height.toFloat() * 0.4f).alpha(0f).setDuration(180).withEndAction {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                try {
                    val km = getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
                    km.requestDismissKeyguard(this, object : KeyguardManager.KeyguardDismissCallback() {
                        override fun onDismissSucceeded() = finish()
                        override fun onDismissCancelled() = finish()
                        override fun onDismissError() = finish()
                    })
                    return@withEndAction
                } catch (_: Exception) {
                }
            }
            finish()
        }.start()
    }
}
