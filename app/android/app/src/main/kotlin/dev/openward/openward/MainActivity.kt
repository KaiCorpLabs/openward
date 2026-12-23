package dev.openward.openward

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.os.Bundle
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.system.Os
import android.util.Log
import androidx.activity.result.contract.ActivityResultContracts
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

/**
 * A FragmentActivity, for BiometricPrompt (VaultKeystore). It also speaks
 * the two channels the desktop runners speak: `openward/security` (lock
 * the vault when the screen turns off, as on a system lock) and
 * `openward/sessions` (keep what goes on alive in the background).
 */
class MainActivity : FlutterFragmentActivity() {
    private var security: MethodChannel? = null
    private var securityReady = false
    private var suspendPending = false

    /// A file being saved through the document picker, and who waits.
    private var exporting: Pair<File, MethodChannel.Result>? = null

    /// Copies what is saved: a dump, or a place in the cloud, takes a while
    /// and would freeze the window.
    private val copies = Executors.newSingleThreadExecutor()
    private val createDocument =
        registerForActivityResult(ActivityResultContracts.CreateDocument("*/*")) { uri: Uri? ->
            val waiting = exporting
            exporting = null
            when {
                uri == null -> waiting?.second?.success(false)
                // Android ended the activity behind the picker, and who
                // asked with it: the new document would stay empty.
                waiting == null -> copies.execute { if (isEmpty(uri)) forget(uri) }
                else -> copies.execute { export(waiting.first, uri, waiting.second) }
            }
        }

    private fun export(file: File, uri: Uri, result: MethodChannel.Result) {
        var begun = false
        val error = try {
            file.inputStream().use { from ->
                val out = contentResolver.openOutputStream(uri, "wt")
                    ?: throw IOException("No output stream")
                begun = true
                out.use { from.copyTo(it) }
            }
            null
        } catch (e: Exception) {
            if (begun || isEmpty(uri)) forget(uri)
            e
        }
        runOnUiThread {
            if (error == null) result.success(true) else result.error("export", error.message, null)
        }
    }

    /// The picker also gives a document that was there, to be replaced:
    /// while nothing is written in it, it is still the user's. Not known
    /// is not empty.
    private fun isEmpty(uri: Uri): Boolean = try {
        contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)
            ?.use { it.moveToFirst() && !it.isNull(0) && it.getLong(0) == 0L } ?: false
    } catch (_: Exception) {
        false
    }

    /// A document that has nothing, or half of it.
    private fun forget(uri: Uri) {
        try {
            DocumentsContract.deleteDocument(contentResolver, uri)
        } catch (e: Exception) {
            // Where it is does not let the app delete.
            Log.w("OpenWard", "half-saved document left", e)
        }
    }

    private val screenOff = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action != Intent.ACTION_SCREEN_OFF) return
            suspendPending = true
            if (securityReady) security?.invokeMethod("suspend", null)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // An app has no HOME or writable TMPDIR of its own: the core's
        // ~/.ssh, known_hosts and temporary files go in the app's folders.
        Os.setenv("HOME", filesDir.absolutePath, true)
        Os.setenv("TMPDIR", cacheDir.absolutePath, true)
        // The core, before Flutter opens it: JNI_OnLoad hands the Java VM
        // to it, for VaultKeystore.
        System.loadLibrary("openward_ffi")
        VaultKeystore.attach(this)
        super.onCreate(savedInstanceState)
        registerReceiver(screenOff, IntentFilter(Intent.ACTION_SCREEN_OFF))
    }

    override fun onResume() {
        super.onResume()
        VaultKeystore.attach(this)
        SessionService.resume(this)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val channel = MethodChannel(messenger, "openward/security")
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "ready" -> {
                    securityReady = true
                    if (suspendPending) channel.invokeMethod("suspend", null)
                    result.success(null)
                }
                "privacyReady" -> {
                    suspendPending = false
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        security = channel
        // "Save as": the system's document picker, then a copy there.
        MethodChannel(messenger, "openward/files").setMethodCallHandler { call, result ->
            val path = call.argument<String>("path")
            val name = call.argument<String>("name")
            if (call.method != "export" || path == null || name == null) {
                return@setMethodCallHandler result.notImplemented()
            }
            if (exporting != null) return@setMethodCallHandler result.success(false)
            exporting = Pair(File(path), result)
            createDocument.launch(name)
        }
        MethodChannel(messenger, "openward/sessions").setMethodCallHandler { call, result ->
            when (call.method) {
                "count" -> {
                    SessionService.update(
                        this, call.argument<Int>("count") ?: 0, call.argument<String>("text") ?: "",
                    )
                    result.success(null)
                }
                // Back on the window, with something going on: as the home
                // button. By itself, up to Android 11, it ends the activity.
                "background" -> {
                    moveTaskToBack(true)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        unregisterReceiver(screenOff)
        if (isFinishing) SessionService.update(this, 0, "")
        copies.shutdown()
        super.onDestroy()
    }
}
