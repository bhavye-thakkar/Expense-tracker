package com.example.frontend

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews
import org.json.JSONObject
import java.util.Calendar

/**
 * Home-screen widgets. The app writes each one's values as JSON into its SharedPreferences (home_widgets.dart);
 * these only lay them out, so they keep the last values with the app closed. Tapping one opens the app.
 */
abstract class SpendscapeWidget(private val layout: Int, private val key: String) : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        // shared_preferences keeps the app's values here, each key with a "flutter." prefix
        val json = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .getString("flutter.$key", null)
        val data = json?.let { runCatching { JSONObject(it) }.getOrNull() }
        val open = PendingIntent.getActivity(
            context, 0,
            Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        for (id in ids) {
            val views = RemoteViews(context.packageName, layout)
            fill(views, data)
            views.setOnClickPendingIntent(R.id.widget_root, open)
            manager.updateAppWidget(id, views)
        }
    }

    /** Lays out [d]; null until the app has written its values once. */
    abstract fun fill(v: RemoteViews, d: JSONObject?)

    companion object {
        private val all = listOf(SpendWidget::class.java, NextPaymentWidget::class.java, FuelWidget::class.java)

        /** Redraws every placed widget, after the app wrote new values. */
        fun refreshAll(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            for (cls in all) {
                val ids = manager.getAppWidgetIds(ComponentName(context, cls))
                if (ids.isEmpty()) continue
                context.sendBroadcast(
                    Intent(context, cls).setAction(AppWidgetManager.ACTION_APPWIDGET_UPDATE)
                        .putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids)
                )
            }
        }
    }
}

/** Spent this month, today, and against the same days of last month. */
class SpendWidget : SpendscapeWidget(R.layout.widget_spend, "widget_spend") {
    override fun fill(v: RemoteViews, d: JSONObject?) {
        v.setTextViewText(R.id.spend_month, d?.optString("month") ?: "—")
        v.setTextViewText(R.id.spend_today, if (d == null) "Open Spendscape once" else "Today ${d.optString("today")}")
        v.setTextViewText(R.id.spend_vs, d?.optString("vs") ?: "")
    }
}

/** The next scheduled payment and how soon it is due, counted on the phone so it stays right between updates. */
class NextPaymentWidget : SpendscapeWidget(R.layout.widget_next, "widget_next") {
    override fun fill(v: RemoteViews, d: JSONObject?) {
        if (d == null) {
            v.setTextViewText(R.id.next_when, "None set")
            v.setTextViewText(R.id.next_what, "Schedule rent, EMIs or Netflix in the app")
            return
        }
        val today = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        val days = Math.round((d.optLong("due") - today) / 86_400_000.0)
        v.setTextViewText(R.id.next_when, when {
            days < 0 -> "Due now"
            days == 0L -> "Today"
            days == 1L -> "Tomorrow"
            else -> "In $days days"
        })
        v.setTextViewText(R.id.next_what, "${d.optString("name")} · ${d.optString("amount")}")
    }
}

/** Today's petrol, diesel and CNG prices in the city picked in the app, with the day they are for. */
class FuelWidget : SpendscapeWidget(R.layout.widget_fuel, "widget_fuel") {
    override fun fill(v: RemoteViews, d: JSONObject?) {
        v.setTextViewText(R.id.fuel_city, if (d == null) "Fuel today" else "Fuel · ${d.optString("city")}")
        v.setTextViewText(R.id.fuel_petrol, d?.optString("petrol") ?: "—")
        v.setTextViewText(R.id.fuel_diesel, d?.optString("diesel") ?: "—")
        v.setTextViewText(R.id.fuel_cng, d?.optString("cng") ?: "—")
        v.setTextViewText(R.id.fuel_date, d?.optString("date") ?: "Open the Cards tab once")
    }
}
