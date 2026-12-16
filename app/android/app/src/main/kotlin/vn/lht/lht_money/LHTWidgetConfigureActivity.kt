package vn.lht.lht_money

import android.app.Activity
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.widget.ArrayAdapter
import android.widget.ListView
import es.antonborri.home_widget.HomeWidgetPlugin
import org.json.JSONObject

/**
 * Màn chọn cấu hình cho từng widget Android (lưu theo appWidgetId).
 * Hỗ trợ cấu hình lại (reconfigurable) khi người dùng nhấn giữ widget trên màn hình chính.
 */
class LHTWidgetConfigureActivity : Activity() {
  private var appWidgetId = AppWidgetManager.INVALID_APPWIDGET_ID

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    setResult(RESULT_CANCELED)
    setTitle("Chọn cấu hình Widget")

    appWidgetId = intent?.extras?.getInt(
      AppWidgetManager.EXTRA_APPWIDGET_ID,
      AppWidgetManager.INVALID_APPWIDGET_ID
    ) ?: AppWidgetManager.INVALID_APPWIDGET_ID

    if (appWidgetId == AppWidgetManager.INVALID_APPWIDGET_ID) {
      finish()
      return
    }

    val prefs = HomeWidgetPlugin.getData(this)
    val profiles = loadProfiles(prefs.getString("widget_payload_v2", null))
    val names = profiles.map { "${it.second} (${it.third})" }

    val list = ListView(this)
    list.adapter = ArrayAdapter(this, android.R.layout.simple_list_item_1, names)
    list.setOnItemClickListener { _, _, position, _ ->
      val picked = profiles[position].first
      getSharedPreferences(MAP_PREFS, Context.MODE_PRIVATE)
        .edit()
        .putString("w_$appWidgetId", picked)
        .apply()

      val mgr = AppWidgetManager.getInstance(this)
      LHTWidgetProvider.renderWidget(this, mgr, appWidgetId, prefs)

      val result = Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, appWidgetId)
      setResult(RESULT_OK, result)
      finish()
    }
    setContentView(list)
  }

  private fun loadProfiles(raw: String?): List<Triple<String, String, String>> {
    if (raw.isNullOrEmpty()) return listOf(Triple("default", "Tổng hợp · Midnight", "overview"))
    return runCatching {
      val root = JSONObject(raw)
      val arr = root.optJSONArray("profiles") ?: return@runCatching listOf(Triple("default", "Tổng hợp · Midnight", "overview"))
      val out = mutableListOf<Triple<String, String, String>>()
      for (i in 0 until arr.length()) {
        val o = arr.optJSONObject(i) ?: continue
        out.add(Triple(o.optString("id", "default"), o.optString("name", "LinTin"), o.optString("kind", "overview")))
      }
      if (out.isEmpty()) listOf(Triple("default", "Tổng hợp · Midnight", "overview")) else out
    }.getOrDefault(listOf(Triple("default", "Tổng hợp · Midnight", "overview")))
  }

  companion object {
    const val MAP_PREFS = "lht_widget_map"
  }
}
