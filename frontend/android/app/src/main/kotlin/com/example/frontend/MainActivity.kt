package com.example.frontend

import android.Manifest
import android.content.pm.PackageManager
import android.net.Uri
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pendingPermission: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "spendscape/sms").setMethodCallHandler { call, result ->
            when (call.method) {
                "hasPermission" -> result.success(hasSmsPermission())
                "requestPermission" -> when {
                    hasSmsPermission() -> result.success(true)
                    pendingPermission != null -> result.success(false)
                    else -> {
                        pendingPermission = result
                        ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.READ_SMS), SMS_REQUEST_CODE)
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
                else -> result.notImplemented()
            }
        }
    }

    private fun hasSmsPermission() =
        ContextCompat.checkSelfPermission(this, Manifest.permission.READ_SMS) == PackageManager.PERMISSION_GRANTED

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

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != SMS_REQUEST_CODE) return
        pendingPermission?.success(grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED)
        pendingPermission = null
    }

    companion object {
        private const val SMS_REQUEST_CODE = 4242
    }
}
