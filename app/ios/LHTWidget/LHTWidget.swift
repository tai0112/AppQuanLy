// Widget màn hình chính & màn hình khoá iOS cho LinTin (WidgetKit + SwiftUI).
// Hỗ trợ 8 loại × 3 cỡ (Small/Medium/Large) × 5 chủ đề (A Midnight, B Sương mai, D Tối giản, G Anh đào, H Mèo đêm).
// Tương thích iOS 15.5+ (StaticConfiguration) và iOS 17+ (chọn cấu hình riêng từng widget qua AppIntent).

import SwiftUI
import WidgetKit
import ImageIO
import UIKit
#if canImport(AppIntents)
import AppIntents
#endif

private let appGroup = "group.vn.lht.money"

// MARK: - Models & Payload

enum WidgetKindCode: String {
    case overview, finance, schedule, love, weather, streak, jars, quickActions
}

// MARK: - Thao tác & liên kết (bản sao của lib/data/widget_actions.dart — test/widget_actions_test.dart so khớp)

/// Tạo URL mở app cho MỌI điểm chạm (widgetURL + Link). Luôn thêm đúng một tham số `homeWidget`:
/// plugin home_widget 0.10.0 chỉ nhận URL có query tên `homeWidget`; thiếu nó URL rơi vào deep link mặc định → về trang chủ.
enum LHTLink {
    static let scheme = "lhtmoney"
    static let marker = "homeWidget"
    static let home = URL(string: "lhtmoney://home?homeWidget")!

    /// path dạng "tx/add" (phần đầu là host). Query sắp theo khoá, marker luôn ở cuối — khớp WidgetActions.uriFor bên Dart.
    static func url(_ path: String, _ query: [String: String] = [:]) -> URL {
        var c = URLComponents()
        c.scheme = scheme
        let parts = path.split(separator: "/", maxSplits: 1).map(String.init)
        c.host = parts.first ?? "home"
        c.path = parts.count > 1 ? "/" + parts[1] : ""
        var items: [URLQueryItem] = query.keys.sorted().map { URLQueryItem(name: $0, value: query[$0]) }
        items.append(URLQueryItem(name: marker, value: nil))
        c.queryItems = items
        return c.url ?? home
    }
}

/// ID ổn định của thao tác widget — trùng ID trong Dart (lưu cấu hình). Chỉ thêm mới, không đổi ID đã phát hành.
enum WidgetActionCode: String, CaseIterable {
    case expense, income, camera, scan, transactions, stats, accounts, budgets, jars, jarDetail, jarDeposit, debts, rental
    case event, schedule, important, love, weather, grocery, reminders
    case chat, notifications, feed, compose, home

    /// Giá trị `quickAction` cũ của profile → thao tác (giá trị lạ → Thêm chi, như trước).
    static func legacy(_ v: String) -> WidgetActionCode {
        switch v {
        case "income": return .income
        case "scan": return .scan
        case "event", "schedule": return .event
        case "camera": return .camera
        default: return .expense
        }
    }

    /// (đường dẫn, query cố định) — PHẢI khớp WidgetActions.all trong Dart.
    var route: (String, [String: String]) {
        switch self {
        case .expense: return ("tx/add", ["type": "1"])
        case .income: return ("tx/add", ["type": "2"])
        case .camera: return ("tx/camera", [:])
        case .scan: return ("tx/scan", [:])
        case .transactions: return ("tx/list", [:])
        case .stats: return ("stats", [:])
        case .accounts: return ("accounts", [:])
        case .budgets: return ("budgets", [:])
        case .jars: return ("jars", [:])
        case .jarDetail: return ("jars/detail", [:])
        case .jarDeposit: return ("jars/deposit", [:])
        case .debts: return ("debts", [:])
        case .rental: return ("rental", [:])
        case .event: return ("schedule/add", [:])
        case .schedule: return ("schedule/open", [:])
        case .important: return ("important", [:])
        case .love: return ("love", [:])
        case .weather: return ("weather", [:])
        case .grocery: return ("grocery", [:])
        case .reminders: return ("reminders", [:])
        case .chat: return ("chat", [:])
        case .notifications: return ("notifications", [:])
        case .feed: return ("feed", [:])
        case .compose: return ("feed/compose", [:])
        case .home: return ("home", [:])
        }
    }

    /// Nhãn ngắn trên nút — PHẢI khớp `label` trong Dart.
    var label: String {
        switch self {
        case .expense: return "Thêm chi"
        case .income: return "Thêm thu"
        case .camera: return "Chụp đơn"
        case .scan: return "Từ ảnh"
        case .transactions: return "Giao dịch"
        case .stats: return "Thống kê"
        case .accounts: return "Số dư"
        case .budgets: return "Ngân sách"
        case .jars: return "Hũ"
        case .jarDetail: return "Chi tiết hũ"
        case .jarDeposit: return "Nạp hũ"
        case .debts: return "Khoản nợ"
        case .rental: return "Cho thuê"
        case .event: return "Thêm lịch"
        case .schedule: return "Lịch"
        case .important: return "Ngày quan trọng"
        case .love: return "Ngày yêu"
        case .weather: return "Thời tiết"
        case .grocery: return "Đi chợ"
        case .reminders: return "Nhắc việc"
        case .chat: return "Tin nhắn"
        case .notifications: return "Thông báo"
        case .feed: return "Bảng tin"
        case .compose: return "Đăng bài"
        case .home: return "Tổng quan"
        }
    }

    var symbol: String {
        switch self {
        case .expense: return "minus.circle.fill"
        case .income: return "plus.circle.fill"
        case .camera: return "camera.fill"
        case .scan: return "doc.text.viewfinder"
        case .transactions: return "list.bullet.rectangle"
        case .stats: return "chart.pie.fill"
        case .accounts: return "creditcard.fill"
        case .budgets: return "gauge"
        case .jars, .jarDetail: return "archivebox.fill"
        case .jarDeposit: return "tray.and.arrow.down.fill"
        case .debts: return "arrow.left.arrow.right"
        case .rental: return "house.fill"
        case .event: return "calendar.badge.plus"
        case .schedule: return "calendar"
        case .important: return "star.fill"
        case .love: return "heart.fill"
        case .weather: return "cloud.sun.fill"
        case .grocery: return "cart.fill"
        case .reminders: return "bell.fill"
        case .chat: return "bubble.left.and.bubble.right.fill"
        case .notifications: return "bell.badge.fill"
        case .feed: return "newspaper.fill"
        case .compose: return "square.and.pencil"
        case .home: return "house"
        }
    }

    /// URL mở app (kèm marker). Hũ: thêm id nếu có.
    func url(jarId: String? = nil) -> URL {
        var q = route.1
        if let jid = jarId, !jid.isEmpty, self == .jarDetail || self == .jarDeposit { q["id"] = jid }
        return LHTLink.url(route.0, q)
    }
}

enum WidgetThemeCode: String {
    case midnight, morning, minimal, sakura, nightCat
}

struct ThemePalette {
    let code: WidgetThemeCode
    let bg1: Color
    let bg2: Color
    let fg: Color
    let muted: Color
    let accent: Color
    let cardTint: Color

    static func of(_ code: WidgetThemeCode) -> ThemePalette {
        switch code {
        case .midnight:
            return ThemePalette(
                code: .midnight,
                bg1: Color(red: 0.055, green: 0.129, blue: 0.251),
                bg2: Color(red: 0.102, green: 0.227, blue: 0.420),
                fg: .white,
                muted: Color.white.opacity(0.74),
                accent: Color(red: 0.408, green: 0.910, blue: 0.710),
                cardTint: Color.white.opacity(0.10)
            )
        case .morning:
            return ThemePalette(
                code: .morning,
                bg1: Color(red: 0.992, green: 0.949, blue: 0.918),
                bg2: Color(red: 0.961, green: 0.847, blue: 0.776),
                fg: Color(red: 0.114, green: 0.161, blue: 0.267),
                muted: Color(red: 0.114, green: 0.161, blue: 0.267).opacity(0.68),
                accent: Color(red: 0.59, green: 0.25, blue: 0.10),
                cardTint: Color.white.opacity(0.55)
            )
        case .minimal:
            return ThemePalette(
                code: .minimal,
                bg1: Color(red: 0.980, green: 0.969, blue: 0.957),
                bg2: Color(red: 0.945, green: 0.925, blue: 0.906),
                fg: Color(red: 0.102, green: 0.110, blue: 0.118),
                muted: Color(red: 0.102, green: 0.110, blue: 0.118).opacity(0.62),
                accent: Color(red: 0.08, green: 0.43, blue: 0.26),
                cardTint: Color.black.opacity(0.05)
            )
        case .sakura:
            return ThemePalette(
                code: .sakura,
                bg1: Color(red: 0.992, green: 0.910, blue: 0.933),
                bg2: Color(red: 0.976, green: 0.796, blue: 0.847),
                fg: Color(red: 0.416, green: 0.098, blue: 0.208),
                muted: Color(red: 0.416, green: 0.098, blue: 0.208).opacity(0.70),
                accent: Color(red: 0.64, green: 0.12, blue: 0.32),
                cardTint: Color.white.opacity(0.50)
            )
        case .nightCat:
            return ThemePalette(
                code: .nightCat,
                bg1: Color(red: 0.200, green: 0.149, blue: 0.302),
                bg2: Color(red: 0.310, green: 0.220, blue: 0.451),
                fg: .white,
                muted: Color.white.opacity(0.74),
                accent: Color(red: 1.000, green: 0.820, blue: 0.361),
                cardTint: Color.white.opacity(0.11)
            )
        }
    }
}

struct WidgetProfileData {
    let id: String
    let name: String
    let kind: WidgetKindCode
    let themeMode: String
    let theme: WidgetThemeCode
    let lightTheme: WidgetThemeCode
    let darkTheme: WidgetThemeCode
    let hideMoney: Bool
    let privacyMode: Bool
    let jarId: String?
    let quickAction: String
    let showWeatherOnOverview: Bool
    let showLoveOnOverview: Bool

    static let fallback = WidgetProfileData(
        id: "default", name: "Tổng hợp", kind: .overview,
        themeMode: "fixed", theme: .midnight, lightTheme: .morning, darkTheme: .midnight,
        hideMoney: false, privacyMode: false, jarId: nil, quickAction: "expense",
        showWeatherOnOverview: true, showLoveOnOverview: true
    )

    func resolvedTheme(_ scheme: ColorScheme) -> WidgetThemeCode {
        themeMode == "auto" ? (scheme == .dark ? darkTheme : lightTheme) : theme
    }
}

struct JarItemData {
    let id: String
    let name: String
    let savedText: String
    let targetText: String
    let pct: Double
    let pctInt: Int
    let hasTarget: Bool
}

struct DailyBarData {
    let label: String
    let amount: Double
}

struct WeatherHourData {
    let hour: String
    let temp: String
}

struct WeatherDayData {
    let day: String
    let minMax: String
}

struct LHTEntry: TimelineEntry {
    let date: Date
    let profile: WidgetProfileData
    let hasData: Bool
    let monthLabel: String
    let monthExpense: String
    let monthIncome: String
    let totalBalance: String
    let daily7: [DailyBarData]
    let balanceTrend: [Double]
    let todayEvents: [(String, String)]
    let monthEventDays: Set<Int>
    let loveDays: Int
    let loveCoupleName: String
    let loveMilestone: String
    let loveMilestoneDays: Int
    let weatherLabel: String
    let weatherTemp: String
    let weatherCond: String
    let weatherMinMax: String
    let weatherHourly: [WeatherHourData]
    let weatherDaily: [WeatherDayData]
    let streakDays: Int
    let streakLongest: Int
    let streakPostedToday: Bool
    let jars: [JarItemData]
}

// MARK: - Data Reader

private struct WidgetReader {
    static func readProfiles() -> [WidgetProfileData] {
        guard let d = UserDefaults(suiteName: appGroup),
              let raw = d.string(forKey: "widget_payload_v2"),
              let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = json["profiles"] as? [[String: Any]] else {
            return [.fallback]
        }
        let parsed = arr.map(parseProfile)
        return parsed.isEmpty ? [.fallback] : parsed
    }

    static func parseProfile(_ m: [String: Any]) -> WidgetProfileData {
        WidgetProfileData(
            id: (m["id"] as? String) ?? "default",
            name: (m["name"] as? String) ?? "LinTin",
            kind: WidgetKindCode(rawValue: (m["kind"] as? String) ?? "overview") ?? .overview,
            themeMode: (m["themeMode"] as? String) ?? "fixed",
            theme: WidgetThemeCode(rawValue: (m["theme"] as? String) ?? "midnight") ?? .midnight,
            lightTheme: WidgetThemeCode(rawValue: (m["lightTheme"] as? String) ?? "morning") ?? .morning,
            darkTheme: WidgetThemeCode(rawValue: (m["darkTheme"] as? String) ?? "midnight") ?? .midnight,
            hideMoney: (m["hideMoney"] as? Bool) == true,
            privacyMode: (m["privacyMode"] as? Bool) == true,
            jarId: m["jarId"] as? String,
            quickAction: (m["quickAction"] as? String) ?? "expense",
            showWeatherOnOverview: (m["showWeatherOnOverview"] as? Bool) ?? true,
            showLoveOnOverview: (m["showLoveOnOverview"] as? Bool) ?? true
        )
    }

    static func read(profileId: String?, at now: Date) -> LHTEntry {
        let d = UserDefaults(suiteName: appGroup)
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let todayStr = df.string(from: today)

        var json: [String: Any]?
        if let raw = d?.string(forKey: "widget_payload_v2"), let data = raw.data(using: .utf8) {
            json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }

        let profiles = (json?["profiles"] as? [[String: Any]])?.map(parseProfile) ?? [.fallback]
        let defId = (json?["defaultProfileId"] as? String) ?? profiles.first?.id ?? "default"
        let targetId = profileId ?? defId
        let profile = profiles.first(where: { $0.id == targetId }) ?? profiles.first ?? .fallback

        let globalHide = (json?["globalHideMoney"] as? Bool) ?? d?.bool(forKey: "hide_money") ?? false
        let hideMoney = globalHide || profile.hideMoney

        let ov = json?["overview"] as? [String: Any]
        let fin = json?["finance"] as? [String: Any]
        let sch = json?["schedule"] as? [String: Any]
        let lv = json?["love"] as? [String: Any]
        let wt = json?["weather"] as? [String: Any]
        let sk = json?["streak"] as? [String: Any]
        let jarArr = json?["jars"] as? [[String: Any]] ?? []

        let rawExpense = (ov?["monthExpense"] as? String) ?? d?.string(forKey: "month_expense")
        let rawIncome = (ov?["monthIncome"] as? String) ?? d?.string(forKey: "month_income")
        let rawEvents = (sch?["events"] as? String) ?? d?.string(forKey: "events")
        let rawLoveStart = (ov?["loveStart"] as? String) ?? d?.string(forKey: "love_start")
        let hasData = json != nil || rawExpense != nil || rawIncome != nil || rawEvents != nil || rawLoveStart != nil

        var expense = rawExpense ?? "0 ₫"
        var income = rawIncome ?? "0 ₫"
        var balance = (fin?["totalBalance"] as? String) ?? "0 ₫"
        if hideMoney {
            expense = "••••••"
            income = "••••••"
            balance = "••••••"
        } else if let endStr = (ov?["monthEnd"] as? String) ?? d?.string(forKey: "month_end"), let endDate = df.date(from: endStr) {
            if today >= cal.startOfDay(for: endDate) {
                let sym = d?.string(forKey: "cur_symbol") ?? "₫"
                let before = d?.bool(forKey: "cur_before") ?? false
                expense = before ? "\(sym)0" : "0 \(sym)"
                income = expense
            }
        }

        // Love days
        var loveDays = 0
        if let startStr = rawLoveStart, !startStr.isEmpty, let startDate = df.date(from: startStr) {
            let diff = (cal.dateComponents([.day], from: cal.startOfDay(for: startDate), to: today).day ?? 0) + 1
            if diff > 0 { loveDays = diff }
        }
        let myName = (lv?["myName"] as? String) ?? ""
        let partnerName = (lv?["partnerName"] as? String) ?? ""
        let coupleName = profile.privacyMode
            ? "Bên nhau"
            : ([myName, partnerName].filter { !$0.isEmpty }.joined(separator: " & ").isEmpty ? "Tình yêu" : [myName, partnerName].filter { !$0.isEmpty }.joined(separator: " & "))

        // Today events
        var todayList: [(String, String)] = []
        if let rawEvents, !rawEvents.isEmpty {
            for line in rawEvents.components(separatedBy: .newlines) where !line.isEmpty {
                let parts = line.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
                guard parts.count == 3, String(parts[0]) == todayStr else { continue }
                let timeP = String(parts[1]).trimmingCharacters(in: .whitespaces)
                let titleP = profile.privacyMode ? "Có lịch trình" : String(parts[2]).trimmingCharacters(in: .whitespaces)
                if !titleP.isEmpty { todayList.append((timeP, titleP)) }
            }
            todayList.sort { $0.0 < $1.0 }
        }

        let monthEventDays = Set((sch?["monthEventDays"] as? [Int]) ?? [])

        let daily7: [DailyBarData] = hideMoney ? [] : ((fin?["daily7"] as? [[String: Any]]) ?? []).map {
            DailyBarData(label: ($0["label"] as? String) ?? "", amount: ($0["amount"] as? Double) ?? 0)
        }
        let trend: [Double] = hideMoney ? [] : ((fin?["balanceTrend"] as? [Double]) ?? [])

        let jars: [JarItemData] = jarArr.map { j in
            JarItemData(
                id: (j["id"] as? String) ?? "",
                name: profile.privacyMode ? "Hũ tiết kiệm" : ((j["name"] as? String) ?? "Hũ"),
                savedText: hideMoney ? "••••••" : ((j["savedText"] as? String) ?? "0 ₫"),
                targetText: hideMoney ? "••••••" : ((j["targetText"] as? String) ?? ""),
                pct: (j["pct"] as? Double) ?? 0,
                pctInt: (j["pctInt"] as? Int) ?? 0,
                hasTarget: (j["hasTarget"] as? Bool) ?? false
            )
        }

        let wHourly: [WeatherHourData] = ((wt?["hourly"] as? [[String: Any]]) ?? []).map {
            WeatherHourData(hour: ($0["hour"] as? String) ?? "", temp: ($0["temp"] as? String) ?? "")
        }
        let wDaily: [WeatherDayData] = ((wt?["daily"] as? [[String: Any]]) ?? []).map {
            WeatherDayData(day: ($0["day"] as? String) ?? "", minMax: "\($0["max"] ?? "") / \($0["min"] ?? "")")
        }

        return LHTEntry(
            date: now,
            profile: profile,
            hasData: hasData,
            monthLabel: (ov?["monthLabel"] as? String) ?? d?.string(forKey: "month_label") ?? "Tháng \(cal.component(.month, from: today))",
            monthExpense: expense,
            monthIncome: income,
            totalBalance: balance,
            daily7: daily7,
            balanceTrend: trend,
            todayEvents: todayList,
            monthEventDays: monthEventDays,
            loveDays: loveDays,
            loveCoupleName: coupleName,
            loveMilestone: (lv?["nextMilestone"] as? String) ?? "",
            loveMilestoneDays: (lv?["nextMilestoneDays"] as? Int) ?? 0,
            weatherLabel: profile.privacyMode ? "Thời tiết" : ((wt?["label"] as? String) ?? "Chưa chọn nơi"),
            weatherTemp: (wt?["temp"] as? String) ?? "--°",
            weatherCond: (wt?["cond"] as? String) ?? "Mở app cập nhật",
            weatherMinMax: (wt?["minMax"] as? String) ?? "",
            weatherHourly: wHourly,
            weatherDaily: wDaily,
            streakDays: (sk?["currentDays"] as? Int) ?? 0,
            streakLongest: (sk?["longestDays"] as? Int) ?? 0,
            streakPostedToday: (sk?["postedToday"] as? Bool) ?? false,
            jars: jars
        )
    }
}

// MARK: - Theme Backgrounds

// Decode in the extension process and archive one size-bounded bitmap.
// A named resource may otherwise be resolved later in a different process.
private enum WidgetArtwork {
    static func render(_ theme: WidgetThemeCode, size: CGSize) -> UIImage? {
        guard size.width.isFinite, size.height.isFinite, size.width > 1, size.height > 1,
              let url = Bundle.main.url(forResource: theme.rawValue, withExtension: "jpg"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let w = size.width
        let h = size.height
        let scale = min(2.0, 900.0 / max(w, h))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(ceil(max(w, h) * scale)),
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let bitmap = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let photo = UIImage(cgImage: bitmap)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let side = max(w, h)
            if w <= h * 1.45 {
                photo.draw(in: CGRect(x: (w - side) / 2, y: (h - side) / 2, width: side, height: side))
                return
            }
            // Keep the original sky and blend in the landscape from the bottom.
            photo.draw(in: CGRect(x: 0, y: 0, width: w, height: w))
            let cat = theme == .nightCat
            let stops: [CGFloat] = cat ? [0, 0.36, 1] : [0.30, 0.60, 0.86]
            let colors = [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(cat ? 1 : 0.38).cgColor, UIColor.black.cgColor]
            guard let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: stops) else { return }
            let ctx = renderer.cgContext
            ctx.saveGState()
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            let rect = cat ? CGRect(x: w - h, y: 0, width: h, height: h) : CGRect(x: 0, y: h - w, width: w, height: w)
            photo.draw(in: rect)
            ctx.setBlendMode(.destinationIn)
            ctx.drawLinearGradient(gradient, start: cat ? CGPoint(x: w - h, y: 0) : .zero,
                                   end: cat ? CGPoint(x: w, y: 0) : CGPoint(x: 0, y: h),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }
    }
}

private struct ThemeBackgroundLayer: View {
    let palette: ThemePalette
    let overview: Bool

    var body: some View {
        GeometryReader { geo in
            let dark = palette.code == .midnight || palette.code == .nightCat
            ZStack {
                if let image = WidgetArtwork.render(palette.code, size: geo.size) {
                    Image(uiImage: image).renderingMode(.original).resizable().accessibilityHidden(true)
                } else {
                    LinearGradient(colors: [palette.bg1, palette.bg2], startPoint: .topLeading, endPoint: .bottomTrailing)
                }
                if !overview {
                    (dark ? Color.black : Color.white).opacity(0.32)
                }
                if palette.code == .sakura {
                    LinearGradient(colors: [palette.bg1.opacity(0.62), .clear], startPoint: .top, endPoint: .center)
                }
            }.frame(width: geo.size.width, height: geo.size.height).clipped()
        }
    }
}

private struct WidgetBackgroundCompat: ViewModifier {
    let overview: Bool
    let palette: ThemePalette
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.containerBackground(for: .widget) {
                ThemeBackgroundLayer(palette: palette, overview: overview)
            }
        } else {
            content
                .padding()
                .background(ThemeBackgroundLayer(palette: palette, overview: overview))
        }
    }
}

// MARK: - Views

struct LHTWidgetView: View {
    var entry: LHTEntry
    @Environment(\.widgetFamily) var family
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        let p = ThemePalette.of(entry.profile.resolvedTheme(colorScheme))
        if #available(iOS 16.0, *), family == .accessoryCircular || family == .accessoryRectangular || family == .accessoryInline {
            lockScreenView(p)
        } else {
            mainView(p)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .foregroundStyle(p.fg)
                .modifier(WidgetBackgroundCompat(overview: entry.profile.kind == .overview, palette: p))
                .widgetURL(primaryURL)
        }
    }

    /// Đích chung của cả widget (cỡ nhỏ: mọi phần chỉ về đích này; vừa/lớn: phần không có Link riêng).
    private var primaryURL: URL {
        switch entry.profile.kind {
        case .overview: return WidgetActionCode.home.url()
        case .finance: return WidgetActionCode.transactions.url()
        case .schedule: return WidgetActionCode.schedule.url()
        case .love: return WidgetActionCode.love.url()
        case .weather: return WidgetActionCode.weather.url()
        case .streak: return WidgetActionCode.feed.url()
        case .jars:
            if let jid = entry.profile.jarId ?? entry.jars.first?.id, !jid.isEmpty {
                return WidgetActionCode.jarDetail.url(jarId: jid)
            }
            return WidgetActionCode.jars.url()
        case .quickActions:
            // Cỡ vừa/lớn: khoảng trống giữa các nút mở trang an toàn (không bật máy ảnh ngoài ý muốn).
            if family != .systemSmall { return WidgetActionCode.home.url() }
            return WidgetActionCode.legacy(entry.profile.quickAction).url()
        }
    }

    @available(iOS 16.0, *)
    @ViewBuilder
    private func lockScreenView(_ p: ThemePalette) -> some View {
        switch family {
        case .accessoryCircular:
            VStack(spacing: 1) {
                Image(systemName: "wallet.pass.fill").font(.caption)
                Text(entry.profile.kind == .love && entry.loveDays > 0 ? "\(entry.loveDays)d" : "LinTin")
                    .font(.caption2).bold()
            }
        case .accessoryInline:
            Text(entry.profile.hideMoney ? "LinTin · Đã ẩn số liệu" : "Chi \(entry.monthLabel): \(entry.monthExpense)")
        default:
            VStack(alignment: .leading, spacing: 2) {
                Text("LinTin · \(entry.monthLabel)").font(.caption2).bold()
                Text(entry.profile.hideMoney ? "••••••" : entry.monthExpense).font(.headline)
                if let first = entry.todayEvents.first {
                    Text("\(first.0) \(first.1)").font(.caption2).lineLimit(1)
                }
            }
        }
    }

    @ViewBuilder
    private func mainView(_ p: ThemePalette) -> some View {
        if !entry.hasData && entry.profile.kind != .quickActions {
            VStack(alignment: .leading, spacing: 6) {
                Text("LinTin").font(.headline).foregroundStyle(p.accent)
                Text("Mở LinTin để đồng bộ dữ liệu").font(.caption).foregroundStyle(p.muted)
            }
        } else {
            switch entry.profile.kind {
            case .overview: overviewView(p)
            case .finance: financeView(p)
            case .schedule: scheduleView(p)
            case .love: loveView(p)
            case .weather: weatherView(p)
            case .streak: streakView(p)
            case .jars: jarsView(p)
            case .quickActions: quickActionsView(p)
            }
        }
    }

    private func money(_ p: ThemePalette, income: Bool, size: CGFloat) -> some View {
        let month = entry.monthLabel.lowercased().components(separatedBy: "/").first ?? entry.monthLabel
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text((income ? "Thu " : "Chi ") + month)
                Image(systemName: income ? "arrow.down.left" : "arrow.up.right")
                    .foregroundStyle(income ? p.accent : Color(red: 0.96, green: 0.40, blue: 0.43))
            }
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .lineLimit(1).minimumScaleFactor(0.78)
            Text(income ? entry.monthIncome : entry.monthExpense)
                .font(.system(size: size, weight: .bold, design: .rounded))
                .monospacedDigit().foregroundStyle(income ? p.accent : p.fg)
                .lineLimit(1).minimumScaleFactor(0.55).allowsTightening(true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func together(_ p: ThemePalette) -> some View {
        if entry.profile.showLoveOnOverview && entry.loveDays > 0 {
            HStack(spacing: 5) {
                Image(systemName: "heart.fill").foregroundStyle(Color(red: 0.99, green: 0.39, blue: 0.55))
                Text("\(entry.loveDays) ngày")
            }
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(p.cardTint))
            .overlay(Capsule().stroke(p.fg.opacity(0.14), lineWidth: 0.7))
        }
    }

    @ViewBuilder
    private func overviewView(_ p: ThemePalette) -> some View {
        if family == .systemSmall {
            VStack(alignment: .leading, spacing: 9) {
                money(p, income: false, size: 20)
                together(p)
            }
        } else {
            GeometryReader { geo in
                let large = family == .systemLarge
                let compact = !large && geo.size.height < 125
                VStack(alignment: .leading, spacing: large ? 12 : (compact ? 3 : 6)) {
                    overviewHeader(p, large: large)
                    overviewAgenda(p, large: large)
                    Spacer(minLength: 0)
                    HStack(spacing: large ? 8 : 6) {
                        glassAmount(p, income: false, large: large, compact: compact)
                        glassAmount(p, income: true, large: large, compact: compact)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
        }
    }

    private func overviewHeader(_ p: ThemePalette, large: Bool) -> some View {
        let cal = Calendar(identifier: .gregorian)
        let days = ["Chủ nhật", "Thứ Hai", "Thứ Ba", "Thứ Tư", "Thứ Năm", "Thứ Sáu", "Thứ Bảy"]
        let weekday = days[cal.component(.weekday, from: entry.date) - 1]
        return HStack(spacing: large ? 10 : 6) {
            Text("\(cal.component(.day, from: entry.date))")
                .font(.system(size: large ? 46 : 30, weight: .bold, design: .rounded))
            Capsule().fill(p.fg.opacity(0.35)).frame(width: 1, height: large ? 35 : 24)
            VStack(alignment: .leading, spacing: 0) {
                Text(weekday).fontWeight(.bold)
                Text("Tháng \(cal.component(.month, from: entry.date))")
            }
            Spacer(minLength: 0)
            if large {
                VStack(alignment: .leading, spacing: 3) { overviewBadges() }
            } else {
                overviewBadges()
            }
        }
        .padding(.trailing, p.code == .midnight ? (large ? 32 : 15) : 0)
        .font(.system(size: large ? 15 : 11, weight: .medium, design: .rounded))
        .lineLimit(1).minimumScaleFactor(0.72)
    }

    @ViewBuilder
    private func overviewBadges() -> some View {
        if entry.profile.showWeatherOnOverview && !entry.weatherTemp.isEmpty && entry.weatherTemp != "--°" {
            HStack(spacing: 4) {
                Image(systemName: weatherSymbol)
                Text(entry.weatherTemp)
            }
        }
        if entry.profile.showLoveOnOverview && entry.loveDays > 0 {
            HStack(spacing: 4) {
                Image(systemName: "heart.fill").foregroundStyle(Color(red: 0.98, green: 0.35, blue: 0.51))
                Text("\(entry.loveDays) ngày")
            }
        }
    }

    private func overviewAgenda(_ p: ThemePalette, large: Bool) -> some View {
        let now = Calendar.current.component(.hour, from: entry.date) * 60
            + Calendar.current.component(.minute, from: entry.date)
        let items = entry.todayEvents.map { event -> (time: String, title: String, past: Bool) in
            let parts = event.0.prefix(5).split(separator: ":")
            if parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]) {
                return (event.0, event.1, h * 60 + m < now)
            }
            return (event.0, event.1, false)
        }
        let limit = large ? 3 : 1
        let upcoming = items.filter { !$0.past }
        let previous = items.filter { $0.past }
        let visible = Array(previous.suffix(max(0, limit - upcoming.count))) + Array(upcoming.prefix(limit))
        let extra = items.count - visible.count
        let dark = p.code == .midnight || p.code == .nightCat
        let mint = dark ? Color(red: 0.38, green: 0.98, blue: 0.91) : Color(red: 0.01, green: 0.33, blue: 0.32)
        let peach = dark ? Color(red: 1, green: 0.81, blue: 0.57) : Color(red: 0.56, green: 0.20, blue: 0.08)
        return VStack(alignment: .leading, spacing: 5) {
            if visible.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "calendar").foregroundStyle(mint)
                    Text("Hôm nay trống lịch")
                }
                .padding(.horizontal, 9).padding(.vertical, large ? 6 : 2)
                .background(Capsule().fill(p.cardTint))
                .overlay(Capsule().stroke(p.fg.opacity(0.18), lineWidth: 0.7))
            } else {
                if large {
                    Text("LỊCH HÔM NAY").tracking(1.5).font(.system(size: 11, weight: .bold)).foregroundStyle(mint)
                }
                ForEach(visible.indices, id: \.self) { index in
                    let item = visible[index]
                    let tint = index.isMultiple(of: 2) ? mint : peach
                    HStack(spacing: 7) {
                        Capsule().fill(tint).frame(width: 3, height: large ? 14 : 11)
                        if !item.time.isEmpty {
                            Text(item.time).fontWeight(.bold).monospacedDigit().foregroundStyle(tint).layoutPriority(1)
                        }
                        Text(item.title)
                        if !large && extra > 0 {
                            Text("+\(extra)").foregroundStyle(p.muted).layoutPriority(1)
                        }
                    }
                    .opacity(item.past ? 0.68 : 1)
                }
                if large && extra > 0 {
                    Text("+\(extra) lịch khác").font(.caption).foregroundStyle(p.muted)
                }
            }
        }
        .font(.system(size: large ? 15 : 12, weight: .medium, design: .rounded))
        .lineLimit(1).minimumScaleFactor(0.82)
    }

    private func glassAmount(_ p: ThemePalette, income: Bool, large: Bool, compact: Bool) -> some View {
        let dark = p.code == .midnight || p.code == .nightCat
        let tint = income ? Color(red: 0.26, green: 0.96, blue: 0.85) : Color(red: 1, green: 0.56, blue: 0.43)
        let base = dark ? Color(red: 0.04, green: 0.10, blue: 0.19).opacity(0.82) : Color.white.opacity(0.85)
        let shape = RoundedRectangle(cornerRadius: large ? 15 : 12, style: .continuous)
        let month = entry.monthLabel.lowercased().components(separatedBy: "/").first ?? entry.monthLabel
        return VStack(alignment: .leading, spacing: large ? 4 : 2) {
            HStack(spacing: 5) {
                Image(systemName: income ? "arrow.down.left" : "arrow.up.right")
                    .foregroundStyle(dark ? tint : p.fg)
                Text((income ? "Thu " : "Chi ") + month)
            }
            .font(.system(size: large ? 13 : 11, weight: .medium, design: .rounded))
            Text(income ? entry.monthIncome : entry.monthExpense)
                .font(.system(size: large ? 20 : 17, weight: .bold, design: .rounded))
                .monospacedDigit().allowsTightening(true)
        }
        .lineLimit(1).minimumScaleFactor(0.45)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, large ? 11 : 8)
        .padding(.vertical, large ? 10 : (compact ? 4 : 6))
        .background(
            shape.fill(base).overlay(shape.fill(LinearGradient(
                colors: [tint.opacity(0.31), tint.opacity(0.04), tint.opacity(0.13)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )))
        )
        .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.54), tint.opacity(0.38), .white.opacity(0.18)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8))
        .accessibilityElement(children: .combine)
    }

    private var weatherSymbol: String {
        let condition = entry.weatherCond.lowercased()
        if condition.contains("dông") || condition.contains("giông") { return "cloud.bolt.rain.fill" }
        if condition.contains("mưa") { return "cloud.rain.fill" }
        if condition.contains("mây") { return "cloud.fill" }
        if condition.contains("nắng") { return "sun.max.fill" }
        return "thermometer"
    }

    @ViewBuilder
    private func financeView(_ p: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Số dư", systemImage: "banknote.fill").font(.caption2).foregroundStyle(p.muted)
            Text(entry.totalBalance).font(family == .systemSmall ? .headline : .title3).bold().minimumScaleFactor(0.7).lineLimit(1)
            if family == .systemSmall {
                Spacer(minLength: 0)
                if entry.balanceTrend.count >= 2 {
                    SparklineView(values: entry.balanceTrend, color: p.accent).frame(height: 36)
                } else {
                    Text("Thu: \(entry.monthIncome)").font(.caption2).foregroundStyle(p.accent).lineLimit(1)
                }
            } else {
                HStack(spacing: 12) {
                    VStack(alignment: .leading) {
                        Text("Thu").font(.caption2).foregroundStyle(p.muted)
                        Text(entry.monthIncome).font(.caption).bold().foregroundStyle(p.accent).lineLimit(1)
                    }
                    VStack(alignment: .leading) {
                        Text("Chi").font(.caption2).foregroundStyle(p.muted)
                        Text(entry.monthExpense).font(.caption).bold().foregroundStyle(.red).lineLimit(1)
                    }
                }
                if family == .systemLarge && !entry.daily7.isEmpty {
                    BarChart7View(bars: entry.daily7, accent: p.accent, muted: p.muted).frame(height: 76)
                }
                Spacer(minLength: 0)
                // Link có từ iOS 14 trên widget vừa/lớn — không chặn theo iOS 17 (trước đây iOS 15.5–16 thấy hàng nút trống).
                HStack(spacing: 8) {
                    Link(destination: WidgetActionCode.income.url()) {
                        Label("Thu", systemImage: "plus").font(.caption).bold().frame(maxWidth: .infinity).padding(.vertical, 6)
                            .background(p.accent.opacity(0.22)).clipShape(Capsule())
                    }
                    .accessibilityLabel("Thêm khoản thu")
                    Link(destination: WidgetActionCode.expense.url()) {
                        Label("Chi", systemImage: "minus").font(.caption).bold().frame(maxWidth: .infinity).padding(.vertical, 6)
                            .background(Color.red.opacity(0.20)).clipShape(Capsule())
                    }
                    .accessibilityLabel("Thêm khoản chi")
                }
            }
        }
    }

    @ViewBuilder
    private func scheduleView(_ p: ThemePalette) -> some View {
        let cal = Calendar.current
        let dayNum = cal.component(.day, from: entry.date)
        let monthNum = cal.component(.month, from: entry.date)
        let weekdayIdx = cal.component(.weekday, from: entry.date)
        let dowNames = ["Chủ nhật", "Thứ Hai", "Thứ Ba", "Thứ Tư", "Thứ Năm", "Thứ Sáu", "Thứ Bảy"]
        let dow = dowNames[(weekdayIdx - 1) % 7]

        if family == .systemSmall {
            VStack(alignment: .leading, spacing: 4) {
                Text(dow).font(.caption2).bold().foregroundStyle(p.muted)
                Text("\(dayNum)").font(.largeTitle).bold().foregroundStyle(p.accent)
                Text("Tháng \(monthNum)").font(.caption2).bold()
                Spacer(minLength: 0)
                Text(entry.todayEvents.first.map { "\($0.0) \($0.1)" } ?? "Không có lịch").font(.caption2).lineLimit(1)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(dow).font(.caption2).bold().foregroundStyle(p.muted)
                        Text("\(dayNum)").font(.largeTitle).bold().foregroundStyle(p.accent)
                        Text("Tháng \(monthNum)").font(.caption2).bold()
                    }
                    Divider().overlay(p.fg.opacity(0.18))
                    VStack(alignment: .leading, spacing: 4) {
                        if entry.todayEvents.isEmpty {
                            Text("Không có lịch trình hôm nay").font(.caption).foregroundStyle(p.muted)
                        } else {
                            ForEach(Array(entry.todayEvents.prefix(3).enumerated()), id: \.offset) { _, ev in
                                Text("\(ev.0)  \(ev.1)").font(.caption).lineLimit(1)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if family == .systemLarge {
                    Divider().overlay(p.fg.opacity(0.18))
                    MonthMiniCalendarView(date: entry.date, eventDays: entry.monthEventDays, accent: p.accent, fg: p.fg, muted: p.muted)
                }
            }
        }
    }

    @ViewBuilder
    private func loveView(_ p: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "heart.fill").foregroundStyle(p.accent)
                Text(entry.loveCoupleName).font(.subheadline).bold().lineLimit(1)
            }
            Spacer(minLength: 0)
            Text(entry.loveDays > 0 ? "\(entry.loveDays) ngày" : "Chưa đặt ngày")
                .font(family == .systemSmall ? .title3 : .title2).bold().foregroundStyle(p.fg)
            Text("Bên nhau").font(.caption).foregroundStyle(p.muted)
            if family == .systemLarge && !entry.loveMilestone.isEmpty {
                Divider().overlay(p.fg.opacity(0.18))
                Text("\(entry.loveMilestone) · Còn \(max(0, entry.loveMilestoneDays)) ngày")
                    .font(.caption).bold().foregroundStyle(p.accent)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func weatherView(_ p: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.weatherLabel).font(.caption).bold().lineLimit(1)
                    Text(entry.weatherTemp).font(.title).bold()
                    Text(entry.weatherCond).font(.caption2).foregroundStyle(p.muted).lineLimit(1)
                }
                Spacer()
                if family != .systemSmall && !entry.weatherHourly.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(Array(entry.weatherHourly.prefix(3).enumerated()), id: \.offset) { _, h in
                            VStack(spacing: 3) {
                                Text(h.hour).font(.caption2).foregroundStyle(p.muted)
                                Image(systemName: "cloud.sun.fill").font(.caption).foregroundStyle(p.accent)
                                Text(h.temp).font(.caption2).bold()
                            }
                        }
                    }
                }
            }
            if family == .systemLarge && !entry.weatherDaily.isEmpty {
                Divider().overlay(p.fg.opacity(0.18))
                ForEach(Array(entry.weatherDaily.prefix(3).enumerated()), id: \.offset) { _, d in
                    HStack {
                        Text(d.day).font(.caption).bold()
                        Spacer()
                        Text(d.minMax).font(.caption).foregroundStyle(p.muted)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func streakView(_ p: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "flame.fill").foregroundStyle(p.accent)
                Text("\(entry.streakDays) ngày").font(.title3).bold()
            }
            Text("Chuỗi đăng bài").font(.caption).foregroundStyle(p.muted)
            if family != .systemSmall {
                Divider().overlay(p.fg.opacity(0.18))
                Text(entry.streakPostedToday ? "✓ Đã đăng hôm nay" : "• Hôm nay chưa đăng")
                    .font(.caption).bold().foregroundStyle(entry.streakPostedToday ? p.accent : p.muted)
                Text("Kỷ lục: \(entry.streakLongest) ngày").font(.caption2).foregroundStyle(p.muted)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func jarsView(_ p: ThemePalette) -> some View {
        let primary = entry.jars.first(where: { $0.id == entry.profile.jarId }) ?? entry.jars.first
        if let j = primary {
            VStack(alignment: .leading, spacing: 6) {
                Text(j.name).font(.subheadline).bold().lineLimit(1)
                if family == .systemSmall {
                    Spacer(minLength: 0)
                    Text(j.hasTarget ? "\(j.pctInt)%" : j.savedText).font(.title2).bold().foregroundStyle(p.accent)
                    if j.hasTarget {
                        ProgressView(value: min(max(j.pct, 0), 1)).tint(p.accent)
                    }
                } else {
                    Text(j.savedText).font(.title3).bold().foregroundStyle(p.accent)
                    if j.hasTarget {
                        Text("Mục tiêu \(j.targetText) (\(j.pctInt)%)").font(.caption2).foregroundStyle(p.muted)
                        ProgressView(value: min(max(j.pct, 0), 1)).tint(p.accent)
                    }
                    if family == .systemLarge {
                        ForEach(Array(entry.jars.filter { $0.id != j.id }.prefix(2).enumerated()), id: \.offset) { _, other in
                            HStack {
                                Text(other.name).font(.caption2).lineLimit(1)
                                Spacer()
                                Text(other.hasTarget ? "\(other.pctInt)%" : other.savedText).font(.caption2).bold().foregroundStyle(p.accent)
                            }
                        }
                        Spacer(minLength: 0)
                        Link(destination: WidgetActionCode.jarDeposit.url(jarId: j.id)) {
                            Label("Nạp tiền", systemImage: "plus").font(.caption).bold().frame(maxWidth: .infinity).padding(.vertical, 6)
                                .background(p.accent.opacity(0.24)).clipShape(Capsule())
                        }
                        .accessibilityLabel("Nạp tiền vào hũ \(j.name)")
                    }
                }
                Spacer(minLength: 0)
            }
        } else {
            Text("Chưa có hũ tiết kiệm").font(.caption).foregroundStyle(p.muted)
        }
    }

    @ViewBuilder
    private func quickActionsView(_ p: ThemePalette) -> some View {
        // Bốn ô cũ giữ nguyên thứ tự (cấu hình cũ không đổi giao diện); mỗi ô có ID ổn định cho biểu tượng, nhãn và URL.
        let actions: [WidgetActionCode] = [.income, .expense, .scan, .event]
        if family == .systemSmall {
            // Cỡ nhỏ: một đích chung (widgetURL) — biểu tượng / nhãn lấy cùng ID với URL, không đoán theo chuỗi URL.
            let pick = WidgetActionCode.legacy(entry.profile.quickAction)
            VStack(spacing: 8) {
                Image(systemName: pick.symbol).font(.largeTitle).foregroundStyle(p.accent)
                Text(pick.label).font(.caption).bold()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
        } else if family == .systemMedium {
            HStack(spacing: 8) {
                ForEach(actions, id: \.self) { act in
                    quickCell(act, p: p, compact: true)
                }
            }
        } else {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    quickCell(actions[0], p: p, compact: false)
                    quickCell(actions[1], p: p, compact: false)
                }
                HStack(spacing: 8) {
                    quickCell(actions[2], p: p, compact: false)
                    quickCell(actions[3], p: p, compact: false)
                }
            }
        }
    }

    private func quickCell(_ act: WidgetActionCode, p: ThemePalette, compact: Bool) -> some View {
        Link(destination: act.url()) {
            VStack(spacing: 6) {
                Image(systemName: act.symbol).font(compact ? .title3 : .title2).foregroundStyle(p.accent)
                Text(act.label).font(compact ? .caption2 : .caption).bold().lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(p.cardTint)
            .clipShape(RoundedRectangle(cornerRadius: compact ? 14 : 16))
        }
        .accessibilityLabel(act.label)
    }
}

// MARK: - Subviews (Charts & Calendar)

private struct SparklineView: View {
    let values: [Double]
    let color: Color

    var body: some View {
        GeometryReader { geo in
            let minV = values.min() ?? 0
            let maxV = values.max() ?? 1
            let span = max(maxV - minV, 1)
            Path { path in
                for (i, v) in values.enumerated() {
                    let x = geo.size.width * CGFloat(i) / CGFloat(max(values.count - 1, 1))
                    let y = geo.size.height * (1 - CGFloat((v - minV) / span))
                    if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                    else { path.addLine(to: CGPoint(x: x, y: y)) }
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
    }
}

private struct BarChart7View: View {
    let bars: [DailyBarData]
    let accent: Color
    let muted: Color

    var body: some View {
        let maxV = max(bars.map(\.amount).max() ?? 1, 1)
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(Array(bars.enumerated()), id: \.offset) { _, b in
                VStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(b.amount > 0 ? accent : muted.opacity(0.25))
                        .frame(height: max(4, 52 * CGFloat(b.amount / maxV)))
                    Text(b.label).font(.system(size: 9)).foregroundStyle(muted)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

private struct MonthMiniCalendarView: View {
    let date: Date
    let eventDays: Set<Int>
    let accent: Color
    let fg: Color
    let muted: Color

    var body: some View {
        let cal = Calendar.current
        let todayDay = cal.component(.day, from: date)
        let firstOfMonth = cal.date(from: cal.dateComponents([.year, .month], from: date)) ?? date
        let daysInMonth = cal.range(of: .day, in: .month, for: date)?.count ?? 30
        let firstWeekday = (cal.component(.weekday, from: firstOfMonth) + 5) % 7 // T2=0..CN=6
        let totalCells = firstWeekday + daysInMonth
        let rows = (totalCells + 6) / 7
        let cols = ["T2", "T3", "T4", "T5", "T6", "T7", "CN"]

        VStack(spacing: 3) {
            HStack {
                ForEach(cols, id: \.self) { c in
                    Text(c).font(.system(size: 9, weight: .bold)).foregroundStyle(muted).frame(maxWidth: .infinity)
                }
            }
            ForEach(0..<rows, id: \.self) { r in
                HStack {
                    ForEach(0..<7, id: \.self) { c in
                        let idx = r * 7 + c - firstWeekday + 1
                        if idx >= 1 && idx <= daysInMonth {
                            let isToday = idx == todayDay
                            Text("\(idx)")
                                .font(.system(size: 10, weight: isToday || eventDays.contains(idx) ? .bold : .regular))
                                .foregroundStyle(isToday ? .white : (eventDays.contains(idx) ? accent : fg))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 1)
                                .background(isToday ? accent : Color.clear)
                                .clipShape(Circle())
                        } else {
                            Text("").frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Providers & Configurations

struct LHTProvider: TimelineProvider {
    func placeholder(in context: Context) -> LHTEntry {
        WidgetReader.read(profileId: nil, at: Date())
    }

    func getSnapshot(in context: Context, completion: @escaping (LHTEntry) -> Void) {
        completion(WidgetReader.read(profileId: nil, at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LHTEntry>) -> Void) {
        let now = Date()
        let cal = Calendar.current
        let nextMidnight = cal.startOfDay(for: cal.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86400))
        let refreshAt = min(nextMidnight, now.addingTimeInterval(1800))
        completion(Timeline(entries: [WidgetReader.read(profileId: nil, at: now)], policy: .after(refreshAt)))
    }
}

#if canImport(AppIntents)
@available(iOS 17.0, *)
struct WidgetProfileEntity: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Cấu hình Widget")
    static var defaultQuery = WidgetProfileQuery()
    var id: String
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

@available(iOS 17.0, *)
struct WidgetProfileQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [WidgetProfileEntity] {
        let all = WidgetReader.readProfiles().map { WidgetProfileEntity(id: $0.id, name: $0.name) }
        return all.filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [WidgetProfileEntity] {
        WidgetReader.readProfiles().map { WidgetProfileEntity(id: $0.id, name: $0.name) }
    }

    func defaultResult() async -> WidgetProfileEntity? {
        let first = WidgetReader.readProfiles().first ?? .fallback
        return WidgetProfileEntity(id: first.id, name: first.name)
    }
}

@available(iOS 17.0, *)
struct SelectWidgetConfigIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Chọn cấu hình Widget"
    static var description = IntentDescription("Chọn loại widget và chủ đề đã tạo trong Cài đặt → Widget.")

    @Parameter(title: "Cấu hình")
    var profile: WidgetProfileEntity?
}

@available(iOS 17.0, *)
struct LHTIntentProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> LHTEntry {
        WidgetReader.read(profileId: nil, at: Date())
    }

    func snapshot(for configuration: SelectWidgetConfigIntent, in context: Context) async -> LHTEntry {
        WidgetReader.read(profileId: configuration.profile?.id, at: Date())
    }

    func timeline(for configuration: SelectWidgetConfigIntent, in context: Context) async -> Timeline<LHTEntry> {
        let now = Date()
        let cal = Calendar.current
        let nextMidnight = cal.startOfDay(for: cal.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86400))
        let refreshAt = min(nextMidnight, now.addingTimeInterval(1800))
        return Timeline(entries: [WidgetReader.read(profileId: configuration.profile?.id, at: now)], policy: .after(refreshAt))
    }
}
#endif

private func supportedFamiliesCompat() -> [WidgetFamily] {
    if #available(iOS 16.0, *) {
        return [.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline]
    }
    return [.systemSmall, .systemMedium, .systemLarge]
}

struct LHTLegacyWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LHTWidget", provider: LHTProvider()) { entry in
            LHTWidgetView(entry: entry)
        }
        .configurationDisplayName("LinTin")
        .description("Tổng hợp, tài chính, lịch trình, tình yêu, thời tiết, chuỗi, hũ & thao tác nhanh")
        .supportedFamilies(supportedFamiliesCompat())
    }
}

#if canImport(AppIntents)
@available(iOS 17.0, *)
struct LHTConfigurableWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "LHTWidget", intent: SelectWidgetConfigIntent.self, provider: LHTIntentProvider()) { entry in
            LHTWidgetView(entry: entry)
        }
        .configurationDisplayName("LinTin")
        .description("Tổng hợp, tài chính, lịch trình, tình yêu, thời tiết, chuỗi, hũ & thao tác nhanh")
        .supportedFamilies(supportedFamiliesCompat())
    }
}
#endif

// Chỉ đăng ký một widget có kind LHTWidget trên mỗi phiên bản iOS.
private struct LHTLegacyBundle: WidgetBundle {
    var body: some Widget { LHTLegacyWidget() }
}

#if canImport(AppIntents)
@available(iOS 17.0, *)
private struct LHTConfigurableBundle: WidgetBundle {
    var body: some Widget { LHTConfigurableWidget() }
}
#endif

@main
enum LHTWidgetBundle {
    @MainActor
    static func main() {
        #if canImport(AppIntents)
        if #available(iOS 17.0, *) {
            LHTConfigurableBundle.main()
            return
        }
        #endif
        LHTLegacyBundle.main()
    }
}
