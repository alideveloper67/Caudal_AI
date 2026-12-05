package com.kevinrr.caudal

import android.bluetooth.BluetoothClass
import android.bluetooth.BluetoothDevice
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.view.KeyEvent

/**
 * Se entera de que se conectó un Bluetooth aunque Caudal esté cerrado (las
 * conexiones ACL son de los avisos que Android sigue entregando a los receptores
 * del manifiesto). Si es el coche que se eligió en Ajustes > Modo coche y Caudal
 * no está a la vista, deja un aviso: con un toque se abre el modo coche.
 *
 * Además, Ajustes › Sonido › «Al conectar el Bluetooth» › «Seguir con lo último»: con Caudal
 * cerrado y unos audífonos/parlante/coche (clase de audio) recién conectados, deja una marca con
 * la hora (`flutter.bt_seguir_marca`) y manda «play» al servicio de música. El servicio ignora los
 * botones en frío salvo que encuentre esa marca reciente (servicio_audio.dart, < 20 s, una vez):
 * así lo de siempre («No hacer nada») sigue sin sonar solo. Android 12+ deja arrancar la música
 * en primer plano desde este aviso de Bluetooth porque requiere BLUETOOTH_CONNECT.
 *
 * Lo elegido lo guarda Dart con shared_preferences: archivo FlutterSharedPreferences,
 * claves con el prefijo "flutter.".
 */
class CocheReceptor : BroadcastReceiver() {
    override fun onReceive(contexto: Context, intent: Intent) {
        when (intent.action) {
            BluetoothDevice.ACTION_ACL_CONNECTED -> alConectar(contexto, intent)
            BluetoothDevice.ACTION_ACL_DISCONNECTED -> {
                val d = CocheBluetooth.dispositivoDe(intent) ?: return
                if (elegido(contexto, d.address ?: "")) CocheBluetooth.quitarAviso(contexto)
            }
        }
    }

    private fun alConectar(contexto: Context, intent: Intent) {
        // con Caudal a la vista lo atiende Dart (abre el modo coche al momento)
        if (CocheBluetooth.actividadVisible) return
        val prefs = contexto.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        if (!prefs.getBoolean("flutter.coche_abrir_solo", false)) {
            // «Abrir el modo coche» manda; si no está, quizá «Seguir con lo último»
            if (prefs.getString("flutter.bt_al_conectar", "nada") == "seguir") seguir(contexto, intent)
            return
        }
        val d = CocheBluetooth.dispositivoDe(intent) ?: return
        val direccion = d.address ?: return
        if (!elegido(contexto, direccion)) return
        val nombre = CocheBluetooth.nombreDe(d).ifBlank { nombreGuardado(contexto, direccion) }
        CocheBluetooth.notificar(contexto, nombre)
    }

    /** «Seguir con lo último» con Caudal cerrado (abierto o de fondo lo hace Dart: al_conectar_bluetooth.dart). */
    private fun seguir(contexto: Context, intent: Intent) {
        // proceso vivo con Dart publicando: Dart se entera por el cambio de salida y sigue él
        if (CaudalWidget.Puente.vivo(contexto)) return
        val d = CocheBluetooth.dispositivoDe(intent) ?: return
        val clase = try {
            d.bluetoothClass
        } catch (_: SecurityException) {
            null
        }
        // solo lo que suena (audífonos, parlantes, coche): no un reloj, un teclado o un ratón
        if (clase?.majorDeviceClass != BluetoothClass.Device.Major.AUDIO_VIDEO) return
        val app = contexto.applicationContext
        val prefs = app.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        prefs.edit().putLong("flutter.bt_seguir_marca", System.currentTimeMillis()).apply()
        // la conexión ACL llega antes que el perfil de audio: un momento para que el sonido salga
        // ya por el Bluetooth y no por el altavoz del teléfono
        val pendiente = goAsync()
        Handler(Looper.getMainLooper()).postDelayed({
            try {
                CaudalWidget.mandarTecla(app, KeyEvent.KEYCODE_MEDIA_PLAY)
            } catch (_: Exception) {
            } finally {
                pendiente.finish()
            }
        }, 2500)
    }

    private fun lineas(contexto: Context): List<Pair<String, String>> {
        val prefs = contexto.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val texto = prefs.getString("flutter.coche_dispositivos", "") ?: ""
        return texto.split('\n').mapNotNull { linea ->
            val i = linea.indexOf('|')
            val dir = (if (i < 0) linea else linea.substring(0, i)).trim().uppercase()
            if (dir.isEmpty()) null else dir to (if (i < 0) "" else linea.substring(i + 1))
        }
    }

    private fun elegido(contexto: Context, direccion: String): Boolean =
        lineas(contexto).any { it.first == direccion.uppercase() }

    private fun nombreGuardado(contexto: Context, direccion: String): String =
        lineas(contexto).firstOrNull { it.first == direccion.uppercase() }?.second ?: ""
}
