package vn.lht.lht_money

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.res.Configuration
import android.graphics.*
import android.net.Uri
import android.os.Bundle
import android.util.TypedValue
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetPlugin
import org.json.JSONArray
import org.json.JSONObject
import java.text.DecimalFormat
import java.text.DecimalFormatSymbols
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.YearMonth
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.time.temporal.TemporalAdjusters
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

class LHTWidgetProvider : AppWidgetProvider() {

  override fun onUpdate(context: Context, mgr: AppWidgetManager, ids: IntArray) {
    val d = HomeWidgetPlugin.getData(context)
    for (id in ids) renderWidget(context, mgr, id, d)
  }

  override fun onAppWidgetOptionsChanged(context: Context, mgr: AppWidgetManager, id: Int, opts: Bundle) {
    renderWidget(context, mgr, id, HomeWidgetPlugin.getData(context))
  }

  override fun onDeleted(context: Context, appWidgetIds: IntArray) {
    val editor = context.getSharedPreferences(LHTWidgetConfigureActivity.MAP_PREFS, Context.MODE_PRIVATE).edit()
    for (id in appWidgetIds) editor.remove("w_$id")
    editor.apply()
  }

  override fun onReceive(context: Context, intent: Intent) {
    super.onReceive(context, intent)
    if (intent.action != ACTION_PERIOD) return
    val p = context.getSharedPreferences(OWN_PREFS, Context.MODE_PRIVATE)
    val cur = p.getString(KEY_PERIOD, WEEK) ?: WEEK
    p.edit().putString(KEY_PERIOD, if (cur == WEEK) MONTH else WEEK).apply()
    val mgr = AppWidgetManager.getInstance(context)
    val d = HomeWidgetPlugin.getData(context)
    for (id in mgr.getAppWidgetIds(intent.component!!)) renderWidget(context, mgr, id, d)
  }

  internal enum class WSize { SMALL, MEDIUM, LARGE }

  internal data class ThemeSpec(
    val id: String,
    val bgTop: Int,
    val bgBottom: Int,
    val titleColor: Int,
    val textColor: Int,
    val subColor: Int,
    val accentColor: Int,
    val accentBg: Int,
    val dangerColor: Int,
    val dangerBg: Int,
    val isDark: Boolean,
  )

  companion object {
    private const val ACTION_PERIOD = "vn.lht.lht_money.WIDGET_PERIOD"
    private const val OWN_PREFS = "lht_widget"
    private const val KEY_PERIOD = "period"
    private const val WEEK = "week"
    private const val MONTH = "month"
    private const val OTHER_CONTENT_DP = 182
    private const val IMPORTANT_DP = 30

    private val THEMES = mapOf(
      "midnight" to ThemeSpec(
        id = "midnight",
        bgTop = 0xFF0A1931.toInt(),
        bgBottom = 0xFF183A6E.toInt(),
        titleColor = 0xFFBFD4F2.toInt(),
        textColor = 0xFFFFFFFF.toInt(),
        subColor = 0xFF9EB9E0.toInt(),
        accentColor = 0xFF5EEAD4.toInt(),
        accentBg = 0x335EEAD4,
        dangerColor = 0xFFFCA5A5.toInt(),
        dangerBg = 0x33FCA5A5,
        isDark = true,
      ),
      "morning" to ThemeSpec(
        id = "morning",
        bgTop = 0xFFFFF5EB.toInt(),
        bgBottom = 0xFFFCE2CE.toInt(),
        titleColor = 0xFF6B4E3D.toInt(),
        textColor = 0xFF1E293B.toInt(),
        subColor = 0xFF64748B.toInt(),
        accentColor = 0xFFD97706.toInt(),
        accentBg = 0x26D97706,
        dangerColor = 0xFFDC2626.toInt(),
        dangerBg = 0x22DC2626,
        isDark = false,
      ),
      "minimal" to ThemeSpec(
        id = "minimal",
        bgTop = 0xFFFAF7F2.toInt(),
        bgBottom = 0xFFF3EFE6.toInt(),
        titleColor = 0xFF6B7280.toInt(),
        textColor = 0xFF111827.toInt(),
        subColor = 0xFF4B5563.toInt(),
        accentColor = 0xFF059669.toInt(),
        accentBg = 0x22059669,
        dangerColor = 0xFFDC2626.toInt(),
        dangerBg = 0x22DC2626,
        isDark = false,
      ),
      "sakura" to ThemeSpec(
        id = "sakura",
        bgTop = 0xFFFFF0F5.toInt(),
        bgBottom = 0xFFFCE0EB.toInt(),
        titleColor = 0xFF831843.toInt(),
        textColor = 0xFF4A0E2E.toInt(),
        subColor = 0xFF9D174D.toInt(),
        accentColor = 0xFFDB2777.toInt(),
        accentBg = 0x24DB2777,
        dangerColor = 0xFFBE123C.toInt(),
        dangerBg = 0x22BE123C,
        isDark = false,
      ),
      "nightCat" to ThemeSpec(
        id = "nightCat",
        bgTop = 0xFF1F1638.toInt(),
        bgBottom = 0xFF38235C.toInt(),
        titleColor = 0xFFE9D5FF.toInt(),
        textColor = 0xFFFEF3C7.toInt(),
        subColor = 0xFFD8B4FE.toInt(),
        accentColor = 0xFFFBBF24.toInt(),
        accentBg = 0x33FBBF24,
        dangerColor = 0xFFFDA4AF.toInt(),
        dangerBg = 0x33FDA4AF,
        isDark = true,
      ),
    )

    fun renderWidget(context: Context, mgr: AppWidgetManager, id: Int, d: SharedPreferences) {
      val rawV2 = d.getString("widget_payload_v2", null)
      if (rawV2.isNullOrEmpty()) {
        renderLegacy(context, mgr, id, d)
        return
      }
      val root = runCatching { JSONObject(rawV2) }.getOrNull()
      if (root == null) {
        renderLegacy(context, mgr, id, d)
        return
      }
      renderV2(context, mgr, id, root)
    }

    internal fun resolveSize(mgr: AppWidgetManager, id: Int): Pair<WSize, Pair<Int, Int>> {
      val opts = mgr.getAppWidgetOptions(id)
      val minW = opts.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 250).coerceAtLeast(110)
      val maxH = opts.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 160).coerceAtLeast(100)
      val size = when {
        minW < 180 -> WSize.SMALL
        maxH >= 210 -> WSize.LARGE
        else -> WSize.MEDIUM
      }
      return size to (minW to maxH)
    }

    private fun resolveProfile(context: Context, id: Int, root: JSONObject): JSONObject {
      val mapPrefs = context.getSharedPreferences(LHTWidgetConfigureActivity.MAP_PREFS, Context.MODE_PRIVATE)
      val mappedId = mapPrefs.getString("w_$id", null) ?: root.optString("defaultProfileId", "default")
      val arr = root.optJSONArray("profiles")
      if (arr != null && arr.length() > 0) {
        for (i in 0 until arr.length()) {
          val p = arr.optJSONObject(i) ?: continue
          if (p.optString("id") == mappedId) return p
        }
        arr.optJSONObject(0)?.let { return it }
      }
      return JSONObject().apply {
        put("id", "default")
        put("kind", "overview")
        put("theme", "midnight")
        put("themeMode", "fixed")
      }
    }

    private fun resolveTheme(context: Context, profile: JSONObject): ThemeSpec {
      val mode = profile.optString("themeMode", "fixed")
      val id = if (mode == "auto") {
        val night = (context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
        if (night) profile.optString("darkTheme", "midnight") else profile.optString("lightTheme", "morning")
      } else {
        profile.optString("theme", "").ifBlank { profile.optString("themeId", "midnight") }
      }
      return THEMES[id] ?: THEMES.getValue("midnight")
    }

    private fun renderV2(context: Context, mgr: AppWidgetManager, id: Int, root: JSONObject) {
      val (wSize, dims) = resolveSize(mgr, id)
      val profile = resolveProfile(context, id, root)
      val theme = resolveTheme(context, profile)
      val kind = profile.optString("kind", "overview")
      val hideMoney = root.optBoolean("globalHideMoney", false) || profile.optBoolean("hideMoney", false)
      val privacy = profile.optBoolean("privacyMode", false)

      val rv = RemoteViews(context.packageName, R.layout.lht_widget_v2)

      // Vẽ nền Canvas theo theme
      val bgW = dp(context, dims.first).coerceAtLeast(240)
      val bgH = dp(context, dims.second).coerceAtLeast(200)
      rv.setImageViewBitmap(R.id.bg_image, drawThemeCanvas(bgW, bgH, theme, wSize))

      // Reset default state
      rv.setViewVisibility(R.id.badge_right, View.GONE)
      rv.setViewVisibility(R.id.secondary_label, View.GONE)
      rv.setViewVisibility(R.id.secondary_value, View.GONE)
      rv.setViewVisibility(R.id.col_right, View.GONE)
      rv.setViewVisibility(R.id.visual_slot, View.GONE)
      rv.setViewVisibility(R.id.actions_row, View.GONE)
      rv.setViewVisibility(R.id.footer_line, View.GONE)
      rv.setViewVisibility(R.id.btn_3, View.GONE)
      rv.setViewVisibility(R.id.btn_4, View.GONE)
      rv.setTextColor(R.id.title_top, theme.titleColor)
      rv.setTextColor(R.id.badge_right, theme.subColor)
      rv.setTextColor(R.id.primary_value, theme.textColor)
      rv.setTextColor(R.id.secondary_label, theme.subColor)
      rv.setTextColor(R.id.secondary_value, theme.textColor)
      rv.setTextColor(R.id.right_title, theme.titleColor)
      rv.setTextColor(R.id.right_body, theme.textColor)
      rv.setTextColor(R.id.footer_line, theme.subColor)

      val openHome = launch(context, WidgetActionCodes.uriFor("home"), id * 100 + 1)
      rv.setOnClickPendingIntent(R.id.widget_root, openHome)

      // Cấu hình V3 (profile có `sizes` / khoá phẳng của bản trung gian): bố cục ghép vùng chính + cụm tiền + hàng nút theo cỡ.
      // Profile cũ chưa từng mở trình chỉnh sửa giữ nguyên giao diện cũ bên dưới.
      if (root.optBoolean("loggedIn", true) && WidgetV3.applies(profile)) {
        WidgetV3.render(context, mgr, id, root, profile, theme, wSize, dims)
        return
      }

      if (!root.optBoolean("loggedIn", true)) {
        rv.setTextViewText(R.id.title_top, "LinTin")
        rv.setTextViewText(R.id.primary_value, "Chưa đăng nhập")
        rv.setViewVisibility(R.id.footer_line, View.VISIBLE)
        rv.setTextViewText(R.id.footer_line, "Chạm để mở ứng dụng")
        mgr.updateAppWidget(id, rv)
        return
      }

      when (kind) {
        "overview" -> renderOverview(context, rv, id, root, profile, theme, wSize, hideMoney, privacy)
        "finance" -> renderFinance(context, rv, id, root, theme, wSize, hideMoney, dims)
        "schedule" -> renderSchedule(context, rv, id, root, theme, wSize, privacy, dims)
        "love" -> renderLove(context, rv, id, root, theme, wSize, privacy)
        "weather" -> renderWeather(context, rv, id, root, theme, wSize)
        "streak" -> renderStreak(context, rv, id, root, theme, wSize, dims)
        "jars" -> renderJars(context, rv, id, root, profile, theme, wSize, hideMoney, dims)
        "quickActions" -> renderQuickActions(context, rv, id, profile, theme, wSize)
        else -> renderOverview(context, rv, id, root, profile, theme, wSize, hideMoney, privacy)
      }

      mgr.updateAppWidget(id, rv)
    }

    private fun renderOverview(
      context: Context,
      rv: RemoteViews,
      id: Int,
      root: JSONObject,
      profile: JSONObject,
      theme: ThemeSpec,
      wSize: WSize,
      hideMoney: Boolean,
      privacy: Boolean,
    ) {
      val ov = root.optJSONObject("overview") ?: JSONObject()
      val sched = root.optJSONObject("schedule") ?: JSONObject()
      val w = root.optJSONObject("weather")
      val monthLabel = ov.optString("monthLabel", "Tháng này")
      val exp = if (hideMoney) "••••••" else ov.optString("monthExpense", "0 ₫")
      val inc = if (hideMoney) "••••••" else ov.optString("monthIncome", "0 ₫")
      val loveDays = ov.optInt("loveDays", 0)
      val events = sched.optString("events", "").split("\n").filter { it.isNotBlank() }

      rv.setTextViewText(R.id.title_top, "Chi $monthLabel")
      rv.setTextViewText(R.id.primary_value, exp)
      if (wSize == WSize.SMALL) {
        if (!privacy && loveDays > 0) {
          rv.setViewVisibility(R.id.footer_line, View.VISIBLE)
          rv.setTextViewText(R.id.footer_line, "♥ $loveDays ngày")
        }
        return
      }

      rv.setViewVisibility(R.id.secondary_label, View.VISIBLE)
      rv.setViewVisibility(R.id.secondary_value, View.VISIBLE)
      rv.setTextViewText(R.id.secondary_label, "Thu $monthLabel")
      rv.setTextViewText(R.id.secondary_value, inc)

      rv.setViewVisibility(R.id.col_right, View.VISIBLE)
      rv.setTextViewText(R.id.right_title, "Hôm nay")
      val maxLines = if (wSize == WSize.LARGE) 3 else 2
      val body = when {
        privacy -> "Nội dung được ẩn"
        events.isEmpty() -> "Chưa có sự kiện"
        else -> events.take(maxLines).joinToString("\n") { "• $it" }
      }
      rv.setTextViewText(R.id.right_body, body)

      if (wSize == WSize.LARGE && w != null) {
        rv.setViewVisibility(R.id.badge_right, View.VISIBLE)
        rv.setTextViewText(R.id.badge_right, "${w.optString("temp", "--°")} ${w.optString("label", "")}".trim())
      }
      if (!privacy && loveDays > 0) {
        rv.setViewVisibility(R.id.footer_line, View.VISIBLE)
        rv.setTextViewText(R.id.footer_line, "♥ $loveDays ngày bên nhau")
      }
      rv.setOnClickPendingIntent(R.id.col_left, launch(context, WidgetActionCodes.uriFor("transactions"), id * 100 + 2))
      rv.setOnClickPendingIntent(R.id.col_right, launch(context, WidgetActionCodes.uriFor("schedule"), id * 100 + 3))
    }

    private fun renderFinance(
      context: Context,
      rv: RemoteViews,
      id: Int,
      root: JSONObject,
      theme: ThemeSpec,
      wSize: WSize,
      hideMoney: Boolean,
      dims: Pair<Int, Int>,
    ) {
      val fin = root.optJSONObject("finance") ?: JSONObject()
      val bal = if (hideMoney) "••••••" else fin.optString("totalBalance", "0 ₫")
      val inc = if (hideMoney) "••••••" else fin.optString("monthIncome", "0 ₫")
      val exp = if (hideMoney) "••••••" else fin.optString("monthExpense", "0 ₫")

      rv.setTextViewText(R.id.title_top, "Số dư")
      rv.setTextViewText(R.id.primary_value, bal)
      rv.setOnClickPendingIntent(R.id.widget_root, launch(context, WidgetActionCodes.uriFor("transactions"), id * 100 + 1))

      if (wSize == WSize.SMALL) {
        val trend = fin.optJSONArray("balanceTrend")
        if (!hideMoney && trend != null && trend.length() >= 2) {
          val pts = FloatArray(trend.length()) { i -> trend.optDouble(i, 0.0).toFloat() }
          rv.setViewVisibility(R.id.visual_slot, View.VISIBLE)
          rv.setImageViewBitmap(
            R.id.visual_slot,
            drawSparkline(dp(context, dims.first - 26), dp(context, 46), pts, theme.accentColor),
          )
        } else {
          rv.setViewVisibility(R.id.footer_line, View.VISIBLE)
          rv.setTextViewText(R.id.footer_line, if (hideMoney) "Số dư đang ẩn" else "Chi tháng: $exp")
        }
        return
      }

      if (wSize == WSize.MEDIUM) {
        rv.setViewVisibility(R.id.secondary_label, View.VISIBLE)
        rv.setViewVisibility(R.id.secondary_value, View.VISIBLE)
        rv.setTextViewText(R.id.secondary_label, "Thu tháng")
        rv.setTextViewText(R.id.secondary_value, inc)
        rv.setViewVisibility(R.id.col_right, View.VISIBLE)
        rv.setTextViewText(R.id.right_title, "Chi tháng")
        rv.setTextViewText(R.id.right_body, exp)
      } else {
        val d7 = fin.optJSONArray("daily7")
        if (!hideMoney && d7 != null && d7.length() > 0) {
          val labels = Array(d7.length()) { i -> d7.optJSONObject(i)?.optString("label", "") ?: "" }
          val vals = FloatArray(d7.length()) { i -> d7.optJSONObject(i)?.optDouble("amount", 0.0)?.toFloat() ?: 0f }
          rv.setViewVisibility(R.id.visual_slot, View.VISIBLE)
          rv.setImageViewBitmap(
            R.id.visual_slot,
            drawBars(dp(context, dims.first - 26), dp(context, 84), labels, vals, theme),
          )
        } else {
          rv.setViewVisibility(R.id.footer_line, View.VISIBLE)
          rv.setTextViewText(R.id.footer_line, "Thu: $inc · Chi: $exp")
        }
      }

      setupActionButton(context, rv, R.id.btn_1, "+ Thu", theme.accentColor, theme.accentBg, WidgetActionCodes.uriFor("income"), id * 100 + 4)
      setupActionButton(context, rv, R.id.btn_2, "- Chi", theme.dangerColor, theme.dangerBg, WidgetActionCodes.uriFor("expense"), id * 100 + 5)
      rv.setViewVisibility(R.id.actions_row, View.VISIBLE)
    }

    private fun renderSchedule(
      context: Context,
      rv: RemoteViews,
      id: Int,
      root: JSONObject,
      theme: ThemeSpec,
      wSize: WSize,
      privacy: Boolean,
      dims: Pair<Int, Int>,
    ) {
      val sched = root.optJSONObject("schedule") ?: JSONObject()
      val today = LocalDate.now()
      val dow = when (today.dayOfWeek) {
        DayOfWeek.MONDAY -> "Thứ Hai"
        DayOfWeek.TUESDAY -> "Thứ Ba"
        DayOfWeek.WEDNESDAY -> "Thứ Tư"
        DayOfWeek.THURSDAY -> "Thứ Năm"
        DayOfWeek.FRIDAY -> "Thứ Sáu"
        DayOfWeek.SATURDAY -> "Thứ Bảy"
        DayOfWeek.SUNDAY -> "Chủ Nhật"
      }
      val events = sched.optString("events", "").split("\n").filter { it.isNotBlank() }
      rv.setOnClickPendingIntent(R.id.widget_root, launch(context, WidgetActionCodes.uriFor("schedule"), id * 100 + 1))

      when (wSize) {
        WSize.SMALL -> {
          rv.setTextViewText(R.id.title_top, dow)
          rv.setTextViewText(R.id.primary_value, "${today.dayOfMonth}")
          rv.setViewVisibility(R.id.secondary_label, View.VISIBLE)
          rv.setTextViewText(R.id.secondary_label, "Tháng ${today.monthValue}")
          rv.setViewVisibility(R.id.footer_line, View.VISIBLE)
          rv.setTextViewText(
            R.id.footer_line,
            if (privacy) "Lịch được ẩn" else (events.firstOrNull() ?: "Không có sự kiện"),
          )
        }
        WSize.MEDIUM -> {
          rv.setTextViewText(R.id.title_top, dow)
          rv.setTextViewText(R.id.primary_value, "${today.dayOfMonth}")
          rv.setViewVisibility(R.id.secondary_label, View.VISIBLE)
          rv.setTextViewText(R.id.secondary_label, "Tháng ${today.monthValue}")
          rv.setViewVisibility(R.id.col_right, View.VISIBLE)
          rv.setTextViewText(R.id.right_title, "Lịch hôm nay")
          rv.setTextViewText(
            R.id.right_body,
            when {
              privacy -> "Nội dung lịch được ẩn"
              events.isEmpty() -> "Hôm nay rảnh"
              else -> events.take(3).joinToString("\n")
            },
          )
        }
        WSize.LARGE -> {
          rv.setTextViewText(R.id.title_top, "Tháng ${today.monthValue} năm ${today.year}")
          rv.setTextViewText(R.id.primary_value, "$dow, ${today.dayOfMonth}/${today.monthValue}")
          val markArr = sched.optJSONArray("monthEventDays")
          val marks = mutableSetOf<Int>()
          if (markArr != null) {
            for (i in 0 until markArr.length()) marks.add(markArr.optInt(i))
          }
          rv.setViewVisibility(R.id.visual_slot, View.VISIBLE)
          rv.setImageViewBitmap(
            R.id.visual_slot,
            drawMonthCalendar(dp(context, dims.first - 26), dp(context, 108), today, marks, theme),
          )
          rv.setViewVisibility(R.id.footer_line, View.VISIBLE)
          rv.setTextViewText(
            R.id.footer_line,
            when {
              privacy -> "Nội dung lịch được ẩn"
              events.isEmpty() -> "Hôm nay chưa có sự kiện"
              else -> events.take(2).joinToString(" · ")
            },
          )
        }
      }
    }

    private fun renderLove(
      context: Context,
      rv: RemoteViews,
      id: Int,
      root: JSONObject,
      theme: ThemeSpec,
      wSize: WSize,
      privacy: Boolean,
    ) {
      val love = root.optJSONObject("love") ?: JSONObject()
      val days = love.optInt("days", 0)
      val partner = love.optString("partnerName", "")
      val myName = love.optString("myName", "")
      val nextMs = love.optString("nextMilestone", "")
      val nextDays = love.optInt("nextMilestoneDays", 0)
      val titleNames = listOf(myName, partner).filter { it.isNotBlank() }.joinToString(" & ").ifBlank { "Ngày yêu" }

      rv.setOnClickPendingIntent(R.id.widget_root, launch(context, WidgetActionCodes.uriFor("love"), id * 100 + 1))

      if (days <= 0) {
        rv.setTextViewText(R.id.title_top, "Tình yêu")
        rv.setTextViewText(R.id.primary_value, "Chưa thiết lập")
        rv.setViewVisibility(R.id.footer_line, View.VISIBLE)
        rv.setTextViewText(R.id.footer_line, "Chạm để thêm ngày bắt đầu")
        return
      }

      if (privacy) {
        rv.setTextViewText(R.id.title_top, "♥ Tình yêu")
        rv.setTextViewText(R.id.primary_value, "$days ngày")
        return
      }

      when (wSize) {
        WSize.SMALL -> {
          rv.setTextViewText(R.id.title_top, "♥ Tình yêu")
          rv.setTextViewText(R.id.primary_value, "$days ngày")
          rv.setViewVisibility(R.id.footer_line, View.VISIBLE)
          rv.setTextViewText(R.id.footer_line, "Bên nhau")
        }
        WSize.MEDIUM -> {
          rv.setTextViewText(R.id.title_top, "♥ $titleNames")
          rv.setTextViewText(R.id.primary_value, "$days ngày bên nhau")
          if (nextMs.isNotBlank()) {
            rv.setViewVisibility(R.id.footer_line, View.VISIBLE)
            rv.setTextViewText(R.id.footer_line, "$nextMs · Còn $nextDays ngày")
          }
        }
        WSize.LARGE -> {
          rv.setTextViewText(R.id.title_top, "♥ $titleNames")
          rv.setTextViewText(R.id.primary_value, "$days ngày bên nhau")
          rv.setViewVisibility(R.id.secondary_label, View.VISIBLE)
          rv.setTextViewText(R.id.secondary_label, "Từ ${love.optString("startDate", "")}")
          if (nextMs.isNotBlank()) {
            rv.setViewVisibility(R.id.footer_line, View.VISIBLE)
            rv.setTextViewText(R.id.footer_line, "Kế tiếp: $nextMs · Còn $nextDays ngày")
          }
        }
      }
    }

    private fun renderWeather(
      context: Context,
      rv: RemoteViews,
      id: Int,
      root: JSONObject,
      theme: ThemeSpec,
      wSize: WSize,
    ) {
      val w = root.optJSONObject("weather")
      rv.setOnClickPendingIntent(R.id.widget_root, launch(context, WidgetActionCodes.uriFor("weather"), id * 100 + 1))

      if (w == null) {
        rv.setTextViewText(R.id.title_top, "Thời tiết")
        rv.setTextViewText(R.id.primary_value, "--°")
        rv.setViewVisibility(R.id.footer_line, View.VISIBLE)
        rv.setTextViewText(R.id.footer_line, "Mở ứng dụng để cập nhật")
        return
      }

      val label = w.optString("label", "Thời tiết").ifBlank { "Thời tiết" }
      val temp = w.optString("temp", "--°")
      val cond = w.optString("cond", "")
      val minMax = w.optString("minMax", "")

      rv.setTextViewText(R.id.title_top, label)
      rv.setTextViewText(R.id.primary_value, temp)
      rv.setViewVisibility(R.id.secondary_label, View.VISIBLE)
      rv.setTextViewText(R.id.secondary_label, listOf(cond, minMax).filter { it.isNotBlank() }.joinToString(" · "))

      if (wSize == WSize.SMALL) return

      val hourly = w.optJSONArray("hourly")
      if (hourly != null && hourly.length() > 0) {
        val hLines = (0 until min(3, hourly.length())).mapNotNull { i ->
          val o = hourly.optJSONObject(i) ?: return@mapNotNull null
          "${o.optString("hour")}  ${o.optString("temp")}"
        }
        rv.setViewVisibility(R.id.col_right, View.VISIBLE)
        rv.setTextViewText(R.id.right_title, "Theo giờ")
        rv.setTextViewText(R.id.right_body, hLines.joinToString("\n"))
      }

      if (wSize == WSize.LARGE) {
        val daily = w.optJSONArray("daily")
        if (daily != null && daily.length() > 0) {
          val dLines = (0 until min(3, daily.length())).mapNotNull { i ->
            val o = daily.optJSONObject(i) ?: return@mapNotNull null
            "${o.optString("day")}: ${o.optString("min")}/${o.optString("max")}"
          }
          rv.setViewVisibility(R.id.footer_line, View.VISIBLE)
          rv.setTextViewText(R.id.footer_line, dLines.joinToString("  ·  "))
        }
      }
    }

    private fun renderStreak(
      context: Context,
      rv: RemoteViews,
      id: Int,
      root: JSONObject,
      theme: ThemeSpec,
      wSize: WSize,
      dims: Pair<Int, Int>,
    ) {
      val st = root.optJSONObject("streak")
      rv.setOnClickPendingIntent(R.id.widget_root, launch(context, WidgetActionCodes.uriFor("feed"), id * 100 + 1))

      if (st == null) {
        rv.setTextViewText(R.id.title_top, "Chuỗi tin bài")
        rv.setTextViewText(R.id.primary_value, "0 ngày")
        rv.setViewVisibility(R.id.footer_line, View.VISIBLE)
        rv.setTextViewText(R.id.footer_line, "Đăng bài để giữ chuỗi")
        return
      }

      val cur = st.optInt("currentDays", 0)
      val best = st.optInt("longestDays", 0)
      val posted = st.optBoolean("postedToday", false)

      rv.setTextViewText(R.id.title_top, "🔥 Chuỗi đăng bài")
      rv.setTextViewText(R.id.primary_value, "$cur ngày")

      if (wSize == WSize.SMALL) {
        rv.setViewVisibility(R.id.footer_line, View.VISIBLE)
        rv.setTextViewText(R.id.footer_line, if (posted) "Đã đăng hôm nay" else "Chưa đăng hôm nay")
        return
      }

      rv.setViewVisibility(R.id.secondary_label, View.VISIBLE)
      rv.setTextViewText(R.id.secondary_label, if (posted) "✓ Đã đăng hôm nay" else "• Chưa đăng hôm nay")
      rv.setViewVisibility(R.id.col_right, View.VISIBLE)
      rv.setTextViewText(R.id.right_title, "Kỷ lục")
      rv.setTextViewText(R.id.right_body, "$best ngày")

      if (wSize == WSize.LARGE) {
        val nextGoal = listOf(7, 14, 30, 60, 100, 365).firstOrNull { it > cur } ?: 365
        val pct = (cur.toFloat() / nextGoal.toFloat()).coerceIn(0f, 1f)
        rv.setViewVisibility(R.id.visual_slot, View.VISIBLE)
        rv.setImageViewBitmap(
          R.id.visual_slot,
          drawProgressBar(dp(context, dims.first - 26), dp(context, 34), pct, "Mốc tiếp theo $nextGoal ngày", theme),
        )
        rv.setViewVisibility(R.id.footer_line, View.VISIBLE)
        rv.setTextViewText(R.id.footer_line, "Còn ${max(0, nextGoal - cur)} ngày nữa")
      }
    }

    private fun renderJars(
      context: Context,
      rv: RemoteViews,
      id: Int,
      root: JSONObject,
      profile: JSONObject,
      theme: ThemeSpec,
      wSize: WSize,
      hideMoney: Boolean,
      dims: Pair<Int, Int>,
    ) {
      val jars = root.optJSONArray("jars")
      rv.setOnClickPendingIntent(R.id.widget_root, launch(context, WidgetActionCodes.uriFor("jars"), id * 100 + 1))

      if (jars == null || jars.length() == 0) {
        rv.setTextViewText(R.id.title_top, "Hũ tiết kiệm")
        rv.setTextViewText(R.id.primary_value, "Chưa có hũ")
        rv.setViewVisibility(R.id.footer_line, View.VISIBLE)
        rv.setTextViewText(R.id.footer_line, "Chạm để tạo hũ tiết kiệm")
        return
      }

      val targetId = profile.optString("jarId", "")
      var jar = jars.optJSONObject(0)!!
      if (targetId.isNotBlank()) {
        for (i in 0 until jars.length()) {
          val j = jars.optJSONObject(i) ?: continue
          if (j.optString("id") == targetId) {
            jar = j
            break
          }
        }
      }

      val jarId = jar.optString("id", "")
      val name = jar.optString("name", "Hũ tiết kiệm")
      val savedText = if (hideMoney) "••••••" else jar.optString("savedText", "0 ₫")
      val targetText = if (hideMoney) "••••••" else jar.optString("targetText", "")
      val pct = jar.optDouble("pct", 0.0).toFloat().coerceIn(0f, 1f)
      val pctInt = jar.optInt("pctInt", 0)

      rv.setTextViewText(R.id.title_top, name)

      if (wSize == WSize.SMALL) {
        rv.setTextViewText(R.id.primary_value, "$pctInt%")
        rv.setViewVisibility(R.id.visual_slot, View.VISIBLE)
        rv.setImageViewBitmap(
          R.id.visual_slot,
          drawProgressBar(dp(context, dims.first - 26), dp(context, 28), pct, "", theme),
        )
        return
      }

      rv.setTextViewText(R.id.primary_value, savedText)
      if (targetText.isNotBlank()) {
        rv.setViewVisibility(R.id.secondary_label, View.VISIBLE)
        rv.setTextViewText(R.id.secondary_label, "Mục tiêu $targetText")
      }
      rv.setViewVisibility(R.id.badge_right, View.VISIBLE)
      rv.setTextViewText(R.id.badge_right, "$pctInt%")

      rv.setViewVisibility(R.id.visual_slot, View.VISIBLE)
      rv.setImageViewBitmap(
        R.id.visual_slot,
        drawProgressBar(dp(context, dims.first - 26), dp(context, 30), pct, "", theme),
      )

      if (wSize == WSize.LARGE) {
        val extras = mutableListOf<String>()
        for (i in 0 until jars.length()) {
          val o = jars.optJSONObject(i) ?: continue
          if (o.optString("id") == jarId) continue
          extras.add("${o.optString("name")}: ${o.optInt("pctInt")}%")
          if (extras.size >= 2) break
        }
        if (extras.isNotEmpty()) {
          rv.setViewVisibility(R.id.footer_line, View.VISIBLE)
          rv.setTextViewText(R.id.footer_line, extras.joinToString("  ·  "))
        }
        setupActionButton(
          context,
          rv,
          R.id.btn_1,
          "+ Nạp tiền",
          theme.accentColor,
          theme.accentBg,
          WidgetActionCodes.uriFor("jarDeposit", jarId),
          id * 100 + 6,
        )
        rv.setViewVisibility(R.id.btn_2, View.GONE)
        rv.setViewVisibility(R.id.actions_row, View.VISIBLE)
      }
    }

    private fun renderQuickActions(
      context: Context,
      rv: RemoteViews,
      id: Int,
      profile: JSONObject,
      theme: ThemeSpec,
      wSize: WSize,
    ) {
      val primary = profile.optString("quickAction", "expense").ifBlank { profile.optString("primaryAction", "expense") }
      rv.setTextViewText(R.id.title_top, "Thao tác nhanh")

      if (wSize == WSize.SMALL) {
        val (title, route, c, bg) = when (primary) {
          "income" -> listOf("+ Thu", WidgetActionCodes.uriFor("income")) to (theme.accentColor to theme.accentBg)
          "scan" -> listOf("Quét đơn", WidgetActionCodes.uriFor("scan")) to (theme.accentColor to theme.accentBg)
          "schedule", "event" -> listOf("Thêm lịch", WidgetActionCodes.uriFor("event")) to (theme.accentColor to theme.accentBg)
          else -> listOf("- Chi", WidgetActionCodes.uriFor("expense")) to (theme.dangerColor to theme.dangerBg)
        }.let { (pair, colors) -> listOf(pair[0], pair[1], colors.first.toString(), colors.second.toString()) }
        rv.setTextViewText(R.id.primary_value, title)
        rv.setViewVisibility(R.id.footer_line, View.VISIBLE)
        rv.setTextViewText(R.id.footer_line, "Chạm để mở nhanh")
        rv.setOnClickPendingIntent(R.id.widget_root, launch(context, route, id * 100 + 1))
        return
      }

      rv.setTextViewText(R.id.primary_value, "Chọn nhanh")
      rv.setViewVisibility(R.id.actions_row, View.VISIBLE)
      rv.setViewVisibility(R.id.btn_3, View.VISIBLE)
      rv.setViewVisibility(R.id.btn_4, View.VISIBLE)
      setupActionButton(context, rv, R.id.btn_1, "+ Thu", theme.accentColor, theme.accentBg, WidgetActionCodes.uriFor("income"), id * 100 + 2)
      setupActionButton(context, rv, R.id.btn_2, "- Chi", theme.dangerColor, theme.dangerBg, WidgetActionCodes.uriFor("expense"), id * 100 + 3)
      setupActionButton(context, rv, R.id.btn_3, "Quét", theme.titleColor, theme.accentBg, WidgetActionCodes.uriFor("scan"), id * 100 + 4)
      setupActionButton(context, rv, R.id.btn_4, "Lịch", theme.titleColor, theme.accentBg, WidgetActionCodes.uriFor("event"), id * 100 + 5)
    }

    private fun setupActionButton(
      context: Context,
      rv: RemoteViews,
      viewId: Int,
      label: String,
      textColor: Int,
      bgColor: Int,
      uri: String,
      reqCode: Int,
    ) {
      rv.setViewVisibility(viewId, View.VISIBLE)
      rv.setTextViewText(viewId, label)
      rv.setTextColor(viewId, textColor)
      rv.setInt(viewId, "setBackgroundColor", bgColor)
      rv.setOnClickPendingIntent(viewId, launch(context, uri, reqCode))
    }

    internal fun drawThemeCanvas(w: Int, h: Int, theme: ThemeSpec, wSize: WSize): Bitmap {
      val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
      val c = Canvas(bmp)
      val r = min(w, h) * 0.08f
      val rect = RectF(0f, 0f, w.toFloat(), h.toFloat())
      val clip = Path().apply { addRoundRect(rect, r, r, Path.Direction.CW) }
      c.clipPath(clip)

      val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        shader = LinearGradient(0f, 0f, 0f, h.toFloat(), theme.bgTop, theme.bgBottom, Shader.TileMode.CLAMP)
      }
      c.drawRect(rect, bgPaint)

      val decoPaint = Paint(Paint.ANTI_ALIAS_FLAG)
      when (theme.id) {
        "midnight" -> {
          decoPaint.color = 0x18FFFFFF
          val wave = Path().apply {
            moveTo(0f, h * 0.78f)
            quadTo(w * 0.35f, h * 0.68f, w * 0.65f, h * 0.76f)
            quadTo(w * 0.85f, h * 0.82f, w.toFloat(), h * 0.72f)
            lineTo(w.toFloat(), h.toFloat())
            lineTo(0f, h.toFloat())
            close()
          }
          c.drawPath(wave, decoPaint)
          decoPaint.color = 0x33FDE68A
          if (wSize != WSize.SMALL) c.drawCircle(w * 0.88f, h * 0.22f, min(w, h) * 0.07f, decoPaint)
        }
        "morning" -> {
          decoPaint.color = 0x30FDBA74
          c.drawCircle(w * 0.82f, h * 0.78f, min(w, h) * 0.16f, decoPaint)
          decoPaint.color = 0x1AF59E0B
          val hill = Path().apply {
            moveTo(0f, h * 0.84f)
            quadTo(w * 0.45f, h * 0.72f, w.toFloat(), h * 0.85f)
            lineTo(w.toFloat(), h.toFloat())
            lineTo(0f, h.toFloat())
            close()
          }
          c.drawPath(hill, decoPaint)
        }
        "minimal" -> {
          decoPaint.color = 0x22EF4444
          c.drawCircle(w * 0.92f, h * 0.92f, min(w, h) * 0.14f, decoPaint)
        }
        "sakura" -> {
          decoPaint.color = 0x28F472B6
          c.drawCircle(w * 0.90f, h * 0.16f, min(w, h) * 0.12f, decoPaint)
          c.drawCircle(w * 0.84f, h * 0.25f, min(w, h) * 0.06f, decoPaint)
          c.drawCircle(w * 0.93f, h * 0.84f, min(w, h) * 0.09f, decoPaint)
        }
        "nightCat" -> {
          decoPaint.color = 0x44FDE047
          c.drawCircle(w * 0.86f, h * 0.25f, min(w, h) * 0.09f, decoPaint)
          decoPaint.color = theme.bgTop
          c.drawCircle(w * 0.89f, h * 0.23f, min(w, h) * 0.075f, decoPaint)
        }
      }
      return bmp
    }

    private fun drawSparkline(w: Int, h: Int, values: FloatArray, color: Int): Bitmap {
      val bmp = Bitmap.createBitmap(max(10, w), max(10, h), Bitmap.Config.ARGB_8888)
      val c = Canvas(bmp)
      if (values.size < 2) return bmp
      val minV = values.minOrNull() ?: 0f
      val maxV = values.maxOrNull() ?: 1f
      val span = max(1f, maxV - minV)
      val pad = 4f
      val stepX = (w - pad * 2) / (values.size - 1).toFloat()
      val path = Path()
      values.forEachIndexed { i, v ->
        val x = pad + i * stepX
        val y = h - pad - ((v - minV) / span) * (h - pad * 2)
        if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
      }
      val p = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 4f
        strokeCap = Paint.Cap.ROUND
        this.color = color
      }
      c.drawPath(path, p)
      return bmp
    }

    private fun drawBars(w: Int, h: Int, labels: Array<String>, values: FloatArray, theme: ThemeSpec): Bitmap {
      val bmp = Bitmap.createBitmap(max(20, w), max(20, h), Bitmap.Config.ARGB_8888)
      val c = Canvas(bmp)
      val n = values.size
      if (n == 0) return bmp
      val maxV = max(1f, values.maxOrNull() ?: 1f)
      val lblH = 22f
      val topPad = 6f
      val slotW = w / n.toFloat()
      val barW = slotW * 0.56f
      val barPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = theme.dangerColor }
      val lblPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = theme.subColor
        textSize = 18f
        textAlign = Paint.Align.CENTER
      }
      for (i in 0 until n) {
        val frac = (values[i] / maxV).coerceIn(0.08f, 1f)
        val bh = (h - lblH - topPad) * frac
        val left = i * slotW + (slotW - barW) / 2f
        val top = h - lblH - bh
        c.drawRoundRect(RectF(left, top, left + barW, h - lblH), 8f, 8f, barPaint)
        c.drawText(labels[i], i * slotW + slotW / 2f, h - 4f, lblPaint)
      }
      return bmp
    }

    private fun drawProgressBar(w: Int, h: Int, pct: Float, label: String, theme: ThemeSpec): Bitmap {
      val bmp = Bitmap.createBitmap(max(20, w), max(14, h), Bitmap.Config.ARGB_8888)
      val c = Canvas(bmp)
      val trackTop = if (label.isNotEmpty()) h * 0.55f else h * 0.25f
      val trackBottom = (trackTop + 14f).coerceAtMost(h.toFloat())
      val r = (trackBottom - trackTop) / 2f
      val trackPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = if (theme.isDark) 0x33FFFFFF else 0x22000000
      }
      c.drawRoundRect(RectF(0f, trackTop, w.toFloat(), trackBottom), r, r, trackPaint)
      val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = theme.accentColor }
      val fw = (w * pct).coerceAtLeast(if (pct > 0f) r * 2 else 0f)
      if (fw > 0f) c.drawRoundRect(RectF(0f, trackTop, fw, trackBottom), r, r, fillPaint)
      if (label.isNotEmpty()) {
        val tp = Paint(Paint.ANTI_ALIAS_FLAG).apply {
          color = theme.subColor
          textSize = 20f
        }
        c.drawText(label, 0f, trackTop - 8f, tp)
      }
      return bmp
    }

    private fun drawMonthCalendar(
      w: Int,
      h: Int,
      today: LocalDate,
      marks: Set<Int>,
      theme: ThemeSpec,
    ): Bitmap {
      val bmp = Bitmap.createBitmap(max(40, w), max(40, h), Bitmap.Config.ARGB_8888)
      val c = Canvas(bmp)
      val headers = arrayOf("T2", "T3", "T4", "T5", "T6", "T7", "CN")
      val cols = 7
      val colW = w / cols.toFloat()
      val headPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = theme.subColor
        textSize = 18f
        textAlign = Paint.Align.CENTER
        typeface = Typeface.DEFAULT_BOLD
      }
      val dayPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = theme.textColor
        textSize = 18f
        textAlign = Paint.Align.CENTER
      }
      val todayPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = theme.accentColor }
      val todayTextPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = if (theme.isDark) 0xFF0F172A.toInt() else 0xFFFFFFFF.toInt()
        textSize = 18f
        textAlign = Paint.Align.CENTER
        typeface = Typeface.DEFAULT_BOLD
      }

      for (i in 0 until cols) c.drawText(headers[i], i * colW + colW / 2f, 20f, headPaint)

      val ym = YearMonth.from(today)
      val firstDow = ym.atDay(1).dayOfWeek.value - 1
      val daysInMonth = ym.lengthOfMonth()
      val rows = ((firstDow + daysInMonth + 6) / 7).coerceAtLeast(5)
      val rowH = (h - 26f) / rows.toFloat()

      for (d in 1..daysInMonth) {
        val idx = firstDow + d - 1
        val col = idx % 7
        val row = idx / 7
        val cx = col * colW + colW / 2f
        val cy = 26f + row * rowH + rowH * 0.62f
        if (d == today.dayOfMonth) {
          c.drawCircle(cx, cy - 6f, min(colW, rowH) * 0.42f, todayPaint)
          c.drawText("$d", cx, cy, todayTextPaint)
        } else {
          c.drawText("$d", cx, cy, dayPaint)
          if (marks.contains(d)) {
            c.drawCircle(cx, cy + 5f, 2.5f, todayPaint)
          }
        }
      }
      return bmp
    }

    // Legacy fallback renderer (khi widget_payload_v2 chưa có).
    private fun renderLegacy(context: Context, mgr: AppWidgetManager, id: Int, d: SharedPreferences) {
      val rv = RemoteViews(context.packageName, R.layout.lht_widget)
      val isMonth = context.getSharedPreferences(OWN_PREFS, Context.MODE_PRIVATE).getString(KEY_PERIOD, WEEK) == MONTH

      val now = LocalDate.now()
      val firstDow = DayOfWeek.of(d.getInt("first_day_of_week", 1).coerceIn(1, 7))
      val monthStart = d.getInt("month_start_day", 1).coerceIn(1, 28)
      val hide = d.getBoolean("hide_money", false)
      val fmt = MoneyFmt(
        d.getString("cur_symbol", "₫") ?: "₫",
        d.getBoolean("cur_before", false),
        d.getInt("cur_decimals", 0),
      )

      val (from, to) = if (isMonth) monthRange(now, monthStart) else weekRange(now, firstDow)
      val rangeLabel = if (isMonth) "Tháng ${from.monthValue}" else "Tuần ${from.dayOfMonth}/${from.monthValue}–${to.dayOfMonth}/${to.monthValue}"
      val days = ChronoUnit.DAYS.between(from, to).toInt() + 1

      val daily = mutableMapOf<LocalDate, Double>()
      (d.getString("daily_expense", "") ?: "").lines().forEach { line ->
        val sep = line.indexOf('|')
        if (sep > 0) {
          runCatching { LocalDate.parse(line.substring(0, sep)) to line.substring(sep + 1).toDouble() }
            .getOrNull()?.let { (date, v) -> daily[date] = v }
        }
      }

      val values = DoubleArray(days) { i -> daily[from.plusDays(i.toLong())] ?: 0.0 }
      val total = values.sum()

      rv.setTextViewText(R.id.chart_title, if (isMonth) "Chi tháng" else "Chi tuần")
      rv.setTextViewText(R.id.chart_total, if (hide) "••••••" else fmt.format(total))

      val opts = mgr.getAppWidgetOptions(id)
      val wDp = opts.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 250).coerceAtLeast(160)
      val hDp = opts.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 260).coerceAtLeast(160)
      val important = importantLine(d.getString("important", "") ?: "", now)
      val chartDp = (hDp - OTHER_CONTENT_DP - if (important != null) IMPORTANT_DP else 0).coerceIn(52, 130)
      rv.setImageViewBitmap(
        R.id.chart,
        drawChart(dp(context, wDp - 32), dp(context, chartDp), values, from, isMonth, hide),
      )

      rv.setTextViewText(R.id.month_label, d.getString("month_label", "Tháng này") ?: "Tháng này")
      rv.setTextViewText(R.id.expense, d.getString("month_expense", "0 ₫") ?: "0 ₫")
      rv.setTextViewText(R.id.income, d.getString("month_income", "0 ₫") ?: "0 ₫")

      val loveStart = d.getString("love_start", "") ?: ""
      if (loveStart.isEmpty()) {
        rv.setViewVisibility(R.id.love, View.GONE)
      } else {
        val loveDays = runCatching { ChronoUnit.DAYS.between(LocalDate.parse(loveStart), now) }.getOrNull()
        if (loveDays == null || loveDays < 0) rv.setViewVisibility(R.id.love, View.GONE)
        else {
          rv.setViewVisibility(R.id.love, View.VISIBLE)
          rv.setTextViewText(R.id.love, "♥ $loveDays ngày")
        }
      }

      if (important == null) rv.setViewVisibility(R.id.important, View.GONE)
      else {
        rv.setViewVisibility(R.id.important, View.VISIBLE)
        rv.setTextViewText(R.id.important, important)
      }

      val events = d.getString("events", "") ?: ""
      val lines = events.lines().filter { it.isNotEmpty() }
      rv.setTextViewText(
        R.id.events,
        if (lines.isEmpty()) "Không có sự kiện" else lines.take(4).joinToString("\n") { "• $it" },
      )

      rv.setOnClickPendingIntent(R.id.seg_week, periodIntent(context))
      rv.setOnClickPendingIntent(R.id.seg_month, periodIntent(context))
      rv.setOnClickPendingIntent(R.id.add_expense, launch(context, WidgetActionCodes.uriFor("expense"), 1))
      rv.setOnClickPendingIntent(R.id.add_income, launch(context, WidgetActionCodes.uriFor("income"), 2))
      rv.setOnClickPendingIntent(R.id.widget_root, launch(context, WidgetActionCodes.uriFor("home"), 3))
      mgr.updateAppWidget(id, rv)
    }

    private fun drawChart(w: Int, h: Int, values: DoubleArray, from: LocalDate, isMonth: Boolean, hide: Boolean): Bitmap {
      val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
      val c = Canvas(bmp)
      val n = values.size
      if (n == 0) return bmp

      val labelH = 28f
      val topPad = 8f
      val chartH = (h - labelH - topPad).coerceAtLeast(24f)
      val maxV = values.maxOrNull()?.takeIf { it > 0 } ?: 1.0
      val slot = w.toFloat() / n
      val barW = (slot * if (isMonth) 0.62f else 0.50f).coerceIn(4f, 44f)
      val radius = min(barW / 2f, 12f)

      val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0x1A6B1D3B }
      val barPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0xFF6B1D3B.toInt() }
      val peakPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0xFFA32957.toInt() }
      val labelPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = 0xFF7D6E6B.toInt()
        textSize = 20f
        textAlign = Paint.Align.CENTER
      }

      val step = if (isMonth) 5 else 1
      val dows = arrayOf("", "T2", "T3", "T4", "T5", "T6", "T7", "CN")
      val baseY = topPad + chartH

      for (i in 0 until n) {
        val x = i * slot + slot / 2f
        val left = x - barW / 2f
        c.drawRoundRect(RectF(left, topPad, left + barW, baseY), radius, radius, bgPaint)

        val v = values[i]
        if (!hide && v > 0) {
          val bh = (v / maxV * chartH).toFloat().coerceAtLeast(barW)
          c.drawRoundRect(RectF(left, baseY - bh, left + barW, baseY), radius, radius, if (v == maxV) peakPaint else barPaint)
        }

        val d = from.plusDays(i.toLong())
        val show = !isMonth || i == 0 || i == n - 1 || d.dayOfMonth % step == 0
        if (show) {
          val txt = if (isMonth) "${d.dayOfMonth}" else dows[d.dayOfWeek.value]
          c.drawText(txt, x, h - 5f, labelPaint)
        }
      }
      return bmp
    }

    // Action của plugin home_widget: chỉ intent mang action này mới tới Dart (initiallyLaunchedFromHomeWidget / widgetClicked).
    // ACTION_VIEW bị plugin bỏ qua (deep link mặc định của Flutter cũng đã tắt) → bấm widget chỉ mở trang chủ.
    internal fun launch(context: Context, uri: String, code: Int): PendingIntent {
      val i = Intent(HomeWidgetLaunchIntent.HOME_WIDGET_LAUNCH_ACTION, Uri.parse(uri), context, MainActivity::class.java).apply {
        flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
      }
      return PendingIntent.getActivity(context, code, i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    private fun periodIntent(context: Context): PendingIntent {
      val i = Intent(context, LHTWidgetProvider::class.java).apply { action = ACTION_PERIOD }
      return PendingIntent.getBroadcast(context, 4, i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    internal fun dp(context: Context, v: Int) =
      TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v.toFloat(), context.resources.displayMetrics).roundToInt()

    private fun weekRange(now: LocalDate, firstDow: DayOfWeek): Pair<LocalDate, LocalDate> {
      val from = now.with(TemporalAdjusters.previousOrSame(firstDow))
      return from to from.plusDays(6)
    }

    private fun monthRange(now: LocalDate, startDay: Int): Pair<LocalDate, LocalDate> {
      val clamped = startDay.coerceAtMost(now.lengthOfMonth())
      val from = if (now.dayOfMonth >= clamped) now.withDayOfMonth(clamped)
      else now.minusMonths(1).let { it.withDayOfMonth(startDay.coerceAtMost(it.lengthOfMonth())) }
      val next = from.plusMonths(1)
      val nextClamped = next.withDayOfMonth(startDay.coerceAtMost(next.lengthOfMonth()))
      return from to nextClamped.minusDays(1)
    }

    private fun importantLine(raw: String, now: LocalDate): String? {
      if (raw.isEmpty()) return null
      val p = raw.split('|')
      if (p.size < 2) return null
      val days = runCatching { ChronoUnit.DAYS.between(now, LocalDate.parse(p[0])) }.getOrNull() ?: return null
      val whenTxt = when {
        days == 0L -> "hôm nay"
        days == 1L -> "ngày mai"
        days > 1L -> "còn $days ngày"
        else -> return null
      }
      return "★ ${p[1]} · $whenTxt"
    }

    private class MoneyFmt(val symbol: String, val before: Boolean, decimals: Int) {
      private val nf = DecimalFormat().apply {
        decimalFormatSymbols = DecimalFormatSymbols().apply {
          groupingSeparator = '.'
          decimalSeparator = ','
        }
        isGroupingUsed = true
        maximumFractionDigits = decimals.coerceIn(0, 4)
        minimumFractionDigits = 0
      }

      fun format(v: Double): String {
        val n = nf.format(v)
        return if (before) "$symbol$n" else "$n $symbol"
      }
    }
  }
}
