package vn.lht.lht_money

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.util.DisplayMetrics
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Biểu tượng nút widget Android — vector Material (Apache-2.0) trong res/drawable, tô màu accent bằng setColorFilter.
 * [ICONS] là bản sao bộ tuyển chọn WidgetIcons (lib/data/widget_icons.dart, `buttonIcons`) → `lht_wi_<id>`;
 * [ACTIONS] là biểu tượng mặc định của từng thao tác (khớp `widgetActionIcon` của preview Flutter) → `lht_wa_<id>`.
 * test/widget_android_icons_test.dart so khớp ID hai bên và kiểm tra file drawable tồn tại. Chỉ thêm mới, không đổi ID.
 */
internal object WidgetIconRes {
  val ICONS: Map<String, Int> = mapOf(
    "plus" to R.drawable.lht_wi_plus,
    "minus" to R.drawable.lht_wi_minus,
    "wallet" to R.drawable.lht_wi_wallet,
    "cash" to R.drawable.lht_wi_cash,
    "card" to R.drawable.lht_wi_card,
    "cart" to R.drawable.lht_wi_cart,
    "bag" to R.drawable.lht_wi_bag,
    "food" to R.drawable.lht_wi_food,
    "coffee" to R.drawable.lht_wi_coffee,
    "car" to R.drawable.lht_wi_car,
    "fuel" to R.drawable.lht_wi_fuel,
    "house" to R.drawable.lht_wi_house,
    "bolt" to R.drawable.lht_wi_bolt,
    "gift" to R.drawable.lht_wi_gift,
    "heart" to R.drawable.lht_wi_heart,
    "star" to R.drawable.lht_wi_star,
    "bell" to R.drawable.lht_wi_bell,
    "calendar" to R.drawable.lht_wi_calendar,
    "camera" to R.drawable.lht_wi_camera,
    "doc" to R.drawable.lht_wi_doc,
    "chart" to R.drawable.lht_wi_chart,
    "book" to R.drawable.lht_wi_book,
    "pill" to R.drawable.lht_wi_pill,
    "plane" to R.drawable.lht_wi_plane,
    "chat" to R.drawable.lht_wi_chat,
  )

  val ACTIONS: Map<String, Int> = mapOf(
    "expense" to R.drawable.lht_wa_expense,
    "income" to R.drawable.lht_wa_income,
    "camera" to R.drawable.lht_wa_camera,
    "scan" to R.drawable.lht_wa_scan,
    "quickVoice" to R.drawable.lht_wa_quick_voice,
    "quickText" to R.drawable.lht_wa_quick_text,
    "transactions" to R.drawable.lht_wa_transactions,
    "stats" to R.drawable.lht_wa_stats,
    "accounts" to R.drawable.lht_wa_accounts,
    "budgets" to R.drawable.lht_wa_budgets,
    "jars" to R.drawable.lht_wa_jars,
    "jarDetail" to R.drawable.lht_wa_jars,
    "jarDeposit" to R.drawable.lht_wa_jar_deposit,
    "debts" to R.drawable.lht_wa_debts,
    "rental" to R.drawable.lht_wa_rental,
    "event" to R.drawable.lht_wa_event,
    "schedule" to R.drawable.lht_wa_schedule,
    "important" to R.drawable.lht_wa_important,
    "love" to R.drawable.lht_wa_love,
    "weather" to R.drawable.lht_wa_weather,
    "grocery" to R.drawable.lht_wa_grocery,
    "reminders" to R.drawable.lht_wa_reminders,
    "chat" to R.drawable.lht_wa_chat,
    "notifications" to R.drawable.lht_wa_notifications,
    "feed" to R.drawable.lht_wa_feed,
    "compose" to R.drawable.lht_wa_compose,
    "home" to R.drawable.lht_wa_home,
  )

  /** Biểu tượng tuỳ chỉnh (nếu hợp lệ) trước, không thì biểu tượng mặc định của thao tác. */
  fun forButton(actionId: String, iconId: String?): Int? = iconId?.let { ICONS[it] } ?: ACTIONS[actionId]
}

/**
 * Biểu đồ / thanh tiến độ của widget V3 (khớp Swift SparklineView / BarChart7View / ProgressView và preview Flutter).
 * Vẽ Bitmap bằng Canvas theo cỡ widget (appWidgetOptions) với mật độ tối đa [MAX_SCALE] để giữ ảnh nhỏ (giới hạn bộ nhớ
 * Bitmap của RemoteViews); ảnh mang density tương ứng nên ImageView hiển thị đúng kích thước dp. Chỉ vẽ khi widget được dựng
 * lại (payload mới / đổi cỡ) — không có hẹn giờ vẽ lại. Không bao giờ vẽ số tiền lên ảnh.
 */
internal object WidgetCharts {
  private const val MAX_SCALE = 2f

  private fun scale(context: Context): Float = min(context.resources.displayMetrics.density, MAX_SCALE).coerceAtLeast(1f)

  private fun canvasBitmap(context: Context, wDp: Int, hDp: Int): Pair<Bitmap, Float> {
    val s = scale(context)
    val bmp = Bitmap.createBitmap(max(8, (wDp * s).roundToInt()), max(4, (hDp * s).roundToInt()), Bitmap.Config.ARGB_8888)
    bmp.density = (s * DisplayMetrics.DENSITY_DEFAULT).roundToInt()
    return bmp to s
  }

  private fun alpha(color: Int, a: Float): Int = Color.argb((a * 255).roundToInt().coerceIn(0, 255), Color.red(color), Color.green(color), Color.blue(color))

  /** Thanh tiến độ bo tròn: nền [track] mờ + phần đã đạt màu [accent] (khớp ProgressView tint accent). */
  fun progress(context: Context, wDp: Int, pct: Double, accent: Int, track: Int): Bitmap {
    val bmp = canvasBitmap(context, wDp, 7).first
    val c = Canvas(bmp)
    val h = bmp.height.toFloat()
    val r = h / 2f
    c.drawRoundRect(RectF(0f, 0f, bmp.width.toFloat(), h), r, r, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = alpha(track, 0.16f) })
    val p = pct.coerceIn(0.0, 1.0)
    if (p > 0) {
      val fw = max(h, (bmp.width * p).toFloat())
      c.drawRoundRect(RectF(0f, 0f, fw, h), r, r, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = accent })
    }
    return bmp
  }

  /** Đường xu hướng số dư (≥ 2 mốc), tự co theo min/max như SparklineView — không trục, không số. */
  fun sparkline(context: Context, wDp: Int, hDp: Int, values: DoubleArray, accent: Int): Bitmap? {
    if (values.size < 2) return null
    val (bmp, s) = canvasBitmap(context, wDp, hDp)
    val c = Canvas(bmp)
    val minV = values.min()
    val span = max(values.max() - minV, 1.0)
    val pad = 2f * s
    val w = bmp.width - pad * 2
    val h = bmp.height - pad * 2
    val path = Path()
    for ((i, v) in values.withIndex()) {
      val x = pad + w * i / (values.size - 1)
      val y = pad + h * (1 - ((v - minV) / span)).toFloat()
      if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
    }
    c.drawPath(path, Paint(Paint.ANTI_ALIAS_FLAG).apply {
      style = Paint.Style.STROKE
      strokeWidth = 2.5f * s
      strokeCap = Paint.Cap.ROUND
      strokeJoin = Paint.Join.ROUND
      color = accent
    })
    return bmp
  }

  /** Cột chi 7 ngày (khớp BarChart7View): cột > 0 màu accent, cột 0 mờ; nhãn thứ dưới mỗi cột, không ghi số tiền. */
  fun bars7(context: Context, wDp: Int, hDp: Int, labels: List<String>, amounts: DoubleArray, accent: Int, muted: Int): Bitmap? {
    val n = amounts.size
    if (n == 0) return null
    val (bmp, s) = canvasBitmap(context, wDp, hDp)
    val c = Canvas(bmp)
    val labelPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
      color = muted
      textSize = 9f * s
      textAlign = Paint.Align.CENTER
    }
    val labelH = 12f * s
    val gap = 6f * s
    val maxV = max(amounts.max(), 1.0)
    val slot = (bmp.width + gap) / n
    val barW = slot - gap
    val chartH = bmp.height - labelH - 2f * s
    val r = 4f * s
    val on = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = accent }
    val off = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = alpha(muted, 0.25f) }
    for (i in 0 until n) {
      val left = i * slot
      val v = amounts[i]
      val bh = max(4f * s, (chartH * (v / maxV)).toFloat())
      c.drawRoundRect(RectF(left, chartH - bh, left + barW, chartH), r, r, if (v > 0) on else off)
      labels.getOrNull(i)?.let { c.drawText(it, left + barW / 2f, bmp.height - 2f * s, labelPaint) }
    }
    return bmp
  }
}
