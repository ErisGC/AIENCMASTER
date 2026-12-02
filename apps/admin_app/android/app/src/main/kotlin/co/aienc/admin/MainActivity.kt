package co.aienc.admin

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.Bundle
import android.os.PersistableBundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * FlutterFragmentActivity (y no FlutterActivity) es un REQUISITO de local_auth:
 * el diálogo biométrico de Android (BiometricPrompt) necesita un
 * FragmentActivity para poder mostrarse. Con FlutterActivity la huella falla.
 *
 * Protección de pantalla:
 *  - La ventana nace con FLAG_SECURE (sin capturas, grabación ni vista previa
 *    en Recientes) desde antes del primer cuadro. Dart (PantallaSegura) la
 *    afloja solo en las pantallas del modo hermano sin datos privados.
 *  - En Android 13+ la tarjeta de Recientes nunca muestra el contenido.
 */
class MainActivity : FlutterFragmentActivity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        if (Build.VERSION.SDK_INT >= 33) {
            setRecentsScreenshotEnabled(false)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CANAL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "segura" -> {
                        // Ante cualquier duda, protegida.
                        val segura = call.arguments as? Boolean ?: true
                        if (segura) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        }
                        result.success(null)
                    }
                    "copiarSensible" -> {
                        copiarSensible(call.arguments as? String ?: "")
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * Copia un secreto marcado como sensible: Android 13+ no lo enseña en la
     * vista previa al copiar y los teclados no lo guardan en su historial.
     */
    private fun copiarSensible(texto: String) {
        val portapapeles = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        val clip = ClipData.newPlainText("AIENC", texto)
        val extras = PersistableBundle()
        if (Build.VERSION.SDK_INT >= 33) {
            extras.putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true)
        } else {
            extras.putBoolean("android.content.extra.IS_SENSITIVE", true)
        }
        clip.description.extras = extras
        portapapeles.setPrimaryClip(clip)
    }

    companion object {
        private const val CANAL = "co.aienc.admin/pantalla"
    }
}
