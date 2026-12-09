package com.adonis.mis_pendientes

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.net.Uri
import android.os.Build
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetBackgroundReceiver
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetPlugin
import es.antonborri.home_widget.HomeWidgetProvider
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

/** Widget "Hoy": lista de pendientes con casillas, como el checklist de Samsung. */
class TodayWidget : HomeWidgetProvider() {

  override fun onUpdate(
      context: Context,
      appWidgetManager: AppWidgetManager,
      appWidgetIds: IntArray,
      widgetData: SharedPreferences,
  ) {
    val space = widgetData.getString("widget_space", "w") ?: "w"
    val day = shownDay(widgetData)
    val off = diffDays(today(), day)
    val items = itemsFor(widgetData, space, day)
    var open = 0
    for (i in 0 until items.length()) if (!items.getJSONObject(i).optBoolean("d")) open++
    val stale = widgetData.getString("date", "") != today() || widgetData.getString("base", "") != baseDay()

    for (id in appWidgetIds) {
      val v = RemoteViews(context.packageName, R.layout.widget_today)
      v.setTextViewText(R.id.w_space, if (space == "w") "Trabajo" else "Personal")
      v.setInt(R.id.w_space, "setBackgroundResource",
          if (space == "w") R.drawable.widget_chip_work else R.drawable.widget_chip_pers)
      v.setTextViewText(R.id.w_title, dayLabel(off, day))
      val isBase = day == baseDay()
      v.setTextViewText(R.id.w_count,
          when {
            stale -> "actualizando…"
            open == 0 -> if (isBase) "todo al día" else if (items.length() > 0) "todo hecho" else "sin pendientes"
            open == 1 -> "1 pendiente"
            else -> "$open pendientes"
          })
      v.setTextViewText(R.id.w_empty, if (off == 0) "Nada pendiente hoy ✓" else if (isBase) "Nada pendiente ✓" else "Nada para este día")
      v.setOnClickPendingIntent(R.id.w_prev, WidgetActions.pending(context, WidgetActions.PREV, 4))
      v.setOnClickPendingIntent(R.id.w_next, WidgetActions.pending(context, WidgetActions.NEXT, 5))
      v.setTextColor(R.id.w_prev, if (off <= -MAX_BACK) 0x40FFFFFF else 0xFFFFFFFF.toInt())
      v.setTextColor(R.id.w_next, if (off >= MAX_FWD) 0x40FFFFFF else 0xFFFFFFFF.toInt())

      val openApp = HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java,
          Uri.parse("mispendientes://open?space=$space"))
      // Tocar el título: si estás viendo otro día, regresa a hoy; si no, abre la app.
      v.setOnClickPendingIntent(R.id.w_title,
          if (!isBase) WidgetActions.pending(context, WidgetActions.TODAY, 6) else openApp)
      v.setOnClickPendingIntent(R.id.w_count, openApp)
      v.setOnClickPendingIntent(R.id.w_empty, openApp)
      v.setOnClickPendingIntent(R.id.w_add, HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java,
          Uri.parse("mispendientes://add?space=$space")))
      v.setOnClickPendingIntent(R.id.w_space, WidgetActions.pending(context, WidgetActions.SPACE, 2))
      v.setOnClickPendingIntent(R.id.w_refresh, WidgetActions.pending(context, WidgetActions.REFRESH, 3))

      val svc = Intent(context, TodayWidgetService::class.java).apply {
        putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
        data = Uri.parse(toUri(Intent.URI_INTENT_SCHEME))
      }
      @Suppress("DEPRECATION")
      v.setRemoteAdapter(R.id.w_list, svc)
      v.setEmptyView(R.id.w_list, R.id.w_empty)
      var flags = PendingIntent.FLAG_UPDATE_CURRENT
      if (Build.VERSION.SDK_INT >= 31) flags = flags or PendingIntent.FLAG_MUTABLE
      // Filas: el circulito marca, el resto de la fila abre la app (vía WidgetClickActivity).
      val template = Intent(context, WidgetClickActivity::class.java)
      v.setPendingIntentTemplate(R.id.w_list, PendingIntent.getActivity(context, 1, template, flags))
      v.setOnClickPendingIntent(R.id.w_root, openApp)
      v.setViewVisibility(R.id.w_empty, if (items.length() == 0) View.VISIBLE else View.GONE)

      appWidgetManager.updateAppWidget(id, v)
    }
    @Suppress("DEPRECATION")
    appWidgetManager.notifyAppWidgetViewDataChanged(appWidgetIds, R.id.w_list)

    programarCambio(context)

    // Cambió el día o hace rato que no se sincroniza: pedir datos frescos.
    val synced = widgetData.getString("synced_at", "0")?.toLongOrNull() ?: 0L
    if (stale || System.currentTimeMillis() - synced > 30 * 60 * 1000L) {
      WidgetActions.requestRefresh(context)
    }
  }

  companion object {
    const val MAX_BACK = 14
    const val MAX_FWD = 30
    private val ymd get() = SimpleDateFormat("yyyy-MM-dd", Locale.US)

    fun today(): String = ymd.format(Date())

    const val HORA_CAMBIO = 20

    /** Día principal: hoy, o mañana después de las 8 pm. */
    fun baseDay(): String {
      val c = Calendar.getInstance()
      return if (c.get(Calendar.HOUR_OF_DAY) >= HORA_CAMBIO) addDays(today(), 1) else today()
    }

    /** Redibuja el widget a las 8 pm y a medianoche para que cambie de día solo. */
    fun programarCambio(context: Context) {
      try {
        val now = Calendar.getInstance()
        val next = Calendar.getInstance().apply {
          set(Calendar.SECOND, 5); set(Calendar.MILLISECOND, 0); set(Calendar.MINUTE, 0)
          if (now.get(Calendar.HOUR_OF_DAY) < HORA_CAMBIO) set(Calendar.HOUR_OF_DAY, HORA_CAMBIO)
          else { set(Calendar.HOUR_OF_DAY, 0); add(Calendar.DAY_OF_MONTH, 1) }
        }
        val mgr = AppWidgetManager.getInstance(context)
        val ids = mgr.getAppWidgetIds(ComponentName(context, TodayWidget::class.java))
        val i = Intent(context, TodayWidget::class.java).apply {
          action = AppWidgetManager.ACTION_APPWIDGET_UPDATE
          putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids)
        }
        var flags = PendingIntent.FLAG_UPDATE_CURRENT
        if (Build.VERSION.SDK_INT >= 23) flags = flags or PendingIntent.FLAG_IMMUTABLE
        val pi = PendingIntent.getBroadcast(context, 77, i, flags)
        val am = context.getSystemService(Context.ALARM_SERVICE) as android.app.AlarmManager
        am.set(android.app.AlarmManager.RTC, next.timeInMillis, pi)
      } catch (_: Exception) {}
    }

    fun addDays(d: String, n: Int): String {
      val c = Calendar.getInstance()
      c.time = ymd.parse(d) ?: Date()
      c.add(Calendar.DAY_OF_MONTH, n)
      return ymd.format(c.time)
    }

    fun diffDays(a: String, b: String): Int {
      val x = ymd.parse(a) ?: return 0
      val y = ymd.parse(b) ?: return 0
      return Math.round((y.time - x.time) / 86400000.0).toInt()
    }

    /** Día que se está viendo (por defecto, el día principal). */
    fun shownDay(prefs: SharedPreferences): String {
      val d = prefs.getString("widget_day", "") ?: ""
      if (d.isEmpty()) return baseDay()
      val off = diffDays(today(), d)
      return if (off < -MAX_BACK || off > MAX_FWD) baseDay() else d
    }

    fun dayLabel(off: Int, day: String): String = when (off) {
      0 -> "Hoy"
      -1 -> "Ayer"
      1 -> "Mañana"
      else -> {
        val d = ymd.parse(day) ?: Date()
        SimpleDateFormat("EEE d MMM", Locale("es", "MX")).format(d).replace(".", "")
            .replaceFirstChar { it.uppercase() }
      }
    }

    /** Pendientes del espacio para ese día: el día principal incluye lo que quedó sin hacer antes. */
    fun itemsFor(prefs: SharedPreferences, space: String, day: String): JSONArray = try {
      if (day == (prefs.getString("base", "") ?: "").ifEmpty { today() }) JSONArray(prefs.getString("json_$space", "[]"))
      else JSONObject(prefs.getString("days_$space", "{}") ?: "{}").optJSONArray(day) ?: JSONArray()
    } catch (e: Exception) { JSONArray() }

    fun redraw(context: Context) {
      val mgr = AppWidgetManager.getInstance(context)
      val ids = mgr.getAppWidgetIds(ComponentName(context, TodayWidget::class.java))
      if (ids.isEmpty()) return
      context.sendBroadcast(Intent(context, TodayWidget::class.java).apply {
        action = AppWidgetManager.ACTION_APPWIDGET_UPDATE
        putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids)
      })
    }
  }
}

/** Acciones del widget (no exportado: solo las dispara el propio widget). */
class WidgetActions : android.content.BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) {
    val prefs = HomeWidgetPlugin.getData(context)
    when (intent.action) {
      TOGGLE -> {
        val id = intent.getStringExtra("id") ?: return
        val done = intent.getBooleanExtra("done", true)
        // Se marca al instante en pantalla; luego Dart lo guarda en Supabase.
        fun mark(arr: JSONArray): Boolean {
          var hit = false
          for (i in 0 until arr.length()) {
            val o = arr.getJSONObject(i)
            if (o.optString("id") == id) { o.put("d", done); hit = true }
          }
          return hit
        }
        for (sp in listOf("w", "p")) {
          val key = "json_$sp"
          try {
            val arr = JSONArray(prefs.getString(key, "[]"))
            if (mark(arr)) prefs.edit().putString(key, arr.toString()).apply()
          } catch (_: Exception) {}
          val dkey = "days_$sp"
          try {
            val obj = JSONObject(prefs.getString(dkey, "{}") ?: "{}")
            var hit = false
            for (k in obj.keys()) obj.optJSONArray(k)?.let { if (mark(it)) hit = true }
            if (hit) prefs.edit().putString(dkey, obj.toString()).apply()
          } catch (_: Exception) {}
        }
        TodayWidget.redraw(context)
        forward(context, "mispendientes://toggle?id=${Uri.encode(id)}&done=${if (done) 1 else 0}")
      }
      SPACE -> {
        val sp = if ((prefs.getString("widget_space", "w") ?: "w") == "w") "p" else "w"
        prefs.edit().putString("widget_space", sp).apply()
        TodayWidget.redraw(context)
      }
      PREV, NEXT, TODAY -> {
        val cur = TodayWidget.shownDay(prefs)
        val t = TodayWidget.today()
        val nd = when (intent.action) {
          PREV -> TodayWidget.addDays(cur, -1)
          NEXT -> TodayWidget.addDays(cur, 1)
          else -> TodayWidget.baseDay()
        }
        val off = TodayWidget.diffDays(t, nd)
        if (off < -TodayWidget.MAX_BACK || off > TodayWidget.MAX_FWD) return
        prefs.edit().putString("widget_day", if (nd == TodayWidget.baseDay()) "" else nd).apply()
        TodayWidget.redraw(context)
      }
      REFRESH -> forward(context, "mispendientes://refresh")
    }
  }

  companion object {
    const val TOGGLE = "com.adonis.mis_pendientes.TOGGLE"
    const val SPACE = "com.adonis.mis_pendientes.SPACE"
    const val REFRESH = "com.adonis.mis_pendientes.REFRESH"
    const val PREV = "com.adonis.mis_pendientes.PREV"
    const val NEXT = "com.adonis.mis_pendientes.NEXT"
    const val TODAY = "com.adonis.mis_pendientes.TODAY"
    private const val BG = "es.antonborri.home_widget.action.BACKGROUND"
    private var lastAuto = 0L

    fun pending(context: Context, action: String, code: Int): PendingIntent {
      var flags = PendingIntent.FLAG_UPDATE_CURRENT
      if (Build.VERSION.SDK_INT >= 23) flags = flags or PendingIntent.FLAG_IMMUTABLE
      return PendingIntent.getBroadcast(context, code,
          Intent(context, WidgetActions::class.java).setAction(action), flags)
    }

    fun forward(context: Context, uri: String) {
      context.sendBroadcast(Intent(context, HomeWidgetBackgroundReceiver::class.java).apply {
        action = BG
        data = Uri.parse(uri)
      })
    }

    fun requestRefresh(context: Context) {
      val now = System.currentTimeMillis()
      if (now - lastAuto < 10 * 60 * 1000L) return
      lastAuto = now
      forward(context, "mispendientes://refresh")
    }
  }
}

/** Recibe los toques en las filas del widget: marca la tarea o abre la app, y se cierra. */
class WidgetClickActivity : android.app.Activity() {
  override fun onCreate(savedInstanceState: android.os.Bundle?) {
    super.onCreate(savedInstanceState)
    val id = intent.getStringExtra("id")
    if (intent.getStringExtra("op") == "toggle" && id != null) {
      sendBroadcast(Intent(this, WidgetActions::class.java).apply {
        action = WidgetActions.TOGGLE
        putExtra("id", id)
        putExtra("done", intent.getBooleanExtra("done", true))
      })
    } else {
      val sp = HomeWidgetPlugin.getData(this).getString("widget_space", "w") ?: "w"
      startActivity(Intent(this, MainActivity::class.java).apply {
        action = HomeWidgetLaunchIntent.HOME_WIDGET_LAUNCH_ACTION
        data = Uri.parse("mispendientes://open?space=$sp" + if (id != null) "&id=${Uri.encode(id)}" else "")
        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
      })
    }
    finish()
    @Suppress("DEPRECATION")
    overridePendingTransition(0, 0)
  }
}
