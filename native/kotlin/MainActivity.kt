package com.adonis.mis_pendientes

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.speech.RecognizerIntent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** Actividad principal + dictado por voz con el reconocedor del sistema (ventanita de Google). */
class MainActivity : FlutterActivity() {
    private var pendiente: MethodChannel.Result? = null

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
            try {
                startActivityForResult(i, REQ_VOZ)
            } catch (e: ActivityNotFoundException) {
                pendiente = null
                result.error("sin_servicio", "No hay reconocimiento de voz en este teléfono", null)
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQ_VOZ) return
        val r = pendiente ?: return
        pendiente = null
        val texto = if (resultCode == Activity.RESULT_OK)
            data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull() else null
        r.success(texto)
    }

    companion object { const val REQ_VOZ = 7341 }
}
