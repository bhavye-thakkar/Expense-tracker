package com.example.frontend

import android.Manifest
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.OpenableColumns
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pendingPermission: MethodChannel.Result? = null
    private var pendingPick: MethodChannel.Result? = null
    private var pendingSave: Pair<MethodChannel.Result, ByteArray>? = null
    private var smsReceiver: BroadcastReceiver? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "spendscape/native")
        // A new SMS while the app runs (in front or behind GPay): tell Dart, which reads the inbox and adds the payment.
        // ponytail: only while the process lives; a closed app catches up on its next open.
        smsReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) = channel.invokeMethod("smsReceived", null)
        }.also {
            ContextCompat.registerReceiver(this, it, IntentFilter("android.provider.Telephony.SMS_RECEIVED"), ContextCompat.RECEIVER_EXPORTED)
        }
        // Allowed READ_SMS before RECEIVE_SMS existed here: same permission group, so Android grants this without asking.
        if (hasSmsPermission() && !granted(Manifest.permission.RECEIVE_SMS)) {
            ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.RECEIVE_SMS), RECEIVE_REQUEST_CODE)
        }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "hasPermission" -> result.success(hasSmsPermission())
                "requestPermission" -> when {
                    hasSmsPermission() -> result.success(true)
                    pendingPermission != null -> result.success(false)
                    else -> {
                        pendingPermission = result
                        ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.READ_SMS, Manifest.permission.RECEIVE_SMS), SMS_REQUEST_CODE)
                    }
                }
                "readInbox" -> {
                    if (!hasSmsPermission()) {
                        result.error("PERMISSION_DENIED", "READ_SMS permission not granted", null)
                    } else {
                        // Dart ints arrive as Integer or Long depending on size.
                        val since = call.argument<Number>("sinceMillis")?.toLong() ?: 0L
                        val limit = call.argument<Number>("limit")?.toInt() ?: 300
                        Thread {
                            try {
                                val rows = queryInbox(since, limit)
                                runOnUiThread { result.success(rows) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("READ_FAILED", e.message, null) }
                            }
                        }.start()
                    }
                }
                // A photo or PDF for the AI chat to read: {name, mime, bytes}, or null if the user backs out.
                "pickFile" -> if (pendingPick != null) result.success(null) else {
                    pendingPick = result
                    startActivityForResult(Intent(Intent.ACTION_GET_CONTENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                        putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/*", "application/pdf"))
                    }, PICK_REQUEST_CODE)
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

    private fun hasSmsPermission() = granted(Manifest.permission.READ_SMS)

    override fun onDestroy() {
        smsReceiver?.let { unregisterReceiver(it) }
        smsReceiver = null
        super.onDestroy()
    }

    // ponytail: limit enforced by stopping the cursor walk; "LIMIT" in sortOrder isn't portable across SMS providers.
    private fun queryInbox(sinceMillis: Long, limit: Int): List<Map<String, Any>> {
        val rows = ArrayList<Map<String, Any>>()
        contentResolver.query(
            Uri.parse("content://sms/inbox"),
            arrayOf("_id", "address", "body", "date"),
            "date > ?",
            arrayOf(sinceMillis.toString()),
            "date DESC"
        )?.use { c ->
            val id = c.getColumnIndexOrThrow("_id")
            val address = c.getColumnIndexOrThrow("address")
            val body = c.getColumnIndexOrThrow("body")
            val date = c.getColumnIndexOrThrow("date")
            while (rows.size < limit && c.moveToNext()) {
                rows.add(
                    mapOf(
                        "id" to c.getLong(id).toString(),
                        "address" to (c.getString(address) ?: ""),
                        "body" to (c.getString(body) ?: ""),
                        "date" to c.getLong(date)
                    )
                )
            }
        }
        return rows
    }

    @Deprecated("FlutterActivity has no ActivityResult API; this is the plain way")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == SAVE_REQUEST_CODE) return saved(resultCode, data)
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
        private const val SMS_REQUEST_CODE = 4242
        private const val PICK_REQUEST_CODE = 4243
        private const val RECEIVE_REQUEST_CODE = 4244
        private const val SAVE_REQUEST_CODE = 4245
        private const val MAX_FILE_BYTES = 10L * 1024 * 1024 // the server takes ~10 MB of base64-encoded file
    }
}
