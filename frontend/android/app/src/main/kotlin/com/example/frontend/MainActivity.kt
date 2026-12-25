package com.example.frontend

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.os.Build
import android.provider.MediaStore
import android.provider.OpenableColumns
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File

class MainActivity : FlutterActivity() {
    private var pendingPermission: MethodChannel.Result? = null
    private var pendingPick: MethodChannel.Result? = null
    private var pendingSave: Pair<MethodChannel.Result, ByteArray>? = null
    private var smsReceiver: BroadcastReceiver? = null
    private val photo by lazy { File(cacheDir, "bill/photo.jpg") }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "spendscape/native")
        alive = true
        photo.delete() // one left by a camera that never came back
        // A new SMS while the app runs (in front or behind GPay): tell Dart, which reads the inbox and adds the payment.
        // With the app closed, SmsReceiver hears it instead.
        smsReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) = channel.invokeMethod("smsReceived", null)
        }.also {
            ContextCompat.registerReceiver(this, it, IntentFilter("android.provider.Telephony.SMS_RECEIVED"), ContextCompat.RECEIVER_EXPORTED)
        }
        // Allowed READ_SMS before RECEIVE_SMS existed here: same permission group, so Android grants this without asking.
        if (canReadSms() && !granted(Manifest.permission.RECEIVE_SMS)) {
            ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.RECEIVE_SMS), RECEIVE_REQUEST_CODE)
        }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "hasPermission" -> result.success(canReadSms())
                "requestPermission" -> when {
                    canReadSms() -> result.success(true)
                    pendingPermission != null -> result.success(false)
                    else -> {
                        pendingPermission = result
                        ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.READ_SMS, Manifest.permission.RECEIVE_SMS), SMS_REQUEST_CODE)
                    }
                }
                "readInbox" -> readInbox(call, result) { SmsJob.waitForIt() }
                // A photo or PDF for the AI chat to read: {name, mime, bytes}, or null if the user backs out.
                "pickFile" -> if (pendingPick != null) result.success(null) else {
                    pendingPick = result
                    startActivityForResult(Intent(Intent.ACTION_GET_CONTENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                        putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/*", "application/pdf"))
                    }, PICK_REQUEST_CODE)
                }
                // A bill, photographed now: same answer as pickFile. The camera app takes it, so no camera permission is
                // needed; it goes to the app's own cache, never the gallery, and is deleted once read.
                "takePhoto" -> if (pendingPick != null) result.success(null) else {
                    pendingPick = result
                    photo.parentFile!!.mkdirs()
                    try {
                        startActivityForResult(Intent(MediaStore.ACTION_IMAGE_CAPTURE).apply {
                            putExtra(MediaStore.EXTRA_OUTPUT,
                                FileProvider.getUriForFile(this@MainActivity, "$packageName.photos", photo))
                            addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }, PHOTO_REQUEST_CODE)
                    } catch (e: ActivityNotFoundException) {
                        pendingPick = null
                        result.error("NO_CAMERA", e.message, null)
                    }
                }
                // An export (a CSV) to save where the user picks (Downloads, Drive...): {name, mime, bytes} -> true,
                // or false if they back out. The system's "Save to" screen, so no storage permission is needed.
                "saveFile" -> if (pendingSave != null) result.success(false) else {
                    pendingSave = result to (call.argument<ByteArray>("bytes") ?: ByteArray(0))
                    startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = call.argument<String>("mime") ?: "application/octet-stream"
                        putExtra(Intent.EXTRA_TITLE, call.argument<String>("name"))
                    }, SAVE_REQUEST_CODE)
                }
                // Infinix, Tecno and itel phones don't start a closed app for its reminders or an SMS until it's switched
                // on in their "App Launch" list, and don't tell the app. "hasAutoStart": is this such a phone?
                "hasAutoStart" -> result.success(packageManager.resolveActivity(Intent(AUTO_START), 0) != null)
                "openAutoStart" -> {
                    startActivity(Intent(AUTO_START))
                    result.success(null)
                }
                // The app wrote new values for the home-screen widgets: redraw them.
                "updateWidgets" -> {
                    SpendscapeWidget.refreshAll(this)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun granted(permission: String) =
        ContextCompat.checkSelfPermission(this, permission) == PackageManager.PERMISSION_GRANTED

    override fun onDestroy() {
        alive = false
        smsReceiver?.let { unregisterReceiver(it) }
        smsReceiver = null
        super.onDestroy()
    }

    @Deprecated("FlutterActivity has no ActivityResult API; this is the plain way")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == SAVE_REQUEST_CODE) return saved(resultCode, data)
        if (requestCode == PHOTO_REQUEST_CODE) return photographed(resultCode)
        if (requestCode != PICK_REQUEST_CODE) return
        val result = pendingPick ?: return
        pendingPick = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) return result.success(null)
        Thread {
            try {
                var name = "file"
                var size = -1L
                contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { c ->
                    if (c.moveToFirst()) {
                        name = c.getString(0) ?: name
                        if (!c.isNull(1)) size = c.getLong(1)
                    }
                }
                if (size > MAX_FILE_BYTES) {
                    runOnUiThread { result.error("TOO_BIG", "Over 10 MB", null) }
                    return@Thread
                }
                val bytes = contentResolver.openInputStream(uri)!!.use { it.readBytes() }
                val mime = contentResolver.getType(uri) ?: "application/octet-stream"
                runOnUiThread {
                    if (bytes.size > MAX_FILE_BYTES) result.error("TOO_BIG", "Over 10 MB", null)
                    else result.success(mapOf("name" to name, "mime" to mime, "bytes" to bytes))
                }
            } catch (e: Exception) {
                runOnUiThread { result.error("READ_FAILED", e.message, null) }
            }
        }.start()
    }

    private fun photographed(resultCode: Int) {
        val result = pendingPick
        pendingPick = null
        Thread {
            try {
                val bytes = if (resultCode == RESULT_OK && photo.length() > 0) shrunk(photo) else null
                runOnUiThread { result?.success(bytes?.let { mapOf("name" to "Photo", "mime" to "image/jpeg", "bytes" to it) }) }
            } catch (e: Exception) {
                runOnUiThread { result?.error("READ_FAILED", e.message, null) }
            } finally {
                photo.delete()
            }
        }.start()
    }

    /** At most ~2000 px on the long side: plenty to read a bill, and quick to send. Turned upright by ImageDecoder. */
    private fun shrunk(file: File): ByteArray {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return file.readBytes()
        val bitmap = ImageDecoder.decodeBitmap(ImageDecoder.createSource(file)) { decoder, info, _ ->
            val by = 2000f / maxOf(info.size.width, info.size.height)
            if (by < 1) decoder.setTargetSize((info.size.width * by).toInt(), (info.size.height * by).toInt())
        }
        return ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.JPEG, 85, it) }.toByteArray()
    }

    private fun saved(resultCode: Int, data: Intent?) {
        val (result, bytes) = pendingSave ?: return
        pendingSave = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) return result.success(false)
        Thread {
            try {
                contentResolver.openOutputStream(uri)!!.use { it.write(bytes) }
                runOnUiThread { result.success(true) }
            } catch (e: Exception) {
                runOnUiThread { result.error("WRITE_FAILED", e.message, null) }
            }
        }.start()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != SMS_REQUEST_CODE) return
        pendingPermission?.success(grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED)
        pendingPermission = null
    }

    companion object {
        /** The app is open, in front or behind another one. */
        var alive = false
            private set

        private const val AUTO_START = "com.cyin.himgr.applicationmanager.view.activities.AUTO_START_ACTIVITY"
        private const val SMS_REQUEST_CODE = 4242
        private const val PICK_REQUEST_CODE = 4243
        private const val RECEIVE_REQUEST_CODE = 4244
        private const val SAVE_REQUEST_CODE = 4245
        private const val PHOTO_REQUEST_CODE = 4247 // 4246 is SmsJob's
        private const val MAX_FILE_BYTES = 10L * 1024 * 1024 // the server takes ~10 MB of base64-encoded file
    }
}
