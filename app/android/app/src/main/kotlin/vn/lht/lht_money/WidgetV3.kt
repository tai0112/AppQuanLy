package vn.lht.lht_money

import android.appwidget.AppWidgetManager
import android.content.Context
import android.graphics.Bitmap
import android.util.TypedValue
import android.view.View
import android.widget.RemoteViews
import org.json.JSONArray
import org.json.JSONObject
import java.net.URLEncoder
import java.time.LocalDate

/** Một thao tác widget: đường dẫn sau `lhtmoney://`, query cố định, nhãn ngắn. */
internal data class WidgetRoute(
  val path: String,
  val query: Map<String, String>,
  val label: String,
  val needsJar: Boolean = false,
  val button: Boolean = true,
)

/**
 * Bản sao danh mục thao tác của Dart (lib/data/widget_actions.dart `WidgetActions.all`) — test/widget_android_parity_test.dart
 * so khớp ID, đường dẫn, query, nhãn và cách dựng URI. KHÔNG đổi ID đã phát hành, chỉ thêm mới.
 *
 * [uriFor] dựng URI y hệt `WidgetActions.uriFor`: `lhtmoney://<host>/<path>?<query sắp theo khoá>&homeWidget`.
 * Mọi điểm chạm Android mở app qua `HomeWidgetLaunchIntent.HOME_WIDGET_LAUNCH_ACTION` với URI này.
 */
internal object WidgetActionCodes {
  const val SCHEME = "lhtmoney"
  const val MARKER = "homeWidget"

  val ROUTES: Map<String, WidgetRoute> = linkedMapOf(
    "expense" to WidgetRoute("tx/add", mapOf("type" to "1"), "Thêm chi"),
    "income" to WidgetRoute("tx/add", mapOf("type" to "2"), "Thêm thu"),
    "camera" to WidgetRoute("tx/camera", mapOf(), "Chụp đơn"),
    "scan" to WidgetRoute("tx/scan", mapOf(), "Từ ảnh"),
    "quickVoice" to WidgetRoute("tx/quick-voice", mapOf(), "Nói để nhập"),
    "quickText" to WidgetRoute("tx/quick-text", mapOf(), "Gõ nhanh"),
    "transactions" to WidgetRoute("tx/list", mapOf(), "Giao dịch"),
    "stats" to WidgetRoute("stats", mapOf(), "Thống kê"),
    "accounts" to WidgetRoute("accounts", mapOf(), "Số dư"),
    "budgets" to WidgetRoute("budgets", mapOf(), "Ngân sách"),
    "jars" to WidgetRoute("jars", mapOf(), "Hũ"),
    "jarDetail" to WidgetRoute("jars/detail", mapOf(), "Chi tiết hũ", needsJar = true, button = false),
    "jarDeposit" to WidgetRoute("jars/deposit", mapOf(), "Nạp hũ", needsJar = true),
    "debts" to WidgetRoute("debts", mapOf(), "Khoản nợ"),
    "rental" to WidgetRoute("rental", mapOf(), "Cho thuê"),
    "event" to WidgetRoute("schedule/add", mapOf(), "Thêm lịch"),
    "schedule" to WidgetRoute("schedule/open", mapOf(), "Lịch"),
    "important" to WidgetRoute("important", mapOf(), "Ngày quan trọng"),
    "love" to WidgetRoute("love", mapOf(), "Ngày yêu"),
    "weather" to WidgetRoute("weather", mapOf(), "Thời tiết"),
    "grocery" to WidgetRoute("grocery", mapOf(), "Đi chợ"),
    "reminders" to WidgetRoute("reminders", mapOf(), "Nhắc việc"),
    "chat" to WidgetRoute("chat", mapOf(), "Tin nhắn"),
    "notifications" to WidgetRoute("notifications", mapOf(), "Thông báo"),
    "feed" to WidgetRoute("feed", mapOf(), "Bảng tin"),
    "compose" to WidgetRoute("feed/compose", mapOf(), "Đăng bài"),
    "home" to WidgetRoute("home", mapOf(), "Tổng quan"),
  )

  /** Mặc định khi danh sách nút thiếu / rỗng (khớp WidgetActions.legacyQuickIds). */
  val LEGACY_IDS = listOf("income", "expense", "scan", "event")

  /** Vùng chạm gán được (khớp WidgetSlot). */
  val SLOTS = listOf("main", "balance", "expense", "income", "date", "weather", "love", "agenda")

  /** `quickAction` cũ của profile → ID (khớp WidgetActions.legacyQuickAction). */
  fun legacy(v: String?): String = when (v) {
    "income" -> "income"
    "scan" -> "scan"
    "event", "schedule" -> "event"
    "camera" -> "camera"
    else -> "expense"
  }

  private fun enc(s: String): String = URLEncoder.encode(s, "UTF-8")

  /** URI chuẩn — khớp WidgetActions.uriFor (Dart) và WidgetActionCode.url (Swift). ID lạ → Tổng quan. */
  fun uriFor(id: String, jarId: String? = null): String {
    val r = ROUTES[id] ?: ROUTES.getValue("home")
    val q = LinkedHashMap(r.query)
    if (r.needsJar && !jarId.isNullOrEmpty()) q["id"] = jarId
    val parts = q.keys.sorted().map { "${enc(it)}=${enc(q.getValue(it))}" } + MARKER
    val slash = r.path.indexOf('/')
    val host = if (slash < 0) r.path else r.path.substring(0, slash)
    val path = if (slash < 0) "" else r.path.substring(slash)
    return "$SCHEME://$host$path?${parts.joinToString("&")}"
  }

  /** Lọc ID đã lưu: bỏ ID lạ / trùng / không phải nút, giữ thứ tự; rỗng → LEGACY_IDS (khớp sanitizeIds). */
  fun sanitize(raw: JSONArray?, max: Int): List<String> {
    val out = mutableListOf<String>()
    if (raw != null) {
      for (i in 0 until raw.length()) {
        val v = raw.opt(i) as? String ?: continue
        val r = ROUTES[v] ?: continue
        if (!r.button || out.contains(v)) continue
        out.add(v)
        if (out.size >= max) break
      }
    }
    return if (out.isEmpty()) LEGACY_IDS.take(max) else out
  }
}

/** Cấu hình hai khối dùng chung của MỘT cỡ — bản sao WidgetSizeConfig (Dart) / WidgetSizeConfigData (Swift). */
internal data class WidgetSizeCfg(
  val showQuickActions: Boolean,
  val quickActionIds: List<String>,
  val quickPlacement: String,
  val showMoneyBlock: Boolean,
  val showBalance: Boolean,
  val moneyMetric: String,
  val tapActionBySlot: Map<String, String>,
  val defaultAction: String?,
  val kind: String?,
  val incomeFirst: Boolean,
  val compactMoney: Boolean,
  val buttonLabels: Map<String, String>,
  val buttonIcons: Map<String, String>,
  val moneyPeriod: String,
  val sectionOrder: List<String>?,
  val options: Map<String, Any>,
) {
  fun flag(key: String): Boolean = (options[key] as? Boolean) ?: (OPTION_DEFAULTS[key] as? Boolean) ?: false
  fun choice(key: String): String = (options[key] as? String) ?: (OPTION_DEFAULTS[key] as? String) ?: ""

  val defaultSectionOrder: List<String>
    get() = if (quickPlacement == "above") listOf("date", "weather", "love", "agenda", "quick", "money") else SECTIONS

  val effectiveSectionOrder: List<String> get() = sectionOrder ?: defaultSectionOrder

  companion object {
    val PERIODS = listOf("month", "week", "today", "year")
    val SECTIONS = listOf("date", "weather", "love", "agenda", "money", "quick")

    /** Mặc định tuỳ chọn theo loại mà Android dùng (khớp WidgetOptions.all bên Dart — test so khớp). */
    val OPTION_DEFAULTS: Map<String, Any> = mapOf(
      "overview.agenda" to true,
      "finance.net" to false,
      "finance.chart" to true,
      "schedule.time" to true,
      "schedule.titles" to true,
      "schedule.lines" to "3",
      "weather.temp" to true,
      "weather.cond" to true,
      "weather.minMax" to false,
      "love.name" to true,
      "love.milestone" to true,
      "streak.longest" to true,
      "streak.today" to true,
      "streak.compose" to false,
      "jars.progress" to true,
      "jars.target" to true,
      "jars.remaining" to false,
      "jars.deposit" to true,
      "quick.layout" to "auto",
      "quick.labels" to true,
    )

    /** Giao diện trước khi nâng cấp (profile thiếu `sizes`) — khớp WidgetSizeConfig.legacy. */
    fun legacy(kind: String, small: Boolean, quickAction: String): WidgetSizeCfg {
      val base = WidgetSizeCfg(
        showQuickActions = false,
        quickActionIds = WidgetActionCodes.LEGACY_IDS,
        quickPlacement = "below",
        showMoneyBlock = false,
        showBalance = false,
        moneyMetric = if (small) "expense" else "both",
        tapActionBySlot = emptyMap(),
        defaultAction = null,
        kind = null,
        incomeFirst = false,
        compactMoney = false,
        buttonLabels = emptyMap(),
        buttonIcons = emptyMap(),
        moneyPeriod = "month",
        sectionOrder = null,
        options = emptyMap(),
      )
      return when (kind) {
        "overview" -> base.copy(showMoneyBlock = true)
        "finance" -> base.copy(showMoneyBlock = true, showBalance = !small, moneyMetric = if (small) "balance" else "both")
        "quickActions" -> base.copy(
          showQuickActions = true,
          moneyMetric = "both",
          defaultAction = if (small) WidgetActionCodes.legacy(quickAction) else null,
        )
        else -> base
      }
    }

    private fun sanitizeOrder(raw: JSONArray): List<String> {
      val out = mutableListOf<String>()
      for (i in 0 until raw.length()) {
        val v = raw.opt(i) as? String ?: continue
        if (SECTIONS.contains(v) && !out.contains(v)) out.add(v)
      }
      for (v in SECTIONS) if (!out.contains(v)) out.add(v)
      return out
    }

    /** Đọc một cỡ; thiếu khoá → [base]. "Chỉ số dư" cũ ở vừa/lớn → showBalance=true, showMoneyBlock=false (khớp fromJson). */
    fun parse(m: JSONObject, small: Boolean, base: WidgetSizeCfg, perSize: Boolean): WidgetSizeCfg {
      var metric = if (m.opt("moneyMetric") is String) m.getString("moneyMetric") else base.moneyMetric
      var showMoney = if (m.opt("showMoneyBlock") is Boolean) m.getBoolean("showMoneyBlock") else base.showMoneyBlock
      var showBalance = if (m.opt("showBalance") is Boolean) m.getBoolean("showBalance") else base.showBalance
      if (small && metric == "balance" && m.opt("showMoneyBlock") !is Boolean) showMoney = true
      if (!small && metric == "balance") {
        if (m.opt("showBalance") !is Boolean) showBalance = true
        showMoney = false
        metric = "both"
      }
      val allowed = if (small) listOf("expense", "income", "balance") else listOf("both", "expense", "income")
      if (!allowed.contains(metric)) metric = allowed.first()
      val slots = LinkedHashMap<String, String>()
      val rawSlots = m.optJSONObject("tapActionBySlot")
      if (rawSlots != null) {
        for (k in rawSlots.keys()) {
          val v = rawSlots.opt(k) as? String ?: continue
          if (WidgetActionCodes.SLOTS.contains(k) && WidgetActionCodes.ROUTES.containsKey(v)) slots[k] = v
        }
      }
      val labels = LinkedHashMap<String, String>()
      val rawLabels = m.optJSONObject("buttonLabels")
      if (rawLabels != null) {
        for (k in rawLabels.keys()) {
          val v = (rawLabels.opt(k) as? String)?.replace(Regex("[\\r\\n\\t]+"), " ")?.trim() ?: continue
          if (WidgetActionCodes.ROUTES.containsKey(k) && v.isNotEmpty()) labels[k] = v.take(12)
        }
      }
      // Biểu tượng tuỳ chỉnh: chỉ giữ thao tác có thật + biểu tượng có trong bộ tuyển chọn (khớp Swift buttonIcons).
      val icons = LinkedHashMap<String, String>()
      val rawIcons = m.optJSONObject("buttonIcons")
      if (rawIcons != null) {
        for (k in rawIcons.keys()) {
          val v = rawIcons.opt(k) as? String ?: continue
          if (WidgetActionCodes.ROUTES.containsKey(k) && WidgetIconRes.ICONS.containsKey(v)) icons[k] = v
        }
      }
      val opts = LinkedHashMap<String, Any>()
      val rawOpts = m.optJSONObject("options")
      if (rawOpts != null) for (k in rawOpts.keys()) rawOpts.opt(k)?.let { if (it is Boolean || it is String) opts[k] = it }
      val def = m.opt("defaultAction") as? String
      val rawKind = m.opt("kind") as? String
      val period = m.opt("moneyPeriod") as? String
      val maxButtons = if (small) 1 else 8
      return WidgetSizeCfg(
        showQuickActions = if (m.opt("showQuickActions") is Boolean) m.getBoolean("showQuickActions") else base.showQuickActions,
        quickActionIds = if (m.opt("quickActionIds") is JSONArray) WidgetActionCodes.sanitize(m.getJSONArray("quickActionIds"), maxButtons) else base.quickActionIds,
        quickPlacement = if (m.has("quickPlacement")) (if (m.opt("quickPlacement") == "above") "above" else "below") else base.quickPlacement,
        showMoneyBlock = showMoney,
        showBalance = if (small) false else showBalance,
        moneyMetric = metric,
        tapActionBySlot = if (rawSlots != null) slots else base.tapActionBySlot,
        defaultAction = if (def != null && WidgetActionCodes.ROUTES.containsKey(def)) def else (if (m.has("defaultAction")) null else base.defaultAction),
        kind = if (perSize && rawKind != null && KINDS.contains(rawKind)) rawKind else null,
        incomeFirst = if (m.opt("incomeFirst") is Boolean) m.getBoolean("incomeFirst") else base.incomeFirst,
        compactMoney = if (m.opt("compactMoney") is Boolean) m.getBoolean("compactMoney") else base.compactMoney,
        buttonLabels = if (rawLabels != null) labels else base.buttonLabels,
        buttonIcons = if (rawIcons != null) icons else base.buttonIcons,
        moneyPeriod = if (m.has("moneyPeriod")) (if (period != null && PERIODS.contains(period)) period else "month") else base.moneyPeriod,
        sectionOrder = (m.opt("sectionOrder") as? JSONArray)?.let { sanitizeOrder(it) } ?: base.sectionOrder,
        options = if (rawOpts != null) opts else base.options,
      )
    }

    val KINDS = listOf("overview", "finance", "schedule", "love", "weather", "streak", "jars", "quickActions")

    /** Cấu hình hiệu lực của [sizeKey] (small|medium|large) cho profile — khớp WidgetProfile.sizeConfig. */
    fun of(profile: JSONObject, sizeKey: String): WidgetSizeCfg {
      val kind = profile.optString("kind", "overview")
      val quickAction = profile.optString("quickAction", "expense")
      val small = sizeKey == "small"
      val base = legacy(kind, small, quickAction)
      val sizes = profile.optJSONObject("sizes")
      if (sizes != null) {
        val m = sizes.optJSONObject(sizeKey) ?: return base
        return parse(m, small, base, perSize = true)
      }
      if (profile.opt("moneyMetric") is String || profile.opt("showBalance") is Boolean || profile.opt("quickActionIds") is JSONArray) {
        return parse(profile, small, base, perSize = false)
      }
      return base
    }
  }
}

/**
 * Bố cục V3 cho Android trong giới hạn RemoteViews: vùng chính (theo loại của cỡ) + cụm tiền (số dư + thẻ thu/chi theo
 * showBalance / showMoneyBlock / moneyMetric / moneyPeriod) + hàng nút đã chọn đúng thứ tự (tối đa 4 cột, lớn 2 hàng).
 * Ghép động bằng RemoteViews.addView. Quy tắc khớp resolveWidgetLayout (Dart): thiếu số liệu → "Chưa đồng bộ" (không 0),
 * ẩn tiền / riêng tư che cả ba giá trị, chức năng tắt → bỏ nút & vùng chạm về đích mặc định.
 * Nút có biểu tượng vector (mặc định theo thao tác, `buttonIcons` thay thế) tô màu accent. Biểu đồ (WidgetCharts): Tài chính nhỏ
 * = đường xu hướng số dư, Tài chính lớn = cột chi 7 ngày, Hũ = thanh tiến độ — ẩn khi che tiền / riêng tư / thiếu dữ liệu.
 */
internal object WidgetV3 {
  private const val MASK = "••••••"
  private const val NOT_SYNCED = "Chưa đồng bộ"
  private val WEEKDAYS = arrayOf("Thứ Hai", "Thứ Ba", "Thứ Tư", "Thứ Năm", "Thứ Sáu", "Thứ Bảy", "Chủ nhật")

  /** Profile đã có cấu hình V3 (đã lưu từ trình chỉnh sửa, hoặc bản trung gian có khoá phẳng). */
  fun applies(profile: JSONObject): Boolean =
    profile.optJSONObject("sizes") != null || profile.opt("moneyMetric") is String || profile.opt("showBalance") is Boolean ||
      profile.opt("quickActionIds") is JSONArray

  private class Tap(val actionId: String, val jarId: String? = null) {
    val uri: String get() = WidgetActionCodes.uriFor(actionId, jarId)
  }

  private class Amount(val label: String, val value: String, val slot: String, val tap: Tap)

  fun render(
    context: Context,
    mgr: AppWidgetManager,
    id: Int,
    root: JSONObject,
    profile: JSONObject,
    theme: LHTWidgetProvider.ThemeSpec,
    wSize: LHTWidgetProvider.WSize,
    dims: Pair<Int, Int>,
  ) {
    val small = wSize == LHTWidgetProvider.WSize.SMALL
    val large = wSize == LHTWidgetProvider.WSize.LARGE
    val sizeKey = if (small) "small" else if (large) "large" else "medium"
    val c = WidgetSizeCfg.of(profile, sizeKey)
    val kind = c.kind ?: profile.optString("kind", "overview")
    val privacy = profile.optBoolean("privacyMode", false)
    val masked = root.optBoolean("globalHideMoney", false) || profile.optBoolean("hideMoney", false) || privacy
    val disabled = mutableSetOf<String>()
    root.optJSONArray("disabledActions")?.let { a -> for (i in 0 until a.length()) (a.opt(i) as? String)?.let { disabled.add(it) } }
    val jarsArr = root.optJSONArray("jars") ?: JSONArray()
    val jarIds = (0 until jarsArr.length()).mapNotNull { jarsArr.optJSONObject(it)?.optString("id")?.ifBlank { null } }
    val profileJar = profile.optString("jarId", "").ifBlank { null }
    val today = LocalDate.now()
    val todayKey = today.toString()
    var code = 10
    fun pi(t: Tap) = LHTWidgetProvider.launch(context, t.uri, id * 100 + (code++).coerceAtMost(99))

    // ── Đích chạm (khớp resolveWidgetLayout) ──
    fun tapFor(aid: String): Tap {
      val r = WidgetActionCodes.ROUTES.getValue(aid)
      if (!r.needsJar) return Tap(aid)
      val jid = profileJar ?: jarIds.firstOrNull()
      return if (jid != null && jarIds.contains(jid)) Tap(aid, jid) else Tap("jars") // hũ thiếu / đã xoá → danh sách hũ
    }
    fun tryTap(aid: String?): Tap? {
      if (aid == null || disabled.contains(aid) || !WidgetActionCodes.ROUTES.containsKey(aid)) return null
      val t = tapFor(aid)
      return if (disabled.contains(t.actionId)) null else t
    }
    var primary = when (kind) {
      "finance" -> Tap("transactions")
      "schedule" -> Tap("schedule")
      "love" -> Tap("love")
      "weather" -> Tap("weather")
      "streak" -> Tap("feed")
      "jars" -> (profileJar ?: jarIds.firstOrNull())?.let { Tap("jarDetail", it) } ?: Tap("jars")
      "quickActions" -> if (small) Tap(WidgetActionCodes.legacy(profile.optString("quickAction", "expense"))) else Tap("home")
      else -> Tap("home")
    }
    if (disabled.contains(primary.actionId)) primary = Tap("home")
    val background = tryTap(c.defaultAction) ?: primary
    fun slotTap(slot: String, fallback: Tap): Tap = if (small) background else (tryTap(c.tapActionBySlot[slot]) ?: fallback)
    val mainTap = slotTap("main", background)

    val rv = RemoteViews(context.packageName, R.layout.lht_widget_v3)
    val bgW = LHTWidgetProvider.dp(context, dims.first).coerceAtLeast(240)
    val bgH = LHTWidgetProvider.dp(context, dims.second).coerceAtLeast(200)
    rv.setImageViewBitmap(R.id.bg_image, LHTWidgetProvider.drawThemeCanvas(bgW, bgH, theme, wSize))
    rv.removeAllViews(R.id.v3_content)
    rv.setOnClickPendingIntent(R.id.widget_root, pi(background))
    val cardBg = if (theme.isDark) R.drawable.lht_w_card_dark else R.drawable.lht_w_card_light

    // ── Số tiền (tháng = số liệu cũ; kỳ khác đọc `periods`; quá kỳ / thiếu → "Chưa đồng bộ") ──
    val ov = root.optJSONObject("overview") ?: JSONObject()
    val monthEnd = ov.optString("monthEnd", "")
    val monthStale = monthEnd.isNotEmpty() && todayKey >= monthEnd
    val monthLabel = ov.optString("monthLabel", "Tháng ${today.monthValue}")
    val period = c.moneyPeriod
    val pd: JSONObject? = if (period == "month") null else root.optJSONObject("periods")?.optJSONObject(period)?.takeIf {
      val from = it.optString("from", "")
      val until = it.optString("until", "")
      from.isEmpty() || until.isEmpty() || (todayKey >= from && todayKey < until)
    }
    val periodLabel = when (period) {
      "month" -> monthLabel
      else -> pd?.optString("label", "")?.ifBlank { null } ?: when (period) {
        "week" -> "Tuần này"
        "today" -> "Hôm nay"
        else -> "Năm nay"
      }
    }
    fun str(o: JSONObject?, k: String): String? = o?.opt(k)?.let { it as? String }?.ifBlank { null }
    // Tháng: số liệu `overview` (sang tháng mới khi app chưa mở → thiếu, không hiện 0); kỳ khác: `periods.<kỳ>`.
    fun pickPeriod(month: String?, monthShort: String?, other: String?, otherShort: String?): Pair<String?, String?> =
      if (period == "month") (if (monthStale) null else month) to (if (monthStale) null else monthShort) else other to otherShort
    fun moneyValue(slot: String): String {
      if (masked) return MASK
      val (full, short) = when (slot) {
        "balance" -> (if (ov.optBoolean("balanceKnown", true)) str(ov, "totalBalance") else null) to str(ov, "totalBalanceShort")
        "expense" -> pickPeriod(str(ov, "monthExpense"), str(ov, "monthExpenseShort"), str(pd, "expense"), str(pd, "expenseShort"))
        else -> pickPeriod(str(ov, "monthIncome"), str(ov, "monthIncomeShort"), str(pd, "income"), str(pd, "incomeShort"))
      }
      if (full == null) return NOT_SYNCED
      return if (c.compactMoney && short != null) short else full
    }
    fun amount(slot: String): Amount {
      val label = when (slot) {
        "balance" -> "Số dư hiện tại"
        "expense" -> "Chi ${periodLabel.lowercase()}"
        else -> "Thu ${periodLabel.lowercase()}"
      }
      val fallback = if (slot == "balance" && kind != "finance") (tryTap("accounts") ?: background) else background
      return Amount(label, moneyValue(slot), slot, slotTap(slot, fallback))
    }
    var balance: Amount? = null
    val cards = mutableListOf<Amount>()
    if (small) {
      if (c.showMoneyBlock) {
        when (c.moneyMetric) {
          "balance" -> balance = amount("balance")
          "income" -> cards.add(amount("income"))
          else -> cards.add(amount("expense"))
        }
      }
    } else {
      if (c.showBalance) balance = amount("balance")
      if (c.showMoneyBlock) {
        if (c.moneyMetric != "income") cards.add(amount("expense"))
        if (c.moneyMetric != "expense") cards.add(amount("income"))
        if (c.incomeFirst && cards.size == 2) cards.add(0, cards.removeAt(1))
      }
    }
    val moneyInMain = kind == "finance"
    val hasCluster = balance != null || cards.isNotEmpty()

    // ── Hàng nút (bỏ chức năng tắt) ──
    val wanted = if (!c.showQuickActions || small) emptyList() else WidgetActionCodes.sanitize(JSONArray(c.quickActionIds), if (large) 8 else 4)
    val buttons = wanted.mapNotNull { a -> tryTap(a)?.let { a to it } }
    var columns = if (buttons.isEmpty()) 0 else minOf(4, buttons.size)
    if (kind == "quickActions" && large && buttons.size <= 4) {
      val layout = c.choice("quick.layout")
      if (layout == "grid" && buttons.size > 2) columns = 2 else if (layout == "auto" && !hasCluster) columns = if (buttons.size < 2) buttons.size else 2
    }

    // ── Vùng chính ──
    val compact = !small && !large &&
      ((hasCluster && !moneyInMain && buttons.isNotEmpty()) || (c.showMoneyBlock && c.showBalance) || (moneyInMain && buttons.isNotEmpty()))
    val dateLine = "${WEEKDAYS[today.dayOfWeek.value - 1]} · ${today.dayOfMonth}/${today.monthValue}"
    val sched = root.optJSONObject("schedule") ?: JSONObject()
    val events = (sched.optString("events", "")).split("\n").mapNotNull { line ->
      val p = line.split("|", limit = 3)
      if (p.size == 3 && p[0] == todayKey) p[1].trim() to p[2].trim() else null
    }.sortedBy { it.first }
    val showTime = kind != "schedule" || c.flag("schedule.time")
    val showTitle = !privacy && (kind != "schedule" || c.flag("schedule.titles"))
    val eventLines = events.map { e -> listOfNotNull(if (showTime) e.first else null, if (showTitle) e.second else "Có lịch trình").joinToString(" · ") }
    var headline: String
    var detail: String? = null
    var placeholder: String? = null
    val extras = mutableListOf<String>()
    var agenda = emptyList<String>()
    val love = root.optJSONObject("love") ?: JSONObject()
    val loveDays = love.optInt("days", 0)
    val weather = root.optJSONObject("weather")
    val streak = root.optJSONObject("streak")
    var jarProgress: Double? = null // tỉ lệ hũ đã chọn (0–1) cho thanh tiến độ; null = không vẽ
    when (kind) {
      "finance" -> {
        headline = "Tài chính · $periodLabel"
        if (!small && c.flag("finance.net")) {
          val fin = root.optJSONObject("finance")
          val (net, netShort) = pickPeriod(str(fin, "monthNet"), str(fin, "monthNetShort"), str(pd, "net"), str(pd, "netShort"))
          val what = if (period == "month") "tháng" else periodLabel.lowercase()
          extras.add("Chênh lệch $what: ${if (masked) MASK else ((if (c.compactMoney) netShort else null) ?: net ?: NOT_SYNCED)}")
        }
      }
      "schedule" -> {
        headline = if (small) dateLine else "Lịch hôm nay · ${today.dayOfMonth}/${today.monthValue}"
        agenda = eventLines.ifEmpty { listOf("Không có lịch trình hôm nay") }
      }
      "love" -> {
        headline = if (loveDays > 0) "♥ $loveDays ngày" else "Ngày yêu"
        val partner = love.optString("partnerName", "")
        detail = if (privacy || !c.flag("love.name") || partner.isBlank()) "Bên nhau" else partner
        val ms = love.optString("nextMilestone", "")
        if (large && c.flag("love.milestone") && ms.isNotBlank()) extras.add("$ms · còn ${love.optInt("nextMilestoneDays", 0)} ngày")
        if (loveDays <= 0) placeholder = "Chưa đặt ngày bắt đầu"
      }
      "weather" -> {
        val label = if (privacy) "Thời tiết" else (weather?.optString("label", "")?.ifBlank { null } ?: "Thời tiết")
        val temp = weather?.optString("temp", "")?.ifBlank { null }
        headline = if (temp == null || !c.flag("weather.temp")) label else "$temp · $label"
        detail = listOfNotNull(
          if (c.flag("weather.cond")) weather?.optString("cond", "")?.ifBlank { null } else null,
          if (c.flag("weather.minMax")) weather?.optString("minMax", "")?.ifBlank { null } else null,
        ).joinToString(" · ").ifBlank { null }
        if (weather == null) placeholder = "Chưa có thời tiết — mở LinTin để cập nhật"
      }
      "streak" -> {
        headline = if (streak == null) "Chuỗi tin bài" else "🔥 ${streak.optInt("currentDays", 0)} ngày liên tiếp"
        detail = if (streak == null || !c.flag("streak.longest")) null else "Kỷ lục ${streak.optInt("longestDays", 0)} ngày"
        if (!small && streak != null && c.flag("streak.today")) extras.add(if (streak.optBoolean("postedToday", false)) "✓ Đã đăng hôm nay" else "• Hôm nay chưa đăng")
        if (streak == null) placeholder = "Chưa đồng bộ chuỗi tin bài"
      }
      "jars" -> {
        var jar: JSONObject? = null
        for (i in 0 until jarsArr.length()) {
          val j = jarsArr.optJSONObject(i) ?: continue
          if (j.optString("id") == profileJar) jar = j
        }
        if (jar == null && profileJar == null && jarsArr.length() > 0) jar = jarsArr.optJSONObject(0)
        if (jar == null) {
          headline = "Hũ tiết kiệm"
          placeholder = if (jarsArr.length() == 0) "Chưa có hũ tiết kiệm" else "Hũ đã chọn không còn — chọn lại trong Cài đặt → Widget"
        } else {
          val pct = jar.optInt("pctInt", 0)
          // Tỉ lệ % không phải số tiền (dòng phụ vẫn hiện "Đã đạt x%" khi che tiền) → vẽ như Swift ProgressView.
          if (jar.optBoolean("hasTarget", false) && c.flag("jars.progress") && jar.opt("pct") is Number) jarProgress = jar.optDouble("pct", 0.0)
          headline = if (privacy) "Hũ tiết kiệm" else "Hũ · ${jar.optString("name", "Hũ")}"
          detail = if (masked) "Đã đạt $pct% mục tiêu" else "${jar.optString("savedText", "")} · $pct%"
          if (!small && jar.optBoolean("hasTarget", false)) {
            if (c.flag("jars.target")) extras.add("Mục tiêu ${if (masked) MASK else jar.optString("targetText", "")}")
            if (c.flag("jars.remaining")) extras.add("Còn thiếu ${if (masked) MASK else jar.optString("remainingText", "")}")
          }
        }
      }
      "quickActions" -> headline = "Nhập nhanh"
      else -> {
        headline = if (small) "${today.dayOfMonth}/${today.monthValue}" else dateLine
        if (c.flag("overview.agenda")) agenda = eventLines.ifEmpty { listOf("Hôm nay trống lịch") }
      }
    }
    var agendaLimit = if (small) 0 else if (large) (if (kind == "schedule") (c.choice("schedule.lines").toIntOrNull() ?: 3) else 3) else 1
    var extraLimit = if (small) 0 else if (large) 3 else 1
    if (compact) {
      jarProgress = null
      agendaLimit = 0
      extraLimit = 0
      detail = null
    } else if (large && buttons.size > 4 && hasCluster) {
      agendaLimit = 1
      extraLimit = 1
    }
    if (small) detail = null
    if (agenda.size > agendaLimit) {
      val more = agenda.size - agendaLimit
      agenda = if (agendaLimit == 0) emptyList() else agenda.take(agendaLimit - 1) + "${agenda[agendaLimit - 1]} · +$more"
    }
    val shownExtras = extras.take(extraLimit)

    // Âm lịch (Tổng hợp / Lịch trình; showLunar thiếu → kế thừa lunar.showHome / showSchedule).
    val lunarRoot = root.optJSONObject("lunar")
    val lunar: String? = if (kind != "overview" && kind != "schedule" || lunarRoot == null) null else {
      val inherited = lunarRoot.optBoolean(if (kind == "schedule") "showSchedule" else "showHome", true)
      val on = if (profile.opt("showLunar") is Boolean) profile.getBoolean("showLunar") else inherited
      if (!on) null else lunarRoot.optJSONObject("byDate")?.optJSONObject(todayKey)?.optString("label", "")?.ifBlank { null }
    }

    // Huy hiệu Tổng hợp
    val weatherBadge = if (profile.optBoolean("showWeatherOnOverview", true) && weather != null) weather.optString("temp", "").ifBlank { null }?.let { "☁ $it" } else null
    val loveBadge = if (profile.optBoolean("showLoveOnOverview", true) && loveDays > 0) "♥ $loveDays ngày" else null
    fun badgeText(id: String) = if (id == "weather") weatherBadge else loveBadge

    // ── Dựng các phần ──
    fun mainView(withAgenda: Boolean, badges: List<String>): RemoteViews {
      val m = RemoteViews(context.packageName, R.layout.lht_w_main)
      m.setTextViewText(R.id.m_title, headline)
      m.setTextColor(R.id.m_title, theme.textColor)
      if (lunar != null) {
        m.setViewVisibility(R.id.m_lunar, View.VISIBLE)
        m.setTextViewText(R.id.m_lunar, lunar)
        m.setTextColor(R.id.m_lunar, theme.subColor)
      }
      val badgeLine = badges.mapNotNull { badgeText(it) }.joinToString("  ")
      if (!small && badgeLine.isNotEmpty()) {
        m.setViewVisibility(R.id.m_badges, View.VISIBLE)
        m.setTextViewText(R.id.m_badges, badgeLine)
        m.setTextColor(R.id.m_badges, theme.textColor)
        val sub = badges.firstOrNull { c.tapActionBySlot.containsKey(it) && badgeText(it) != null }
        if (sub != null) m.setOnClickPendingIntent(R.id.m_badges, pi(slotTap(sub, mainTap)))
      }
      val body = listOfNotNull(placeholder ?: detail) + shownExtras
      if (body.isNotEmpty()) {
        m.setViewVisibility(R.id.m_detail, View.VISIBLE)
        m.setTextViewText(R.id.m_detail, body.joinToString("\n"))
        m.setInt(R.id.m_detail, "setMaxLines", body.size)
        m.setTextColor(R.id.m_detail, if (placeholder != null) theme.subColor else theme.accentColor)
      }
      if (withAgenda && placeholder == null && agenda.isNotEmpty()) {
        m.setViewVisibility(R.id.m_agenda, View.VISIBLE)
        m.setTextViewText(R.id.m_agenda, agenda.joinToString("\n") { "• $it" })
        m.setTextColor(R.id.m_agenda, theme.textColor)
        if (c.tapActionBySlot.containsKey("agenda")) m.setOnClickPendingIntent(R.id.m_agenda, pi(slotTap("agenda", mainTap)))
      }
      if (!small) {
        if ((kind == "overview" || kind == "schedule") && c.tapActionBySlot.containsKey("date")) {
          m.setOnClickPendingIntent(R.id.m_title, pi(slotTap("date", mainTap)))
        }
        m.setOnClickPendingIntent(R.id.m_area, pi(mainTap))
      }
      return m
    }

    fun lineView(text: String, tap: Tap?, color: Int, pill: Boolean): RemoteViews {
      val l = RemoteViews(context.packageName, R.layout.lht_w_line)
      l.setTextViewText(R.id.l_text, text)
      l.setTextColor(R.id.l_text, color)
      if (pill) l.setInt(R.id.l_text, "setBackgroundResource", cardBg)
      if (tap != null && !small) l.setOnClickPendingIntent(R.id.l_text, pi(tap))
      return l
    }

    fun balanceView(b: Amount): RemoteViews {
      val v = RemoteViews(context.packageName, R.layout.lht_w_balance)
      v.setInt(R.id.bal_row, "setBackgroundResource", cardBg)
      v.setTextViewText(R.id.bal_label, b.label)
      v.setTextColor(R.id.bal_label, theme.subColor)
      v.setTextViewText(R.id.bal_value, b.value)
      v.setTextColor(R.id.bal_value, theme.textColor)
      v.setContentDescription(R.id.bal_row, if (masked) "${b.label}: đã ẩn" else "${b.label}: ${b.value}")
      if (!small) v.setOnClickPendingIntent(R.id.bal_row, pi(b.tap))
      return v
    }

    fun cardsView(list: List<Amount>): RemoteViews {
      val v = RemoteViews(context.packageName, R.layout.lht_w_cards)
      val ids = listOf(Triple(R.id.card_a, R.id.card_a_label, R.id.card_a_value), Triple(R.id.card_b, R.id.card_b_label, R.id.card_b_value))
      for ((i, t) in ids.withIndex()) {
        val a = list.getOrNull(i)
        if (a == null) {
          v.setViewVisibility(t.first, View.GONE)
          continue
        }
        v.setInt(t.first, "setBackgroundResource", cardBg)
        v.setTextViewText(t.second, a.label)
        v.setTextColor(t.second, theme.subColor)
        v.setTextViewText(t.third, a.value)
        v.setTextColor(t.third, if (a.slot == "income") theme.accentColor else theme.textColor)
        v.setContentDescription(t.first, if (masked) "${a.label}: đã ẩn" else "${a.label}: ${a.value}")
        if (!small) v.setOnClickPendingIntent(t.first, pi(a.tap))
      }
      return v
    }

    fun moneyViews(): List<RemoteViews> = listOfNotNull(
      balance?.let { balanceView(it) },
      if (cards.isEmpty()) null else cardsView(if (moneyInMain) cards.reversed() else cards), // Tài chính: Thu trước Chi như mẫu cũ
    )

    val dockIds = listOf(
      Triple(R.id.dk_1, R.id.dk_1_i, R.id.dk_1_t),
      Triple(R.id.dk_2, R.id.dk_2_i, R.id.dk_2_t),
      Triple(R.id.dk_3, R.id.dk_3_i, R.id.dk_3_t),
      Triple(R.id.dk_4, R.id.dk_4_i, R.id.dk_4_t),
    )
    // [iconOf] null = nút chữ (nút có sẵn của mẫu); [labelOf] null = chỉ biểu tượng (tắt nhãn).
    fun dockRows(items: List<Pair<String, Tap>>, cols: Int, iconOf: (String) -> Int?, labelOf: (String) -> String?): List<RemoteViews> =
      items.chunked(maxOf(1, cols)).map { row ->
        val v = RemoteViews(context.packageName, R.layout.lht_w_dock)
        for ((k, ids) in dockIds.withIndex()) {
          val (vid, iconId, textId) = ids
          val item = row.getOrNull(k)
          when {
            item != null -> {
              val icon = iconOf(item.first)
              val label = labelOf(item.first) ?: if (icon == null) "•" else null
              v.setViewVisibility(vid, View.VISIBLE)
              if (icon != null) {
                v.setViewVisibility(iconId, View.VISIBLE)
                v.setImageViewResource(iconId, icon)
                v.setInt(iconId, "setColorFilter", theme.accentColor)
              }
              if (label != null) {
                v.setTextViewText(textId, label)
                v.setTextColor(textId, theme.textColor)
                if (icon != null) v.setTextViewTextSize(textId, TypedValue.COMPLEX_UNIT_SP, 10f)
              } else {
                v.setViewVisibility(textId, View.GONE)
              }
              v.setInt(vid, "setBackgroundResource", cardBg)
              v.setContentDescription(vid, WidgetActionCodes.ROUTES[item.first]?.label ?: item.first)
              v.setOnClickPendingIntent(vid, pi(item.second))
            }
            k < cols -> v.setViewVisibility(vid, View.INVISIBLE) // giữ ô trống để cột thẳng hàng
            else -> v.setViewVisibility(vid, View.GONE)
          }
        }
        v
      }
    val showLabels = kind != "quickActions" || c.flag("quick.labels")
    fun buttonLabel(aid: String): String? = if (!showLabels) null else (c.buttonLabels[aid] ?: WidgetActionCodes.ROUTES[aid]?.label ?: aid)
    fun buttonIcon(aid: String): Int? = WidgetIconRes.forButton(aid, c.buttonIcons[aid])
    fun dockViews(): List<RemoteViews> = if (buttons.isEmpty()) emptyList() else dockRows(buttons, columns, ::buttonIcon, ::buttonLabel)

    val spacer = { RemoteViews(context.packageName, R.layout.lht_w_spacer) }
    val parts = mutableListOf<RemoteViews>()

    // ── Biểu đồ (Bitmap theo bề ngang widget; chỉ dựng ở lần render này — không hẹn giờ vẽ lại) ──
    val chartW = (dims.first - 24).coerceAtLeast(80)
    fun chartView(bmp: Bitmap, desc: String): RemoteViews {
      val v = RemoteViews(context.packageName, R.layout.lht_w_chart)
      v.setImageViewBitmap(R.id.ch_image, bmp)
      v.setContentDescription(R.id.ch_image, desc)
      return v
    }
    val fin = root.optJSONObject("finance")
    val chartOn = kind == "finance" && !masked && c.flag("finance.chart")
    // Tài chính nhỏ (số dư là số chính): xu hướng số dư khi có ≥ 2 mốc thật (thiếu → không vẽ, không suy ra 0).
    val sparkline: RemoteViews? = if (!chartOn || !small || (balance == null && cards.isNotEmpty())) null else {
      val arr = fin?.optJSONArray("balanceTrend")
      val values = if (arr == null) DoubleArray(0) else DoubleArray(arr.length()) { arr.optDouble(it, Double.NaN) }
      if (values.any { it.isNaN() }) null else WidgetCharts.sparkline(context, chartW, 28, values, theme.accentColor)?.let { chartView(it, "Xu hướng số dư") }
    }
    // Tài chính lớn: cột chi 7 ngày (`finance.daily7`). Dữ liệu cũ (ngày cuối ≠ hôm nay) → ẩn thay vì vẽ lệch ngày.
    val bars: RemoteViews? = if (!chartOn || !large) null else {
      val arr = fin?.optJSONArray("daily7")
      val rows = (0 until (arr?.length() ?: 0)).mapNotNull { arr?.optJSONObject(it) }.filter { it.opt("amount") is Number }
      if (rows.isEmpty() || rows.size != (arr?.length() ?: 0) || rows.last().optString("iso") != todayKey) null else {
        WidgetCharts.bars7(
          context,
          chartW,
          if (buttons.size > 4) 48 else 64,
          rows.map { it.optString("label", "") },
          DoubleArray(rows.size) { rows[it].optDouble("amount", 0.0) },
          theme.accentColor,
          theme.subColor,
        )?.let { chartView(it, "Biểu đồ chi 7 ngày") }
      }
    }
    val progress: RemoteViews? = jarProgress?.let { p ->
      chartView(WidgetCharts.progress(context, chartW, p, theme.accentColor, theme.textColor), "Tiến độ hũ ${(p * 100).toInt()}%")
    }

    if (small) {
      parts.add(mainView(withAgenda = false, badges = emptyList()))
      parts.add(spacer())
      val metric = balance ?: cards.firstOrNull()
      if (metric != null) {
        parts.add(lineView(metric.label, null, theme.subColor, pill = false))
        parts.add(lineView(metric.value, null, theme.textColor, pill = false))
      }
      sparkline?.let { parts.add(it) }
      progress?.let { parts.add(it) }
      if (c.showQuickActions || kind == "quickActions") {
        parts.add(lineView(WidgetActionCodes.ROUTES[background.actionId]?.label ?: "LinTin", null, theme.accentColor, pill = true))
      }
    } else if (kind == "overview") {
      // Thứ tự nhóm (mặc định = bố cục cũ: ngày + huy hiệu, lịch hẹn, khoảng trống, tiền, nút).
      val order = c.effectiveSectionOrder
      val blocks = mutableListOf<Pair<String, List<String>>>()
      var i = 0
      while (i < order.size) {
        if (order[i] == "date") {
          val badges = mutableListOf<String>()
          var j = i + 1
          while (j < order.size && (order[j] == "weather" || order[j] == "love")) badges.add(order[j++])
          blocks.add("date" to badges)
          i = j
        } else {
          blocks.add(order[i] to emptyList())
          i++
        }
      }
      var cut = blocks.size
      while (cut > 0 && (blocks[cut - 1].first == "money" || blocks[cut - 1].first == "quick")) cut--
      val agendaAfterDate = blocks.indexOfFirst { it.first == "agenda" } == blocks.indexOfFirst { it.first == "date" } + 1
      for ((k, b) in blocks.withIndex()) {
        if (k == cut) parts.add(spacer())
        when (b.first) {
          "date" -> parts.add(mainView(withAgenda = agendaAfterDate, badges = b.second))
          "weather", "love" -> badgeText(b.first)?.let { parts.add(lineView(it, slotTap(b.first, mainTap), theme.textColor, pill = true)) }
          "agenda" -> if (!agendaAfterDate && agenda.isNotEmpty() && placeholder == null) {
            parts.add(lineView(agenda.joinToString("\n") { "• $it" }, slotTap("agenda", mainTap), theme.textColor, pill = false))
          }
          "money" -> parts.addAll(moneyViews())
          else -> parts.addAll(dockViews())
        }
      }
      if (cut == blocks.size) parts.add(spacer())
    } else {
      val quickFill = kind == "quickActions" && !hasCluster && buttons.isNotEmpty()
      if (!quickFill) parts.add(mainView(withAgenda = true, badges = emptyList()))
      progress?.let { parts.add(it) }
      if (moneyInMain) parts.addAll(moneyViews())
      bars?.let { parts.add(it) }
      parts.add(spacer())
      // Nút có sẵn của mẫu chuyên biệt — chỉ khi hàng nút tắt (không vẽ hai lần); bỏ nút của chức năng tắt.
      if (buttons.isEmpty()) {
        val builtIns = mutableListOf<Pair<String, Tap>>()
        if (kind == "finance") listOf("income", "expense").forEach { a -> tryTap(a)?.let { builtIns.add(a to it) } }
        if (kind == "jars" && large && c.flag("jars.deposit") && placeholder == null) tryTap("jarDeposit")?.let { builtIns.add("jarDeposit" to it) }
        if (kind == "streak" && c.flag("streak.compose")) tryTap("compose")?.let { builtIns.add("compose" to it) }
        val builtInLabels = mapOf("income" to "+ Thu", "expense" to "− Chi", "compose" to "✎ Soạn bài")
        if (builtIns.isNotEmpty()) parts.addAll(dockRows(builtIns, builtIns.size, { null }) { a -> builtInLabels[a] ?: "+ Nạp tiền" })
      }
      val money = if (moneyInMain) emptyList() else moneyViews()
      if (c.quickPlacement == "above") {
        parts.addAll(dockViews())
        parts.addAll(money)
      } else {
        parts.addAll(money)
        parts.addAll(dockViews())
      }
    }

    for (v in parts) rv.addView(R.id.v3_content, v)
    mgr.updateAppWidget(id, rv)
  }
}
