package com.example.frontend

import android.Manifest
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.Telephony
import androidx.core.content.ContextCompat
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * An SMS with the app closed: plans the import of its payment. With the app open, MainActivity hears the SMS too and
 * imports it itself.
 */
class SmsReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION || MainActivity.alive) return
        val text = Telephony.Sms.Intents.getMessagesFromIntent(intent).orEmpty().joinToString("") { it?.messageBody ?: "" }
        // no amount in it (an OTP, a chat): nothing to add, so nothing is started. sms_parser.dart decides the rest.
        if (AMOUNT.containsMatchIn(text)) SmsJob.plan(context)
    }

    private companion object {
        val AMOUNT = Regex("(rs\\.?|inr|₹)\\s*[0-9]|(debited|credited)\\s+(by|with|for)\\s+[0-9]", RegexOption.IGNORE_CASE)
    }
}

/**
 * Runs smsBackground() in main.dart, the app's own import without a screen. A job and not the receiver itself, since a
 * receiver gets seconds and the server may take a minute to wake.
 */
// ponytail: offline or a failed save isn't retried here; the SMS stays pending for the next one, or the next open.
class SmsJob : JobService() {
    private var engine: FlutterEngine? = null

    override fun onStartJob(params: JobParameters): Boolean {
        if (MainActivity.alive) return false // opened meanwhile
        running = CountDownLatch(1)
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(applicationContext)
        loader.ensureInitializationComplete(applicationContext, null)
        engine = FlutterEngine(applicationContext).also {
            MethodChannel(it.dartExecutor.binaryMessenger, "spendscape/native").setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasPermission" -> result.success(canReadSms())
                    "readInbox" -> readInbox(call, result)
                    "updateWidgets" -> {
                        SpendscapeWidget.refreshAll(this)
                        result.success(null)
                    }
                    "importDone" -> {
                        result.success(null)
                        Handler(Looper.getMainLooper()).post { // not from inside the engine's own call
                            end()
                            jobFinished(params, false)
                            if (again) plan(this)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
            it.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "smsBackground"))
        }
        return true
    }

    /** Android wants the time back, or the internet went: try again later. */
    override fun onStopJob(params: JobParameters): Boolean {
        end()
        return true
    }

    private fun end() {
        engine?.destroy()
        engine = null
        running?.countDown()
        running = null
    }

    companion object {
        private const val JOB_ID = 4246

        /** Set while an import runs with the app closed. */
        @Volatile private var running: CountDownLatch? = null
        private var again = false // another SMS came during it

        fun plan(context: Context) {
            again = running != null // planning the same job again would stop it halfway
            if (again) return
            context.getSystemService(JobScheduler::class.java).schedule(
                JobInfo.Builder(JOB_ID, ComponentName(context, SmsJob::class.java))
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setMinimumLatency(5000) // the SMS app writes it to the inbox a moment after it arrives
                    .build()
            )
        }

        /** The app was opened during an import: wait for it, so the two don't add the same payment. Not on the main thread. */
        fun waitForIt() {
            running?.await(3, TimeUnit.MINUTES)
        }
    }
}

internal fun Context.canReadSms() =
    ContextCompat.checkSelfPermission(this, Manifest.permission.READ_SMS) == PackageManager.PERMISSION_GRANTED

/** Answers a "readInbox" call from Dart, after [first], off the main thread. */
internal fun Context.readInbox(call: MethodCall, result: MethodChannel.Result, first: () -> Unit = {}) {
    if (!canReadSms()) return result.error("PERMISSION_DENIED", "READ_SMS permission not granted", null)
    // Dart ints arrive as Integer or Long depending on size.
    val since = call.argument<Number>("sinceMillis")?.toLong() ?: 0L
    val limit = call.argument<Number>("limit")?.toInt() ?: 300
    val main = Handler(Looper.getMainLooper())
    Thread {
        try {
            first()
            val rows = queryInbox(since, limit)
            main.post { result.success(rows) }
        } catch (e: Exception) {
            main.post { result.error("READ_FAILED", e.message, null) }
        }
    }.start()
}

// ponytail: limit enforced by stopping the cursor walk; "LIMIT" in sortOrder isn't portable across SMS providers.
private fun Context.queryInbox(sinceMillis: Long, limit: Int): List<Map<String, Any>> {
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
