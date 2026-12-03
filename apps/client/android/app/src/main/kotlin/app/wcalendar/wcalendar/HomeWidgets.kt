package app.wcalendar.wcalendar

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Build
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Data of the home screen widgets. The Flutter app renders events into plain
 * rows (lib/features/home_widgets/home_widgets.dart) and sends them over the
 * `wcalendar/widgets` channel; the widgets only lay them out.
 */
object HomeWidgets {
    private const val PREFS = "wcalendar_widgets"
    private const val KEY = "json"
    const val ACTION_OPEN_DATE = "app.wcalendar.wcalendar.OPEN_DATE"
    const val EXTRA_DATE = "date"

    fun save(context: Context, json: String) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY, json).apply()
        refreshAll(context)
    }

    fun load(context: Context): JSONObject? = try {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null)?.let { JSONObject(it) }
    } catch (e: org.json.JSONException) {
        null
    }

    fun today(): String = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date())

    fun refreshAll(context: Context) {
        val manager = AppWidgetManager.getInstance(context)
        val agenda = manager.getAppWidgetIds(ComponentName(context, AgendaWidgetProvider::class.java))
        if (agenda.isNotEmpty()) {
            AgendaWidgetProvider.render(context, manager, agenda)
            @Suppress("DEPRECATION")
            manager.notifyAppWidgetViewDataChanged(agenda, R.id.agenda_list)
        }
        val month = manager.getAppWidgetIds(ComponentName(context, MonthWidgetProvider::class.java))
        if (month.isNotEmpty()) MonthWidgetProvider.render(context, manager, month)
    }

    /** Opens the app on [date] (yyyy-MM-dd), or just opens it when null. */
    fun openIntent(context: Context, date: String?, requestCode: Int): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            action = ACTION_OPEN_DATE
            if (date != null) putExtra(EXTRA_DATE, date)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        return PendingIntent.getActivity(context, requestCode, intent, immutable())
    }

    fun immutable(): Int =
        PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)

    fun mutable(): Int =
        PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)

    fun color(hex: String?, fallback: Int): Int = try {
        if (hex == null) fallback else Color.parseColor(hex)
    } catch (e: IllegalArgumentException) {
        fallback
    }
}

/** "Ближайшие события": the next two weeks of events. */
class AgendaWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        render(context, manager, ids)
        @Suppress("DEPRECATION")
        manager.notifyAppWidgetViewDataChanged(ids, R.id.agenda_list)
    }

    companion object {
        fun render(context: Context, manager: AppWidgetManager, ids: IntArray) {
            for (id in ids) {
                val views = RemoteViews(context.packageName, R.layout.widget_agenda)
                val service = Intent(context, AgendaWidgetService::class.java).apply {
                    putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
                    data = android.net.Uri.parse(toUri(Intent.URI_INTENT_SCHEME))
                }
                @Suppress("DEPRECATION")
                views.setRemoteAdapter(R.id.agenda_list, service)
                views.setEmptyView(R.id.agenda_list, R.id.agenda_empty)
                views.setOnClickPendingIntent(R.id.agenda_header, HomeWidgets.openIntent(context, HomeWidgets.today(), 1))
                views.setOnClickPendingIntent(R.id.agenda_empty, HomeWidgets.openIntent(context, null, 2))
                val template = Intent(context, MainActivity::class.java).apply {
                    action = HomeWidgets.ACTION_OPEN_DATE
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                }
                views.setPendingIntentTemplate(
                    R.id.agenda_list,
                    PendingIntent.getActivity(context, 3, template, HomeWidgets.mutable()),
                )
                manager.updateAppWidget(id, views)
            }
        }
    }
}

class AgendaWidgetService : RemoteViewsService() {
    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory = AgendaFactory(applicationContext)
}

private class AgendaFactory(private val context: Context) : RemoteViewsService.RemoteViewsFactory {
    private var rows: List<JSONObject> = emptyList()

    override fun onCreate() = Unit

    override fun onDataSetChanged() {
        val today = HomeWidgets.today()
        val items: JSONArray = HomeWidgets.load(context)?.optJSONArray("agenda") ?: JSONArray()
        rows = (0 until items.length()).map { items.getJSONObject(it) }.filter { it.optString("date") >= today }
    }

    override fun onDestroy() {
        rows = emptyList()
    }

    override fun getCount(): Int = rows.size

    override fun getViewAt(position: Int): RemoteViews {
        val row = rows.getOrNull(position) ?: return RemoteViews(context.packageName, R.layout.widget_agenda_day)
        val views = if (row.optString("type") == "day") {
            RemoteViews(context.packageName, R.layout.widget_agenda_day).apply {
                setTextViewText(R.id.day_text, row.optString("text"))
            }
        } else {
            RemoteViews(context.packageName, R.layout.widget_agenda_event).apply {
                setTextViewText(R.id.event_time, row.optString("time"))
                setTextViewText(R.id.event_title, row.optString("title"))
                setInt(R.id.event_color, "setBackgroundColor", HomeWidgets.color(row.optString("color"), Color.GRAY))
            }
        }
        val root = if (row.optString("type") == "day") R.id.day_text else R.id.event_root
        views.setOnClickFillInIntent(root, Intent().putExtra(HomeWidgets.EXTRA_DATE, row.optString("date")))
        return views
    }

    override fun getLoadingView(): RemoteViews? = null

    override fun getViewTypeCount(): Int = 2

    override fun getItemId(position: Int): Long = position.toLong()

    override fun hasStableIds(): Boolean = false
}

/** The current month with a dot on days that have events. */
class MonthWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = render(context, manager, ids)

    companion object {
        fun render(context: Context, manager: AppWidgetManager, ids: IntArray) {
            val data = HomeWidgets.load(context)
            val today = HomeWidgets.today()
            for (id in ids) {
                val views = RemoteViews(context.packageName, R.layout.widget_month)
                views.setTextViewText(R.id.month_title, data?.optString("monthTitle") ?: "WCalendar")
                views.setOnClickPendingIntent(R.id.month_title, HomeWidgets.openIntent(context, null, 10))
                views.removeAllViews(R.id.month_weekdays)
                views.removeAllViews(R.id.month_grid)
                val weekdays = data?.optJSONArray("weekdays") ?: JSONArray()
                for (i in 0 until weekdays.length()) {
                    val label = RemoteViews(context.packageName, R.layout.widget_month_weekday)
                    label.setTextViewText(R.id.weekday_text, weekdays.optString(i))
                    views.addView(R.id.month_weekdays, label)
                }
                val cells = data?.optJSONArray("cells") ?: JSONArray()
                for (week in 0 until cells.length() / 7) {
                    val row = RemoteViews(context.packageName, R.layout.widget_month_row)
                    for (day in 0 until 7) {
                        val index = week * 7 + day
                        val c = cells.getJSONObject(index)
                        val date = c.optString("date")
                        val layout = when {
                            date == today -> R.layout.widget_month_cell_today
                            c.optBoolean("inMonth") -> R.layout.widget_month_cell
                            else -> R.layout.widget_month_cell_other
                        }
                        val cell = RemoteViews(context.packageName, layout)
                        cell.setTextViewText(R.id.cell_day, c.optInt("day").toString())
                        cell.setTextViewText(R.id.cell_dot, if (c.optInt("count") > 0) "•" else " ")
                        cell.setOnClickPendingIntent(R.id.cell_root, HomeWidgets.openIntent(context, date, 100 + index))
                        row.addView(R.id.month_row, cell)
                    }
                    views.addView(R.id.month_grid, row)
                }
                manager.updateAppWidget(id, views)
            }
        }
    }
}
