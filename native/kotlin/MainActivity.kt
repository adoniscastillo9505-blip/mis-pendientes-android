package com.adonis.mis_pendientes

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.speech.RecognizerIntent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** Actividad principal + dictado por voz con el reconocedor del sistema (ventanita de Google). */
class MainActivity : FlutterActivity() {
    private var pendiente: MethodChannel.Result? = null
    private var usandoBt = false

    private val audio by lazy { getSystemService(Context.AUDIO_SERVICE) as AudioManager }

    /** Si hay audífonos Bluetooth con micrófono, manda la captura de voz por ellos. Devuelve true si lo logró. */
    private fun microBluetooth(): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= 31) {
                val d = audio.availableCommunicationDevices.firstOrNull {
                    it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO || it.type == AudioDeviceInfo.TYPE_BLE_HEADSET
                } ?: return false
                audio.mode = AudioManager.MODE_IN_COMMUNICATION
                audio.setCommunicationDevice(d)
            } else {
                @Suppress("DEPRECATION")
                if (!audio.isBluetoothScoAvailableOffCall) return false
                val hayBt = audio.getDevices(AudioManager.GET_DEVICES_INPUTS)
                    .any { it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO }
                if (!hayBt) return false
                audio.mode = AudioManager.MODE_IN_COMMUNICATION
                @Suppress("DEPRECATION")
                audio.startBluetoothSco()
                @Suppress("DEPRECATION")
                audio.isBluetoothScoOn = true
            }
            true
        } catch (e: Exception) {
            false
        }
    }

    private fun soltarBluetooth() {
        if (!usandoBt) return
        usandoBt = false
        try {
            if (Build.VERSION.SDK_INT >= 31) {
                audio.clearCommunicationDevice()
            } else {
                @Suppress("DEPRECATION")
                audio.isBluetoothScoOn = false
                @Suppress("DEPRECATION")
                audio.stopBluetoothSco()
            }
            audio.mode = AudioManager.MODE_NORMAL
        } catch (_: Exception) {}
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mispendientes/voz").setMethodCallHandler { call, result ->
            if (call.method != "dictar") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            pendiente?.success(null)
            pendiente = result
            val i = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                putExtra(RecognizerIntent.EXTRA_LANGUAGE, "es-MX")
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, "es-MX")
                putExtra(RecognizerIntent.EXTRA_PROMPT, call.argument<String>("prompt") ?: "Te escucho")
                putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
            }
            usandoBt = microBluetooth()
            // Darle un momento al audífono para abrir su micrófono antes de empezar a escuchar.
            Handler(Looper.getMainLooper()).postDelayed({
                try {
                    startActivityForResult(i, REQ_VOZ)
                } catch (e: ActivityNotFoundException) {
                    soltarBluetooth()
                    pendiente?.error("sin_servicio", "No hay reconocimiento de voz en este teléfono", null)
                    pendiente = null
                }
            }, if (usandoBt) 900L else 0L)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQ_VOZ) return
        soltarBluetooth()
        val r = pendiente ?: return
        pendiente = null
        val texto = if (resultCode == Activity.RESULT_OK)
            data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull() else null
        r.success(texto)
    }

    override fun onDestroy() {
        soltarBluetooth()
        super.onDestroy()
    }

    companion object { const val REQ_VOZ = 7341 }
}
