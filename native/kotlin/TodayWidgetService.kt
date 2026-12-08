package com.adonis.mis_pendientes

import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.text.SpannableString
import android.text.style.StrikethroughSpan
import android.view.View
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import es.antonborri.home_widget.HomeWidgetPlugin
import org.json.JSONArray
import org.json.JSONObject

class TodayWidgetService : RemoteViewsService() {
  override fun onGetViewFactory(intent: Intent): RemoteViewsFactory = Factory(applicationContext)

  private class Factory(val context: Context) : RemoteViewsFactory {
    private var items: List<JSONObject> = emptyList()

    override fun onCreate() {}
    override fun onDestroy() {}

    override fun onDataSetChanged() {
      val prefs = HomeWidgetPlugin.getData(context)
      val sp = prefs.getString("widget_space", "w") ?: "w"
      items = try {
        val a = JSONArray(prefs.getString("json_$sp", "[]"))
        (0 until a.length()).map { a.getJSONObject(it) }
      } catch (e: Exception) { emptyList() }
    }

    override fun getCount() = items.size
    override fun getViewTypeCount() = 1
    override fun hasStableIds() = true
    override fun getItemId(position: Int) = (items.getOrNull(position)?.optString("id") ?: "$position").hashCode().toLong()
    override fun getLoadingView(): RemoteViews? = null

    override fun getViewAt(position: Int): RemoteViews {
      val v = RemoteViews(context.packageName, R.layout.widget_row)
      val o = items.getOrNull(position) ?: return v
      val done = o.optBoolean("d")
      val title = SpannableString(o.optString("t"))
      if (done) title.setSpan(StrikethroughSpan(), 0, title.length, 0)
      v.setTextViewText(R.id.r_title, title)
      v.setImageViewResource(R.id.r_check, if (done) R.drawable.widget_box_done else R.drawable.widget_box)
      v.setTextColor(R.id.r_title, when {
        done -> Color.parseColor("#80FFFFFF")
        o.optBoolean("o") -> Color.parseColor("#F87171")
        else -> Color.WHITE
      })
      val h = o.optString("h")
      v.setViewVisibility(R.id.r_time, if (h.isEmpty()) View.GONE else View.VISIBLE)
      v.setTextViewText(R.id.r_time, h)
      val c = o.optString("c")
      if (c.isNotEmpty()) {
        v.setViewVisibility(R.id.r_dot, View.VISIBLE)
        try { v.setInt(R.id.r_dot, "setColorFilter", Color.parseColor(c)) } catch (e: Exception) {}
      } else {
        v.setViewVisibility(R.id.r_dot, View.INVISIBLE)
      }
      v.setOnClickFillInIntent(R.id.r_check, Intent().apply {
        putExtra("op", "toggle")
        putExtra("id", o.optString("id"))
        putExtra("done", !done)
      })
      v.setOnClickFillInIntent(R.id.r_root, Intent().apply {
        putExtra("op", "open")
        putExtra("id", o.optString("id"))
      })
      return v
    }
  }
}
