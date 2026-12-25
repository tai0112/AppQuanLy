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
    case expense, income, camera, scan, quickVoice, quickText, transactions, stats, accounts, budgets, jars, jarDetail, jarDeposit, debts, rental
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
        case .quickVoice: return ("tx/quick-voice", [:])
        case .quickText: return ("tx/quick-text", [:])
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
        case .quickVoice: return "Nói để nhập"
        case .quickText: return "Gõ nhanh"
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

    /// Nhãn VoiceOver đầy đủ — PHẢI khớp `a11y` trong Dart.
    var a11y: String {
        switch self {
        case .expense: return "Thêm khoản chi"
        case .income: return "Thêm khoản thu"
        case .camera: return "Chụp hoá đơn bằng máy ảnh"
        case .scan: return "Quét hoá đơn từ ảnh trong máy"
        case .quickVoice: return "Mở bảng nói để nhập thu chi"
        case .quickText: return "Mở ô gõ nhanh nhiều khoản thu chi"
        case .transactions: return "Mở danh sách giao dịch"
        case .stats: return "Mở thống kê tháng"
        case .accounts: return "Mở tài khoản và số dư"
        case .budgets: return "Mở ngân sách"
        case .jars: return "Mở danh sách hũ tiết kiệm"
        case .jarDetail: return "Mở hũ tiết kiệm"
        case .jarDeposit: return "Nạp tiền vào hũ đã chọn"
        case .debts: return "Mở khoản nợ"
        case .rental: return "Mở nhà cho thuê"
        case .event: return "Thêm lịch trình hôm nay"
        case .schedule: return "Mở lịch trình hôm nay"
        case .important: return "Mở ngày quan trọng"
        case .love: return "Mở ngày yêu"
        case .weather: return "Mở dự báo thời tiết"
        case .grocery: return "Mở danh sách đi chợ"
        case .reminders: return "Mở nhắc việc"
        case .chat: return "Mở tin nhắn"
        case .notifications: return "Mở thông báo"
        case .feed: return "Mở bảng tin"
        case .compose: return "Tạo bài viết mới"
        case .home: return "Mở trang Tổng quan"
        }
    }

    /// Chọn được làm nút (khớp `button` trong Dart: chỉ "Chi tiết hũ" là đích chạm riêng của widget Hũ).
    var isButton: Bool { self != .jarDetail }

    var symbol: String {
        switch self {
        case .expense: return "minus.circle.fill"
        case .income: return "plus.circle.fill"
        case .camera: return "camera.fill"
        case .scan: return "doc.text.viewfinder"
        case .quickVoice: return "mic.fill"
        case .quickText: return "keyboard"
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

// MARK: - Biểu tượng tuỳ chỉnh của nút (bản sao WidgetIcons trong lib/data/widget_icons.dart — test so khớp ID & SF Symbol)

enum WidgetIconCode {
    /// ID biểu tượng (lưu trong `buttonIcons`) → SF Symbol. Chỉ biểu tượng có từ iOS 15 trở xuống (tương thích iOS 15.5).
    static let symbols: [String: String] = [
        "plus": "plus.circle.fill",
        "minus": "minus.circle.fill",
        "wallet": "wallet.pass.fill",
        "cash": "banknote.fill",
        "card": "creditcard.fill",
        "cart": "cart.fill",
        "bag": "bag.fill",
        "food": "fork.knife",
        "coffee": "cup.and.saucer.fill",
        "car": "car.fill",
        "fuel": "fuelpump.fill",
        "house": "house.fill",
        "bolt": "bolt.fill",
        "gift": "gift.fill",
        "heart": "heart.fill",
        "star": "star.fill",
        "bell": "bell.fill",
        "calendar": "calendar",
        "camera": "camera.fill",
        "doc": "doc.text.viewfinder",
        "chart": "chart.pie.fill",
        "book": "book.fill",
        "pill": "pills.fill",
        "plane": "airplane",
        "chat": "bubble.left.and.bubble.right.fill"
    ]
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
    var accent: Color
    let cardTint: Color

    var isDark: Bool { code == .midnight || code == .nightCat }

    /// Màu nhấn theo bảng màu của cỡ (nil = màu của chủ đề). Bản nền tối / nền sáng khớp WidgetAccent (Dart).
    func withAccent(_ id: String?) -> ThemePalette {
        guard let id = id, let hex = WidgetStyleData.accentHex[id] else { return self }
        var p = self
        p.accent = Color(hex: isDark ? hex.dark : hex.light)
        return p
    }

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

extension Color {
    /// 0xAARRGGBB (như Dart).
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: Double((hex >> 24) & 0xFF) / 255)
    }
}

// MARK: - Giao diện riêng từng cỡ (bản sao WidgetStyle trong lib/data/widget_config.dart)

/// Cỡ chữ, mật độ, màu nhấn, độ phủ nền. Mặc định = giao diện trước nâng cấp.
struct WidgetStyleData: Equatable {
    var font: String = "normal"      // small | normal | large
    var density: String = "normal"   // compact | normal | roomy
    var accent: String? = nil        // mint | coral | gold | sky | rose | violet
    var overlay: Int? = nil          // 0–60 (%); nil = mặc định của loại

    /// Khớp WidgetAccent (Dart): (nền tối, nền sáng).
    static let accentHex: [String: (dark: UInt32, light: UInt32)] = [
        "mint": (0xFF68E8B5, 0xFF0B6B4F),
        "coral": (0xFFFF9A7A, 0xFFB23A1E),
        "gold": (0xFFFFD15C, 0xFF8A5A00),
        "sky": (0xFF7CC7FF, 0xFF0B5C9E),
        "rose": (0xFFFF8FB4, 0xFFA31F52),
        "violet": (0xFFC6A8FF, 0xFF5B34A8)
    ]

    static func == (a: WidgetStyleData, b: WidgetStyleData) -> Bool {
        a.font == b.font && a.density == b.density && a.accent == b.accent && a.overlay == b.overlay
    }

    /// Hệ số cỡ chữ — khớp WidgetFontScale.factor.
    var fontScale: CGFloat { font == "small" ? 0.9 : (font == "large" ? 1.12 : 1.0) }
    /// Hệ số khoảng cách — khớp WidgetDensity.spacing.
    var spacing: CGFloat { density == "compact" ? 0.7 : (density == "roomy" ? 1.3 : 1.0) }
    /// Lề thêm — khớp WidgetDensity.extraPadding.
    var extraPadding: CGFloat { density == "roomy" ? 4 : 0 }

    /// Độ phủ nền hiệu lực (0…0.6) — khớp WidgetStyle.overlayFor.
    func overlayFor(_ kind: WidgetKindCode) -> Double {
        if let o = overlay { return Double(min(max(o, 0), 60)) / 100 }
        return kind == .overview ? 0 : 0.32
    }

    static func parse(_ m: Any?) -> WidgetStyleData {
        guard let m = m as? [String: Any] else { return WidgetStyleData() }
        var st = WidgetStyleData()
        if let f = m["font"] as? String, ["small", "normal", "large"].contains(f) { st.font = f }
        if let d = m["density"] as? String, ["compact", "normal", "roomy"].contains(d) { st.density = d }
        if let a = m["accent"] as? String, accentHex[a] != nil { st.accent = a }
        if let o = m["overlay"] as? NSNumber { st.overlay = min(max(o.intValue, 0), 60) }
        return st
    }
}

// MARK: - Tuỳ chọn theo loại (bản sao WidgetOptions trong lib/data/widget_config.dart — test so khớp khoá & mặc định)

enum WidgetOptions {
    static let boolDefaults: [String: Bool] = [
        "overview.agenda": true,
        "finance.net": false,
        "finance.chart": true,
        "schedule.time": true,
        "schedule.titles": true,
        "schedule.upcoming": false,
        "schedule.hidePast": false,
        "schedule.month": true,
        "weather.temp": true,
        "weather.cond": true,
        "weather.minMax": false,
        "weather.hourly": true,
        "weather.daily": true,
        "love.name": true,
        "love.milestone": true,
        "streak.longest": true,
        "streak.today": true,
        "streak.compose": false,
        "jars.progress": true,
        "jars.target": true,
        "jars.remaining": false,
        "jars.deposit": true,
        "quick.labels": true
    ]
    static let choiceDefaults: [String: (value: String, choices: [String])] = [
        "schedule.lines": ("3", ["1", "2", "3", "4", "5"]),
        "quick.layout": ("auto", ["auto", "row", "grid"])
    ]
}

// MARK: - Cấu hình hai khối dùng chung theo cỡ (bản sao WidgetSizeConfig trong lib/data/widget_config.dart)

/// Hàng thao tác nhanh + cụm số tiền của MỘT cỡ — độc lập với loại nội dung (đổi loại chỉ thay vùng chính).
struct WidgetSizeConfigData: Equatable {
    var showQuickActions: Bool
    var quickActionIds: [String]
    var quickPlacement: String      // "below" | "above"
    var showMoneyBlock: Bool        // thẻ thu/chi (nhỏ: một chỉ số)
    var showBalance: Bool           // dòng "Số dư hiện tại" (vừa/lớn)
    var moneyMetric: String         // vừa/lớn: both|expense|income — nhỏ: expense|income|balance
    var tapActionBySlot: [String: String]   // main | balance | expense | income | date | weather | love | agenda → ID thao tác
    var defaultAction: String?      // đích nền (nhỏ: đích duy nhất)
    var kind: String? = nil         // loại riêng của cỡ (nil = loại chung của profile)
    var style = WidgetStyleData()
    var optBools: [String: Bool] = [:]
    var optChoices: [String: String] = [:]
    var incomeFirst = false
    var compactMoney = false
    var buttonLabels: [String: String] = [:]
    var buttonIcons: [String: String] = [:]   // ID thao tác → ID biểu tượng (WidgetIconCode)
    var moneyPeriod = "month"                 // month | week | today | year (khớp MoneyPeriod)
    var sectionOrder: [String]? = nil         // thứ tự nhóm Tổng hợp vừa/lớn (khớp OverviewSection); nil = mặc định

    static let slots = ["main", "balance", "expense", "income", "date", "weather", "love", "agenda"]
    static let periods = ["month", "week", "today", "year"]
    static let sections = ["date", "weather", "love", "agenda", "money", "quick"]

    func flag(_ key: String) -> Bool { optBools[key] ?? WidgetOptions.boolDefaults[key] ?? false }
    func choice(_ key: String) -> String { optChoices[key] ?? WidgetOptions.choiceDefaults[key]?.value ?? "" }
    func label(_ a: WidgetActionCode) -> String { buttonLabels[a.rawValue] ?? a.label }
    /// Biểu tượng nút: tuỳ chỉnh (nếu hợp lệ) → mặc định của thao tác.
    func symbol(_ a: WidgetActionCode) -> String { buttonIcons[a.rawValue].flatMap { WidgetIconCode.symbols[$0] } ?? a.symbol }

    /// Thứ tự mặc định — khớp OverviewSection.defaults (hàng nút trên/dưới cụm tiền theo quickPlacement).
    var defaultSectionOrder: [String] {
        quickPlacement == "above" ? ["date", "weather", "love", "agenda", "quick", "money"] : WidgetSizeConfigData.sections
    }
    var effectiveSectionOrder: [String] { sectionOrder ?? defaultSectionOrder }
    /// Đã đổi thứ tự khác mặc định → vẽ theo thứ tự; còn lại giữ nguyên bố cục cũ.
    var customSectionOrder: Bool { sectionOrder != nil && sectionOrder! != defaultSectionOrder }

    /// Lọc thứ tự: giữ ID hợp lệ không trùng, thêm ID thiếu theo thứ tự mặc định (khớp OverviewSection.sanitize).
    static func sanitizeOrder(_ raw: [Any]) -> [String] {
        var out: [String] = []
        for v in raw {
            if let id = v as? String, sections.contains(id), !out.contains(id) { out.append(id) }
        }
        for id in sections where !out.contains(id) { out.append(id) }
        return out
    }

    static let legacyIds = ["income", "expense", "scan", "event"]

    /// Tương đương giao diện TRƯỚC nâng cấp (profile thiếu `sizes`) — khớp WidgetSizeConfig.legacy bên Dart.
    static func legacy(_ kind: WidgetKindCode, small: Bool, quickAction: String) -> WidgetSizeConfigData {
        var c = WidgetSizeConfigData(showQuickActions: false, quickActionIds: legacyIds, quickPlacement: "below",
                                     showMoneyBlock: false, showBalance: false,
                                     moneyMetric: small ? "expense" : "both", tapActionBySlot: [:], defaultAction: nil)
        switch kind {
        case .overview:
            c.showMoneyBlock = true
        case .finance:
            c.showMoneyBlock = true
            c.showBalance = !small
            c.moneyMetric = small ? "balance" : "both"
        case .quickActions:
            c.showQuickActions = true
            c.moneyMetric = "both"
            if small { c.defaultAction = WidgetActionCode.legacy(quickAction).rawValue }
        default:
            break
        }
        return c
    }

    /// Đọc một cỡ; thiếu khoá → lấy từ base. "Chỉ số dư" cũ (moneyMetric=balance ở vừa/lớn) → showBalance=true, showMoneyBlock=false.
    static func parse(_ m: [String: Any], small: Bool, base: WidgetSizeConfigData, perSize: Bool = true) -> WidgetSizeConfigData {
        var c = base
        if let v = m["showQuickActions"] as? Bool { c.showQuickActions = v }
        if let v = m["quickActionIds"] as? [Any] {
            let ids = sanitize(v.compactMap { $0 as? String }, max: small ? 1 : 8)
            c.quickActionIds = ids.isEmpty ? legacyIds : ids
        }
        if let v = m["quickPlacement"] as? String { c.quickPlacement = v == "above" ? "above" : "below" }
        if let v = m["showMoneyBlock"] as? Bool { c.showMoneyBlock = v }
        if let v = m["showBalance"] as? Bool { c.showBalance = v }
        if let v = m["moneyMetric"] as? String { c.moneyMetric = v }
        if small && c.moneyMetric == "balance" && m["showMoneyBlock"] as? Bool == nil { c.showMoneyBlock = true }
        if !small && c.moneyMetric == "balance" {
            if m["showBalance"] as? Bool == nil { c.showBalance = true }
            c.showMoneyBlock = false
            c.moneyMetric = "both"
        }
        let allowed = small ? ["expense", "income", "balance"] : ["both", "expense", "income"]
        if !allowed.contains(c.moneyMetric) { c.moneyMetric = allowed[0] }
        if small { c.showBalance = false }
        if let slots = m["tapActionBySlot"] as? [String: Any] {
            var out: [String: String] = [:]
            for (k, v) in slots {
                if Self.slots.contains(k), let id = v as? String, WidgetActionCode(rawValue: id) != nil { out[k] = id }
            }
            c.tapActionBySlot = out
        }
        if m.keys.contains("defaultAction") {
            let d = m["defaultAction"] as? String
            c.defaultAction = (d.flatMap { WidgetActionCode(rawValue: $0) } != nil) ? d : nil
        }
        // Khoá phẳng cấp profile (bản trung gian) có "kind" là loại chung → chỉ đọc "kind" riêng ở cấp cỡ.
        if perSize, let k = m["kind"] as? String, WidgetKindCode(rawValue: k) != nil { c.kind = k }
        if m.keys.contains("style") { c.style = WidgetStyleData.parse(m["style"]) }
        if let o = m["options"] as? [String: Any] {
            c.optBools = [:]
            c.optChoices = [:]
            for (k, v) in o {
                if WidgetOptions.boolDefaults[k] != nil, let b = v as? Bool { c.optBools[k] = b }
                if let spec = WidgetOptions.choiceDefaults[k], let str = v as? String, spec.choices.contains(str) { c.optChoices[k] = str }
            }
        }
        if let v = m["incomeFirst"] as? Bool { c.incomeFirst = v }
        if let v = m["compactMoney"] as? Bool { c.compactMoney = v }
        if let labels = m["buttonLabels"] as? [String: Any] {
            var out: [String: String] = [:]
            for (k, v) in labels {
                guard WidgetActionCode(rawValue: k) != nil, let t = v as? String else { continue }
                let clean = t.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
                if !clean.isEmpty { out[k] = String(clean.prefix(12)) }
            }
            c.buttonLabels = out
        }
        if let icons = m["buttonIcons"] as? [String: Any] {
            var out: [String: String] = [:]
            for (k, v) in icons {
                if WidgetActionCode(rawValue: k) != nil, let i = v as? String, WidgetIconCode.symbols[i] != nil { out[k] = i }
            }
            c.buttonIcons = out
        }
        if m.keys.contains("moneyPeriod") {
            let v = (m["moneyPeriod"] as? String) ?? ""
            c.moneyPeriod = periods.contains(v) ? v : "month"
        }
        if let o = m["sectionOrder"] as? [Any] { c.sectionOrder = sanitizeOrder(o) }
        return c
    }

    /// Lọc ID lạ / trùng / không phải nút, giữ thứ tự (khớp WidgetActions.sanitizeIds).
    static func sanitize(_ ids: [String], max: Int) -> [String] {
        var out: [String] = []
        for id in ids where !out.contains(id) {
            guard let a = WidgetActionCode(rawValue: id), a.isButton else { continue }
            out.append(id)
            if out.count >= max { break }
        }
        return out
    }

    /// Nút hiển thị: vừa ≤ 4, lớn ≤ 8 (4 cột × 2 hàng); nhỏ không có hàng nút (một đích chung).
    func buttons(small: Bool, large: Bool) -> [WidgetActionCode] {
        guard showQuickActions, !small else { return [] }
        let ids = WidgetSizeConfigData.sanitize(quickActionIds, max: large ? 8 : 4)
        return (ids.isEmpty ? WidgetSizeConfigData.legacyIds : ids).compactMap { WidgetActionCode(rawValue: $0) }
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
    /// Lịch âm: nil = kế thừa cài đặt Lịch âm của app (payload `lunar.showHome` / `lunar.showSchedule`).
    var showLunar: Bool? = nil
    /// "small" | "medium" | "large" → cấu hình đã lưu. Thiếu cỡ → legacy.
    var sizes: [String: WidgetSizeConfigData] = [:]
    /// Thao tác của widget màn hình khoá (iOS 16+). nil = giao diện số liệu tháng như trước.
    var lockAction: String? = nil

    static let fallback = WidgetProfileData(
        id: "default", name: "Tổng hợp", kind: .overview,
        themeMode: "fixed", theme: .midnight, lightTheme: .morning, darkTheme: .midnight,
        hideMoney: false, privacyMode: false, jarId: nil, quickAction: "expense",
        showWeatherOnOverview: true, showLoveOnOverview: true
    )

    func resolvedTheme(_ scheme: ColorScheme) -> WidgetThemeCode {
        themeMode == "auto" ? (scheme == .dark ? darkTheme : lightTheme) : theme
    }

    func sizeConfig(_ size: String) -> WidgetSizeConfigData {
        sizes[size] ?? WidgetSizeConfigData.legacy(kind, small: size == "small", quickAction: quickAction)
    }
}

struct JarItemData {
    let id: String
    let name: String
    let savedText: String
    let targetText: String
    var remainingText: String = ""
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
    /// Số dư đã biết (có tài khoản tính vào tổng). false → hiện "Chưa đồng bộ", không suy ra 0.
    let balanceKnown: Bool
    /// Thu/chi tháng đã có (payload đã ghi).
    let monthKnown: Bool
    /// Che số tiền: ẩn tiền toàn app / của profile hoặc chế độ riêng tư (cả nhãn trợ năng).
    let moneyMasked: Bool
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
    /// Khối `lunar` của payload + khoá ngày của entry: nhãn âm tra theo NGÀY ENTRY và LOẠI CỦA CỠ (mỗi cỡ chọn loại riêng),
    /// xem `LHTWidgetView.lunarLabel`. Không tự tính bằng lịch iOS.
    var lunarRoot: [String: Any]? = nil
    var dayKey: String = ""
    /// Số rút gọn + chênh lệch tháng (đã che khi ẩn tiền / riêng tư). Rỗng = chưa có.
    var monthExpenseShort: String = ""
    var monthIncomeShort: String = ""
    var totalBalanceShort: String = ""
    var monthNet: String = ""
    var monthNetShort: String = ""
    /// Thu/chi theo kỳ (`periods.week|today|year` của payload). Thiếu / ngoài [from, until) → "Chưa đồng bộ" (không suy ra 0).
    var periodsRoot: [String: Any]? = nil
    /// Thao tác của chức năng tắt / không có quyền (`disabledActions`) — bỏ nút, vùng chạm về đích mặc định.
    var disabledActions: Set<String> = []
    /// Như trên nhưng cho màn hình khoá (`lockDisabledActions`; thiếu = theo disabledActions).
    var lockDisabledActions: Set<String> = []
    /// "Thao tác chính" chọn riêng cho widget này trong Sửa tiện ích (iOS 17+). nil = theo cấu hình. Chỉ đổi đích chung của widget;
    /// các nút khác giữ đúng thao tác của chúng.
    var primaryOverride: WidgetActionCode? = nil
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
        let kind = WidgetKindCode(rawValue: (m["kind"] as? String) ?? "overview") ?? .overview
        let quickAction = (m["quickAction"] as? String) ?? "expense"
        var sizes: [String: WidgetSizeConfigData] = [:]
        if let raw = m["sizes"] as? [String: Any] {
            for key in ["small", "medium", "large"] {
                if let sm = raw[key] as? [String: Any] {
                    let small = key == "small"
                    sizes[key] = WidgetSizeConfigData.parse(sm, small: small, base: .legacy(kind, small: small, quickAction: quickAction))
                }
            }
        } else if m["moneyMetric"] is String || m["showBalance"] is Bool || m["quickActionIds"] is [Any] {
            // Bản trung gian: khoá phẳng ở cấp profile → áp dụng cả 3 cỡ.
            for key in ["small", "medium", "large"] {
                let small = key == "small"
                sizes[key] = WidgetSizeConfigData.parse(m, small: small, base: .legacy(kind, small: small, quickAction: quickAction), perSize: false)
            }
        }
        return WidgetProfileData(
            id: (m["id"] as? String) ?? "default",
            name: (m["name"] as? String) ?? "LinTin",
            kind: kind,
            themeMode: (m["themeMode"] as? String) ?? "fixed",
            theme: WidgetThemeCode(rawValue: (m["theme"] as? String) ?? "midnight") ?? .midnight,
            lightTheme: WidgetThemeCode(rawValue: (m["lightTheme"] as? String) ?? "morning") ?? .morning,
            darkTheme: WidgetThemeCode(rawValue: (m["darkTheme"] as? String) ?? "midnight") ?? .midnight,
            hideMoney: (m["hideMoney"] as? Bool) == true,
            privacyMode: (m["privacyMode"] as? Bool) == true,
            jarId: m["jarId"] as? String,
            quickAction: quickAction,
            showWeatherOnOverview: (m["showWeatherOnOverview"] as? Bool) ?? true,
            showLoveOnOverview: (m["showLoveOnOverview"] as? Bool) ?? true,
            showLunar: m["showLunar"] as? Bool,
            sizes: sizes,
            lockAction: m["lockAction"] as? String
        )
    }

    /// Dòng âm lịch cho [dayKey] (yyyy-MM-dd theo lịch máy, cùng khoá Dart `widgetDayKey`).
    /// Chỉ Tổng hợp / Lịch trình; profile thiếu showLunar kế thừa showHome / showSchedule. Không tự tính bằng lịch iOS.
    static func lunarLabel(_ root: [String: Any]?, profile: WidgetProfileData, kind: WidgetKindCode, dayKey: String, field: String = "label") -> String? {
        guard kind == .overview || kind == .schedule, let root = root else { return nil }
        let inheritedKey = kind == .schedule ? "showSchedule" : "showHome"
        let enabled = profile.showLunar ?? ((root[inheritedKey] as? Bool) ?? true)
        guard enabled,
              let byDate = root["byDate"] as? [String: Any],
              let day = byDate[dayKey] as? [String: Any],
              let full = day["label"] as? String, !full.isEmpty else { return nil }
        if field == "label" { return full }
        if let text = day[field] as? String, !text.isEmpty { return text }
        return full
    }

    /// Entry hiện tại + entry tại các mốc nửa đêm kế tiếp (cộng ngày theo Calendar, không cộng 86400 giây):
    /// ngày dương/âm và lịch hôm nay vẫn đổi đúng khi app không mở qua đêm, kể cả khi iOS chưa cho tải lại timeline.
    static func timeline(profileId: String?, now: Date, midnights: Int = 7) -> [LHTEntry] {
        let cal = Calendar.current
        let start = cal.startOfDay(for: now)
        var out = [read(profileId: profileId, at: now)]
        if midnights > 0 {
            for i in 1...midnights {
                guard let next = cal.date(byAdding: .day, value: i, to: start) else { break }
                out.append(read(profileId: profileId, at: cal.startOfDay(for: next)))
            }
        }
        return out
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
        // Profile đã bị xoá trong app → về cấu hình Mặc định (không hiện widget trống), rồi profile đầu tiên.
        let profile = profiles.first(where: { $0.id == targetId })
            ?? profiles.first(where: { $0.id == defId })
            ?? profiles.first ?? .fallback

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

        // Thiếu dữ liệu ≠ 0: hiện "Chưa đồng bộ". Ẩn tiền HOẶC riêng tư → che cả ba giá trị.
        let notSynced = "Chưa đồng bộ"
        let moneyMasked = hideMoney || profile.privacyMode
        let monthKnown = rawExpense != nil || rawIncome != nil
        let balanceRaw = (fin?["totalBalance"] as? String) ?? (ov?["totalBalance"] as? String)
        let balanceKnown = balanceRaw != nil && ((fin?["balanceKnown"] as? Bool) ?? (ov?["balanceKnown"] as? Bool) ?? true)
        var expense = rawExpense ?? notSynced
        var income = rawIncome ?? notSynced
        var balance = balanceKnown ? (balanceRaw ?? notSynced) : notSynced
        var monthRolled = false   // sang tháng mới khi app chưa mở: thu/chi = 0, bỏ số rút gọn / chênh lệch cũ
        if moneyMasked {
            expense = "••••••"
            income = "••••••"
            balance = "••••••"
        } else if monthKnown, let endStr = (ov?["monthEnd"] as? String) ?? d?.string(forKey: "month_end"), let endDate = df.date(from: endStr) {
            if today >= cal.startOfDay(for: endDate) {
                let sym = d?.string(forKey: "cur_symbol") ?? "₫"
                let before = d?.bool(forKey: "cur_before") ?? false
                expense = before ? "\(sym)0" : "0 \(sym)"
                income = expense
                monthRolled = true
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
                remainingText: hideMoney ? "••••••" : ((j["remainingText"] as? String) ?? ""),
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
            balanceKnown: balanceKnown,
            monthKnown: monthKnown,
            moneyMasked: moneyMasked,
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
            jars: jars,
            lunarRoot: json?["lunar"] as? [String: Any],
            dayKey: todayStr,
            monthExpenseShort: moneyMasked ? "••••••" : (monthRolled ? "" : ((ov?["monthExpenseShort"] as? String) ?? "")),
            monthIncomeShort: moneyMasked ? "••••••" : (monthRolled ? "" : ((ov?["monthIncomeShort"] as? String) ?? "")),
            totalBalanceShort: moneyMasked ? "••••••" : (balanceKnown ? ((fin?["totalBalanceShort"] as? String) ?? "") : ""),
            monthNet: moneyMasked ? "••••••" : (monthRolled ? "" : ((fin?["monthNet"] as? String) ?? "")),
            monthNetShort: moneyMasked ? "••••••" : (monthRolled ? "" : ((fin?["monthNetShort"] as? String) ?? "")),
            periodsRoot: json?["periods"] as? [String: Any],
            disabledActions: Set((json?["disabledActions"] as? [String]) ?? []),
            lockDisabledActions: Set((json?["lockDisabledActions"] as? [String]) ?? (json?["disabledActions"] as? [String]) ?? [])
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
    /// Độ phủ nền 0…0.6 (mặc định: Tổng hợp 0, loại khác 0.32 — như trước).
    let overlay: Double

    var body: some View {
        GeometryReader { geo in
            let dark = palette.code == .midnight || palette.code == .nightCat
            ZStack {
                if let image = WidgetArtwork.render(palette.code, size: geo.size) {
                    Image(uiImage: image).renderingMode(.original).resizable().accessibilityHidden(true)
                } else {
                    LinearGradient(colors: [palette.bg1, palette.bg2], startPoint: .topLeading, endPoint: .bottomTrailing)
                }
                if overlay > 0 {
                    (dark ? Color.black : Color.white).opacity(overlay)
                }
                if palette.code == .sakura {
                    LinearGradient(colors: [palette.bg1.opacity(0.62), .clear], startPoint: .top, endPoint: .center)
                }
            }.frame(width: geo.size.width, height: geo.size.height).clipped()
        }
    }
}

private struct WidgetBackgroundCompat: ViewModifier {
    let overlay: Double
    let palette: ThemePalette
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.containerBackground(for: .widget) {
                ThemeBackgroundLayer(palette: palette, overlay: overlay)
            }
        } else {
            content
                .padding()
                .background(ThemeBackgroundLayer(palette: palette, overlay: overlay))
        }
    }
}

/// iOS 17 đòi mọi widget khai báo nền, kể cả màn hình khoá (hệ thống tự bỏ nền ở đó).
private struct LockBackgroundCompat: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.containerBackground(for: .widget) { Color.clear }
        } else {
            content
        }
    }
}

/// Cỡ chữ của cỡ widget: chữ dùng kiểu hệ thống (.caption…) theo dynamicTypeSize (iOS 15+); chữ cỡ cố định nhân `fs`.
/// "Vừa" (1.0) không đụng tới — giữ Dynamic Type của người dùng như trước.
private struct FontScaleCompat: ViewModifier {
    let scale: CGFloat
    func body(content: Content) -> some View {
        if scale < 1 {
            content.dynamicTypeSize(.medium)
        } else if scale > 1 {
            content.dynamicTypeSize(.xLarge)
        } else {
            content
        }
    }
}

// MARK: - Views

struct LHTWidgetView: View {
    var entry: LHTEntry
    @Environment(\.widgetFamily) var family
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        let p = ThemePalette.of(entry.profile.resolvedTheme(colorScheme)).withAccent(cfg.style.accent)
        if #available(iOS 16.0, *), family == .accessoryCircular || family == .accessoryRectangular || family == .accessoryInline {
            lockScreenView(p)
                .modifier(LockBackgroundCompat())
        } else {
            homeContent(p)
                .padding(cfg.style.extraPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .foregroundStyle(p.fg)
                .modifier(FontScaleCompat(scale: fs))
                .modifier(WidgetBackgroundCompat(overlay: cfg.style.overlayFor(kind), palette: p))
                .widgetURL(primaryURL)
        }
    }

    /// Widget đang ở màn hình khoá.
    private var onLockScreen: Bool {
        if #available(iOS 16.0, *) {
            return family == .accessoryCircular || family == .accessoryRectangular || family == .accessoryInline
        }
        return false
    }

    /// "Thao tác chính" chọn riêng cho widget này, nếu chức năng còn dùng được. Tắt / không có quyền → về cấu hình đã lưu.
    private var chosenPrimary: WidgetActionCode? {
        guard let a = entry.primaryOverride, enabled(a) else { return nil }
        return a
    }

    /// Thao tác [a] đã có nút riêng trên widget cỡ vừa / lớn.
    private func hasButton(_ a: WidgetActionCode) -> Bool {
        if kind == .quickActions && cfg.showQuickActions && buttons.isEmpty { return [.income, .expense, .scan, .event].contains(a) }
        return buttons.contains(a)
    }

    /// Nội dung màn hình chính. Có "Thao tác chính" riêng: cỡ nhỏ thành một thẻ biểu tượng lớn; cỡ vừa / lớn thêm một nút ghi rõ thao tác
    /// (trừ khi thao tác đó đã có nút), phần còn lại giữ nguyên.
    ///
    /// Trả về AnyView có chủ đích, và mainView chỉ gọi một lần: kiểu của mainView đã gồm mọi loại widget. Lồng nó nhiều lần
    /// trong một @ViewBuilder làm kiểu của `body` phình quá mức, Xcode báo "defines the opaque type in terms of itself" và dừng bản dựng.
    private func homeContent(_ p: ThemePalette) -> AnyView {
        if family == .systemSmall && chosenPrimary != nil { return AnyView(quickActionsView(p)) }
        let main = AnyView(mainView(p))
        guard let a = chosenPrimary, !hasButton(a) else { return main }
        let rest = main.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        if family == .systemLarge {
            return AnyView(VStack(spacing: 8) {
                primaryButton(a, p: p, tall: false)
                rest
            })
        }
        return AnyView(HStack(spacing: 8) {
            rest
            primaryButton(a, p: p, tall: true)
        })
    }

    /// Nút "Thao tác chính" ở cỡ vừa (cột đứng bên phải) và cỡ lớn (thanh ngang trên cùng).
    private func primaryButton(_ a: WidgetActionCode, p: ThemePalette, tall: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Link(destination: actionURL(a)) {
            Group {
                if tall {
                    VStack(spacing: 6) {
                        Image(systemName: a.symbol).font(.title2).foregroundStyle(p.accent)
                        Text(a.label).font(.caption2).bold().multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.7)
                    }
                    .frame(width: 58)
                    .frame(maxHeight: .infinity)
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: a.symbol).font(.subheadline).foregroundStyle(p.accent)
                        Text(a.label).font(.caption).bold().lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                }
            }
            .padding(.horizontal, 4)
            .background(shape.fill(p.cardTint))
            .overlay(shape.strokeBorder(p.fg.opacity(0.14), lineWidth: 0.6))
        }
        .accessibilityLabel(a.a11y)
    }

    /// Đích chung của cả widget (cỡ nhỏ: mọi phần chỉ về đích này; vừa/lớn: phần không có Link riêng).
    /// defaultAction của cỡ (nếu có) thay đích mặc định theo loại.
    private var primaryURL: URL {
        if let a = chosenPrimary { return actionURL(a) }
        if let d = cfg.defaultAction, let a = WidgetActionCode(rawValue: d), enabled(a) { return actionURL(a) }
        // Chức năng của loại bị tắt / không có quyền → Tổng quan (không mở màn trống).
        if !enabled(kindPrimary) { return WidgetActionCode.home.url() }
        switch kind {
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

    /// Thao tác của đích chung (cỡ nhỏ hiện biểu tượng + nhãn từ CÙNG ID với URL).
    private var primaryAction: WidgetActionCode {
        if let a = chosenPrimary { return a }
        if let d = cfg.defaultAction, let a = WidgetActionCode(rawValue: d), enabled(a) { return a }
        return enabled(kindPrimary) ? kindPrimary : .home
    }

    /// Thao tác đúng ID được phép chạy (chức năng bật & có quyền) — khớp `disabledActions` của resolveWidgetLayout.
    private func enabled(_ a: WidgetActionCode) -> Bool {
        !(onLockScreen ? entry.lockDisabledActions : entry.disabledActions).contains(a.rawValue)
    }

    /// Đích mặc định theo loại (chưa xét defaultAction) — khớp widgetKindPrimary.
    private var kindPrimary: WidgetActionCode {
        switch kind {
        case .overview: return .home
        case .finance: return .transactions
        case .schedule: return .schedule
        case .love: return .love
        case .weather: return .weather
        case .streak: return .feed
        case .jars: return (entry.profile.jarId ?? entry.jars.first?.id) == nil ? .jars : .jarDetail
        case .quickActions: return family == .systemSmall ? WidgetActionCode.legacy(entry.profile.quickAction) : .home
        }
    }

    // MARK: Bố cục chung (mục 0) — vùng chính + cụm tiền + hàng nút, dùng cho cả 8 loại. Quy tắc khớp resolveWidgetLayout (Dart).

    private var sizeKey: String { family == .systemSmall ? "small" : (family == .systemLarge ? "large" : "medium") }
    private var cfg: WidgetSizeConfigData { entry.profile.sizeConfig(sizeKey) }

    /// Loại nội dung của CỠ này (mỗi cỡ chọn riêng; thiếu → loại chung của profile) — khớp WidgetProfile.kindFor.
    private var kind: WidgetKindCode { cfg.kind.flatMap { WidgetKindCode(rawValue: $0) } ?? entry.profile.kind }
    /// Cỡ chữ (nhân cỡ cố định) và mật độ (nhân khoảng cách) của cỡ — 1.0 = giao diện trước nâng cấp.
    private var fs: CGFloat { cfg.style.fontScale }
    private var dn: CGFloat { cfg.style.spacing }

    /// Âm lịch theo ngày entry và loại của cỡ (Tổng hợp / Lịch trình; showLunar thiếu → kế thừa).
    private var lunarLabel: String? { WidgetReader.lunarLabel(entry.lunarRoot, profile: entry.profile, kind: kind, dayKey: entry.dayKey) }
    private var lunarShort: String? { WidgetReader.lunarLabel(entry.lunarRoot, profile: entry.profile, kind: kind, dayKey: entry.dayKey, field: "short") }

    /// Số tiền hiển thị: rút gọn nếu cỡ bật "Số rút gọn" và có số rút gọn; VoiceOver vẫn dùng chuỗi đầy đủ ở nhãn riêng.
    private var expenseText: String {
        if !isMonthPeriod { return cfg.compactMoney && !entry.moneyMasked ? (periodField("expenseShort") ?? expenseFull) : expenseFull }
        return cfg.compactMoney && !entry.monthExpenseShort.isEmpty ? entry.monthExpenseShort : entry.monthExpense
    }
    private var incomeText: String {
        if !isMonthPeriod { return cfg.compactMoney && !entry.moneyMasked ? (periodField("incomeShort") ?? incomeFull) : incomeFull }
        return cfg.compactMoney && !entry.monthIncomeShort.isEmpty ? entry.monthIncomeShort : entry.monthIncome
    }
    private var balanceText: String { cfg.compactMoney && !entry.totalBalanceShort.isEmpty ? entry.totalBalanceShort : entry.totalBalance }

    // MARK: Kỳ thu/chi (tháng giữ nguyên số liệu cũ; tuần / hôm nay / năm đọc `periods`)

    private var isMonthPeriod: Bool { cfg.moneyPeriod == "month" }
    /// Số liệu kỳ còn hiệu lực cho ngày của entry; nil = thiếu / quá kỳ (hiện "Chưa đồng bộ", không suy ra 0).
    private var periodData: [String: Any]? {
        guard !isMonthPeriod, let pd = entry.periodsRoot?[cfg.moneyPeriod] as? [String: Any] else { return nil }
        if let from = pd["from"] as? String, let until = pd["until"] as? String, !(entry.dayKey >= from && entry.dayKey < until) { return nil }
        return pd
    }
    private func periodField(_ k: String) -> String? {
        guard let v = periodData?[k] as? String, !v.isEmpty else { return nil }
        return v
    }
    /// Nhãn kỳ — khớp `periodLabel` của resolveWidgetLayout.
    private var periodLabel: String {
        if isMonthPeriod { return entry.monthLabel }
        if let l = periodData?["label"] as? String, !l.isEmpty { return l }
        switch cfg.moneyPeriod {
        case "week": return "Tuần này"
        case "today": return "Hôm nay"
        default: return "Năm nay"
        }
    }
    /// Thu/chi kỳ đã có số liệu.
    private var moneyKnown: Bool { isMonthPeriod ? entry.monthKnown : periodField("expense") != nil }
    /// Chuỗi đầy đủ (VoiceOver đọc số đầy đủ kể cả khi hiển thị rút gọn).
    private var expenseFull: String {
        if isMonthPeriod { return entry.monthExpense }
        return entry.moneyMasked ? "••••••" : (periodField("expense") ?? "Chưa đồng bộ")
    }
    private var incomeFull: String {
        if isMonthPeriod { return entry.monthIncome }
        return entry.moneyMasked ? "••••••" : (periodField("income") ?? "Chưa đồng bộ")
    }

    // MARK: Vùng con trong vùng chính (ngày / thời tiết / ngày yêu / lịch hẹn)

    private var subSlots: [String] { kind == .overview ? ["date", "weather", "love", "agenda"] : (kind == .schedule ? ["date", "agenda"] : []) }
    /// Chỉ tách khi người dùng đã gán đích riêng cho ít nhất một vùng con: khi đó vùng chính KHÔNG bọc Link, từng phần bọc Link
    /// riêng (đích riêng → đích vùng chính) — không lồng Link. Chưa gán: giữ nguyên bố cục và đích cũ.
    private var splitMain: Bool { family != .systemSmall && subSlots.contains { cfg.tapActionBySlot[$0] != nil } }
    private var mainURL: URL? { splitMain ? nil : slotURL("main") }

    @ViewBuilder
    private func part<V: View>(_ slot: String, @ViewBuilder _ content: () -> V) -> some View {
        if splitMain { tappable(slotURL(slot) ?? slotURL("main")) { content() } } else { content() }
    }
    /// Nút hiển thị — bỏ nút của chức năng tắt / không có quyền (không vẽ đích chết).
    private var buttons: [WidgetActionCode] { cfg.buttons(small: family == .systemSmall, large: family == .systemLarge).filter { enabled($0) } }
    /// Cụm tiền vẽ riêng (Tài chính: tiền LÀ nội dung chính, không vẽ thêm thẻ).
    private var hasCluster: Bool { (cfg.showBalance || cfg.showMoneyBlock) && kind != .finance }

    /// Cỡ vừa chật: ẩn lịch hẹn / dòng phụ trước, giữ số tiền và nút (khớp `compact` trong resolveWidgetLayout).
    private var composedCompact: Bool {
        family == .systemMedium && ((hasCluster && !buttons.isEmpty) || (cfg.showMoneyBlock && cfg.showBalance)
            || (kind == .finance && !buttons.isEmpty))
    }

    /// Số lịch hẹn tối đa của vùng chính (Lịch trình lớn: "Số dòng tối đa"; Tổng hợp tắt "Lịch hẹn hôm nay" → 0).
    private var agendaLimit: Int {
        if family == .systemSmall || composedCompact { return 0 }
        if kind == .overview && !cfg.flag("overview.agenda") { return 0 }
        if family == .systemLarge {
            if buttons.count > 4 && hasCluster { return 1 }
            return kind == .schedule ? (Int(cfg.choice("schedule.lines")) ?? 3) : 3
        }
        return 1
    }

    /// Số dòng phụ (mốc, kỷ lục, mục tiêu…) tối đa — khớp `extraLimit` của resolveWidgetLayout.
    private var extraLimit: Int {
        if family == .systemSmall || composedCompact { return 0 }
        if family == .systemLarge { return buttons.count > 4 && hasCluster ? 1 : 3 }
        return 1
    }

    /// Lịch hôm nay theo tuỳ chọn Lịch trình: ẩn lịch đã qua, ưu tiên sắp tới, giờ, tiêu đề. Loại khác: nguyên danh sách.
    private var agendaEvents: [(String, String)] {
        var items = entry.todayEvents
        guard kind == .schedule else { return items }
        let cal = Calendar.current
        let now = cal.component(.hour, from: entry.date) * 60 + cal.component(.minute, from: entry.date)
        func past(_ e: (String, String)) -> Bool {
            let parts = e.0.prefix(5).split(separator: ":")
            guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]) else { return false }
            return h * 60 + m < now
        }
        if cfg.flag("schedule.hidePast") { items = items.filter { !past($0) } }
        if cfg.flag("schedule.upcoming") { items = items.filter { !past($0) } + items.filter { past($0) } }
        let showTime = cfg.flag("schedule.time")
        let showTitle = cfg.flag("schedule.titles") && !entry.profile.privacyMode
        return items.map { (showTime ? $0.0 : "", showTitle ? $0.1 : "Có lịch trình") }
    }

    /// Dòng phụ theo tuỳ chọn của loại — khớp `extras` của resolveWidgetLayout.
    private var extraLines: [String] {
        guard family != .systemSmall else { return [] }
        var out: [String] = []
        switch kind {
        case .finance:
            if cfg.flag("finance.net") {
                if isMonthPeriod {
                    let net = cfg.compactMoney && !entry.monthNetShort.isEmpty ? entry.monthNetShort : entry.monthNet
                    out.append("Chênh lệch tháng: " + (net.isEmpty ? "Chưa đồng bộ" : net))
                } else {
                    let net = entry.moneyMasked ? "••••••" : ((cfg.compactMoney ? periodField("netShort") : nil) ?? periodField("net") ?? "Chưa đồng bộ")
                    out.append("Chênh lệch \(periodLabel.lowercased()): " + net)
                }
            }
        case .love:
            if family == .systemLarge && cfg.flag("love.milestone") && !entry.loveMilestone.isEmpty { out.append(entry.loveMilestone) }
        case .streak:
            if cfg.flag("streak.today") { out.append(entry.streakPostedToday ? "✓ Đã đăng hôm nay" : "• Hôm nay chưa đăng") }
        case .jars:
            if let j = selectedJar {
                if cfg.flag("jars.target") && j.hasTarget { out.append("Mục tiêu \(j.targetText)") }
                if cfg.flag("jars.remaining") && j.hasTarget && !j.remainingText.isEmpty { out.append("Còn thiếu \(j.remainingText)") }
            }
        default: break
        }
        return Array(out.prefix(extraLimit))
    }

    private var selectedJar: JarItemData? {
        entry.jars.first(where: { $0.id == entry.profile.jarId }) ?? (entry.profile.jarId == nil ? entry.jars.first : nil)
    }

    /// Nút có sẵn của mẫu chuyên biệt (Hũ lớn: Nạp tiền, Chuỗi: Soạn bài) — chỉ khi hàng nút tắt (không vẽ hai lần).
    @ViewBuilder
    private func builtInRow(_ p: ThemePalette) -> some View {
        let jar = kind == .jars && family == .systemLarge && cfg.flag("jars.deposit") && enabled(.jarDeposit) ? selectedJar : nil
        let compose = kind == .streak && cfg.flag("streak.compose") && enabled(.compose)
        if buttons.isEmpty && family != .systemSmall && (jar != nil || compose) {
            HStack(spacing: 8) {
                if let j = jar {
                    Link(destination: actionURL(.jarDeposit)) {
                        Label("Nạp tiền", systemImage: "plus").font(.caption.bold()).frame(maxWidth: .infinity).padding(.vertical, 6)
                            .background(p.accent.opacity(0.24)).clipShape(Capsule())
                    }
                    .accessibilityLabel("Nạp tiền vào hũ \(j.name)")
                }
                if compose {
                    Link(destination: WidgetActionCode.compose.url()) {
                        Label("Soạn bài", systemImage: "square.and.pencil").font(.caption.bold()).frame(maxWidth: .infinity).padding(.vertical, 6)
                            .background(p.accent.opacity(0.24)).clipShape(Capsule())
                    }
                    .accessibilityLabel(WidgetActionCode.compose.a11y)
                }
            }
        }
    }

    private func actionURL(_ a: WidgetActionCode) -> URL {
        if a == .jarDetail || a == .jarDeposit {
            let ids = entry.jars.map { $0.id }
            if let jid = entry.profile.jarId ?? ids.first, ids.contains(jid) { return a.url(jarId: jid) }
            return WidgetActionCode.jars.url()   // hũ thiếu / đã xoá → danh sách hũ
        }
        return a.url()
    }

    /// Đích riêng của vùng (vừa/lớn). nil = theo widgetURL (không gắn Link). Số dư mặc định mở Tài khoản.
    private func slotURL(_ slot: String) -> URL? {
        if family == .systemSmall { return nil }
        if let id = cfg.tapActionBySlot[slot], let a = WidgetActionCode(rawValue: id), enabled(a) { return actionURL(a) }
        return slot == "balance" && enabled(.accounts) ? WidgetActionCode.accounts.url() : nil
    }

    /// Bọc Link khi vùng có đích riêng — không lồng Link (vùng chính, thẻ tiền và nút là các vùng tách rời).
    @ViewBuilder
    private func tappable<V: View>(_ url: URL?, @ViewBuilder _ content: () -> V) -> some View {
        if let url { Link(destination: url) { content() } } else { content() }
    }

    private func balanceLine(_ p: ThemePalette, large: Bool) -> some View {
        let dark = p.code == .midnight || p.code == .nightCat
        let base = dark ? Color(red: 0.04, green: 0.10, blue: 0.19).opacity(0.82) : Color.white.opacity(0.85)
        let peach = dark ? Color(red: 1, green: 0.81, blue: 0.57) : Color(red: 0.56, green: 0.20, blue: 0.08)
        let shape = RoundedRectangle(cornerRadius: large ? 13 : 10, style: .continuous)
        let label = entry.moneyMasked ? "Số dư hiện tại: đã ẩn"
            : (entry.balanceKnown ? "Số dư hiện tại: \(entry.totalBalance)" : "Số dư hiện tại: chưa đồng bộ")
        return tappable(slotURL("balance")) {
            HStack(spacing: 8) {
                Text("Số dư hiện tại").font(.system(size: fs * (large ? 13 : 11), weight: .medium, design: .rounded))
                    .lineLimit(1).layoutPriority(1)
                Spacer(minLength: 4)
                Text(balanceText)
                    .font(.system(size: fs * (large ? 17 : 14), weight: .bold, design: .rounded))
                    .monospacedDigit().foregroundStyle(peach)
                    .lineLimit(1).minimumScaleFactor(0.4).allowsTightening(true)
            }
            .padding(.horizontal, large ? 11 : 9).padding(.vertical, large ? 7 : 3)
            .frame(maxWidth: .infinity)
            .background(shape.fill(base))
            .overlay(shape.strokeBorder(Color.white.opacity(0.30), lineWidth: 0.8))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    /// Cụm tiền: dòng số dư (nếu bật) phía trên hai thẻ kính tháng (dùng lại glassAmount của mẫu B).
    @ViewBuilder
    private func moneyCluster(_ p: ThemePalette, large: Bool, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: (large ? 6 : 3) * dn) {
            if cfg.showBalance { balanceLine(p, large: large) }
            if cfg.showMoneyBlock {
                // Thứ tự thẻ: Chi · Thu (mặc định) hoặc Thu · Chi ("Đổi vị trí thu/chi") — khớp resolveWidgetLayout.
                HStack(spacing: large ? 8 : 6) {
                    ForEach(cardOrder, id: \.self) { income in
                        tappable(slotURL(income ? "income" : "expense")) { glassAmount(p, income: income, large: large, compact: compact) }
                    }
                }
            }
        }
    }

    /// Thẻ hiện theo moneyMetric, theo thứ tự (false = chi, true = thu).
    private var cardOrder: [Bool] {
        var out: [Bool] = []
        if cfg.moneyMetric != "income" { out.append(false) }
        if cfg.moneyMetric != "expense" { out.append(true) }
        return cfg.incomeFirst && out.count == 2 ? out.reversed() : out
    }

    /// Nhãn dưới biểu tượng nút (Thao tác nhanh có thể tắt để chỉ còn biểu tượng).
    private var showButtonLabels: Bool { kind != .quickActions || cfg.flag("quick.labels") }

    /// Số cột hàng nút — khớp `columns` của resolveWidgetLayout: tối đa 4; Thao tác nhanh lớn "Lưới" → 2 cột khi 3–4 nút.
    private var dockColumns: Int {
        let n = buttons.count
        if kind == .quickActions && family == .systemLarge && cfg.choice("quick.layout") == "grid" && n > 2 && n <= 4 { return 2 }
        return min(4, max(1, n))
    }

    /// Hàng nút: tối đa 4 cột; lớn 5–8 nút → 2 hàng. Mỗi nút một Link, biểu tượng/nhãn/URL từ cùng ID.
    private func dock(_ p: ThemePalette, large: Bool) -> some View {
        let items = buttons
        let cols = dockColumns
        let rows: [[WidgetActionCode]] = stride(from: 0, to: items.count, by: cols).map { Array(items[$0..<min($0 + cols, items.count)]) }
        return VStack(spacing: (large ? 6 : 4) * dn) {
            ForEach(rows.indices, id: \.self) { r in
                HStack(spacing: large ? 6 : 4) {
                    ForEach(rows[r], id: \.self) { act in dockCell(act, p: p, large: large) }
                    if rows[r].count < cols {
                        ForEach(0..<(cols - rows[r].count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                    }
                }
            }
        }
    }

    private func dockCell(_ act: WidgetActionCode, p: ThemePalette, large: Bool) -> some View {
        Link(destination: actionURL(act)) {
            VStack(spacing: 2) {
                Image(systemName: cfg.symbol(act)).font(.system(size: fs * (large ? 15 : 13) * (showButtonLabels ? 1 : 1.4), weight: .semibold)).foregroundStyle(p.accent)
                if showButtonLabels {
                    Text(cfg.label(act)).font(.system(size: fs * (large ? 11 : 9.5), weight: .semibold, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, large ? 7 : 4)
            .background(RoundedRectangle(cornerRadius: large ? 12 : 10, style: .continuous).fill(p.cardTint))
            .overlay(RoundedRectangle(cornerRadius: large ? 12 : 10, style: .continuous).strokeBorder(p.fg.opacity(0.14), lineWidth: 0.6))
        }
        .accessibilityLabel(act.a11y)
    }

    /// Cụm dưới cùng: tiền + nút. Đảo vị trí hàng nút di chuyển CẢ cụm tiền.
    @ViewBuilder
    private func bundle(_ p: ThemePalette, large: Bool, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: (large ? 8 : (compact ? 3 : 4)) * dn) {
            if cfg.quickPlacement == "above" {
                if !buttons.isEmpty { dock(p, large: large) }
                if hasCluster { moneyCluster(p, large: large, compact: compact) }
            } else {
                if hasCluster { moneyCluster(p, large: large, compact: compact) }
                if !buttons.isEmpty { dock(p, large: large) }
            }
        }
    }

    /// Loại chuyên biệt giữ NGUYÊN giao diện cũ khi chưa ghép khối nào (cấu hình cũ không đổi).
    private var usesLegacyKindView: Bool { buttons.isEmpty && !hasCluster }

    /// Vùng chính rút gọn khi ghép hai khối (mọi loại trừ Tổng hợp / Tài chính có bố cục riêng). Tuỳ chọn theo loại khớp
    /// resolveWidgetLayout (headline / detail / agenda / extras).
    @ViewBuilder
    private func composedMain(_ p: ThemePalette, large: Bool, compact: Bool) -> some View {
        let headSize: CGFloat = large ? 18 : (compact ? 13 : 15)
        VStack(alignment: .leading, spacing: (large ? 5 : 2) * dn) {
            if !entry.hasData {
                Text("LinTin").font(.system(size: fs * (headSize), weight: .bold, design: .rounded)).foregroundStyle(p.accent)
                Text("Mở LinTin để đồng bộ dữ liệu").font(.caption2).foregroundStyle(p.muted)
            } else {
                switch kind {
                case .schedule:
                    let cal = Calendar.current
                    let solar = "Lịch hôm nay · \(cal.component(.day, from: entry.date))/\(cal.component(.month, from: entry.date))"
                    // Cỡ vừa chật: âm lịch nối cùng dòng; còn lại (kể cả cỡ nhỏ) là dòng riêng — khớp preview Flutter.
                    part("date") {
                        VStack(alignment: .leading, spacing: 2) {
                            if let lunar = lunarShort, compact && family == .systemMedium {
                                Text("\(solar) · \(lunar)").font(.system(size: fs * (headSize), weight: .bold, design: .rounded))
                            } else {
                                Text(solar).font(.system(size: fs * (headSize), weight: .bold, design: .rounded))
                                if let lunar = lunarLabel {
                                    Text(lunar).font(.caption2).fontWeight(.semibold).foregroundStyle(p.muted)
                                }
                            }
                        }
                    }
                    if agendaLimit > 0 {
                        part("agenda") {
                            VStack(alignment: .leading, spacing: 2) {
                                let events = agendaEvents
                                if events.isEmpty {
                                    Text("Không có lịch trình hôm nay").font(.caption).foregroundStyle(p.muted)
                                } else {
                                    ForEach(Array(events.prefix(agendaLimit).enumerated()), id: \.offset) { i, ev in
                                        let last: Bool = i == min(agendaLimit, events.count) - 1 && events.count > agendaLimit
                                        let more: String = last ? " · +\(events.count - agendaLimit)" : ""
                                        Text([ev.0, ev.1].filter { !$0.isEmpty }.joined(separator: " · ") + more).font(.caption).lineLimit(1)
                                    }
                                }
                            }
                        }
                    }
                case .love:
                    Text(entry.loveDays > 0 ? "♥ \(entry.loveDays) ngày" : "Chưa đặt ngày")
                        .font(.system(size: fs * (headSize), weight: .bold, design: .rounded))
                    if !compact { Text(cfg.flag("love.name") ? entry.loveCoupleName : "Bên nhau").font(.caption).foregroundStyle(p.muted).lineLimit(1) }
                case .weather:
                    let showTemp = cfg.flag("weather.temp") && entry.weatherTemp != "--°"
                    Text(showTemp ? "\(entry.weatherTemp) · \(entry.weatherLabel)" : entry.weatherLabel)
                        .font(.system(size: fs * (headSize), weight: .bold, design: .rounded))
                    let detail = [cfg.flag("weather.cond") ? entry.weatherCond : "", cfg.flag("weather.minMax") ? entry.weatherMinMax : ""].filter { !$0.isEmpty }
                    if !compact && !detail.isEmpty { Text(detail.joined(separator: " · ")).font(.caption).foregroundStyle(p.muted).lineLimit(1) }
                case .streak:
                    Text("🔥 \(entry.streakDays) ngày liên tiếp").font(.system(size: fs * (headSize), weight: .bold, design: .rounded))
                    if !compact && cfg.flag("streak.longest") { Text("Kỷ lục \(entry.streakLongest) ngày").font(.caption).foregroundStyle(p.muted) }
                case .jars:
                    if let j = selectedJar {
                        Text("Hũ · \(j.name)").font(.system(size: fs * (headSize), weight: .bold, design: .rounded))
                        if !compact {
                            Text(entry.moneyMasked ? "Đã đạt \(j.pctInt)% mục tiêu" : "\(j.savedText) · \(j.pctInt)%").font(.caption).foregroundStyle(p.muted)
                            if j.hasTarget && cfg.flag("jars.progress") { ProgressView(value: min(max(j.pct, 0), 1)).tint(p.accent) }
                        }
                    } else {
                        Text("Hũ tiết kiệm").font(.system(size: fs * (headSize), weight: .bold, design: .rounded))
                        Text(entry.jars.isEmpty ? "Chưa có hũ tiết kiệm" : "Hũ đã chọn không còn — chọn lại trong app")
                            .font(.caption2).foregroundStyle(p.muted)
                    }
                default:
                    Text("Nhập nhanh").font(.system(size: fs * (headSize), weight: .bold, design: .rounded))
                    if buttons.isEmpty && !hasCluster {
                        Text("Bật hàng nút trong Cài đặt → Widget").font(.caption2).foregroundStyle(p.muted)
                    }
                }
                ForEach(extraLines, id: \.self) { line in
                    Text(line).font(.system(size: fs * (11.5), weight: .semibold, design: .rounded)).foregroundStyle(p.accent).lineLimit(1)
                }
            }
        }
        .lineLimit(1).minimumScaleFactor(0.75)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func composedView(_ p: ThemePalette) -> some View {
        let large = family == .systemLarge
        let compact = composedCompact
        VStack(alignment: .leading, spacing: (large ? 10 : (compact ? 3 : 5)) * dn) {
            tappable(mainURL) { composedMain(p, large: large, compact: compact) }
            builtInRow(p)
            Spacer(minLength: 0)
            bundle(p, large: large, compact: compact)
        }
    }

    // Cỡ nhỏ: một chỉ số + MỘT đích chạm chung (widgetURL) — không Link.
    private func smallMetric(_ p: ThemePalette) -> some View {
        let m = cfg.moneyMetric
        let month = periodLabel.lowercased()
        let label: String
        let value: String
        let full: String   // VoiceOver đọc số đầy đủ kể cả khi hiển thị rút gọn
        switch m {
        case "balance": label = "Số dư hiện tại"; value = balanceText; full = entry.totalBalance
        case "income": label = "Thu " + month; value = incomeText; full = incomeFull
        default: label = "Chi " + month; value = expenseText; full = expenseFull
        }
        return VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: fs * (11), weight: .medium, design: .rounded)).foregroundStyle(p.muted).lineLimit(1)
            Text(value).font(.system(size: fs * (19), weight: .bold, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.45)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.moneyMasked ? "\(label): đã ẩn" : "\(label): \(full)")
    }

    private func smallPill(_ p: ThemePalette) -> some View {
        HStack(spacing: 5) {
            Image(systemName: cfg.symbol(primaryAction)).foregroundStyle(p.accent)
            Text(primaryAction.label).lineLimit(1).minimumScaleFactor(0.7)
        }
        .font(.system(size: fs * (12), weight: .semibold, design: .rounded))
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(Capsule().fill(p.cardTint))
        .accessibilityLabel(primaryAction.a11y)
    }

    @ViewBuilder
    private func smallComposed(_ p: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            composedMain(p, large: false, compact: true)
            Spacer(minLength: 0)
            if cfg.showMoneyBlock { smallMetric(p) }
            if cfg.showQuickActions { smallPill(p) }
        }
    }

    /// Thao tác của widget màn hình khoá: lựa chọn riêng của widget → cấu hình đã lưu → nil (số liệu tháng như trước).
    private var lockAction: WidgetActionCode? {
        if let a = chosenPrimary { return a }
        guard let d = entry.profile.lockAction, let a = WidgetActionCode(rawValue: d), a.isButton, enabled(a) else { return nil }
        return a
    }

    @available(iOS 16.0, *)
    @ViewBuilder
    private func lockScreenView(_ p: ThemePalette) -> some View {
        if let a = lockAction {
            lockActionView(a)
                .widgetURL(actionURL(a))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(a.a11y)
        } else {
            lockSummaryView(p)
        }
    }

    /// Màn hình khoá dạng thao tác: chỉ biểu tượng và nhãn, không có số tiền, ghi chú hay lời đã nói.
    @available(iOS 16.0, *)
    @ViewBuilder
    private func lockActionView(_ a: WidgetActionCode) -> some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: a.symbol).font(.title2)
            }
        case .accessoryInline:
            Label(a.label, systemImage: a.symbol)
        default:
            HStack(spacing: 8) {
                Image(systemName: a.symbol).font(.title2)
                Text(a.label).font(.headline).lineLimit(2).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    @available(iOS 16.0, *)
    @ViewBuilder
    private func lockSummaryView(_ p: ThemePalette) -> some View {
        switch family {
        case .accessoryCircular:
            VStack(spacing: 1) {
                Image(systemName: "wallet.pass.fill").font(.caption)
                Text(kind == .love && entry.loveDays > 0 ? "\(entry.loveDays)d" : "LinTin")
                    .font(.caption2).bold()
            }
        case .accessoryInline:
            Text(entry.profile.hideMoney ? "LinTin · Đã ẩn số liệu" : "Chi \(entry.monthLabel): \(expenseText)")
        default:
            VStack(alignment: .leading, spacing: 2) {
                Text("LinTin · \(entry.monthLabel)").font(.caption2).bold()
                Text(entry.profile.hideMoney ? "••••••" : expenseText).font(.headline)
                if let first = entry.todayEvents.first {
                    Text("\(first.0) \(first.1)").font(.caption2).lineLimit(1)
                }
            }
        }
    }

    @ViewBuilder
    private func mainView(_ p: ThemePalette) -> some View {
        let kind = kind
        let small = family == .systemSmall
        if kind == .overview {
            // Bố cục C + hai thẻ kính B. Thiếu dữ liệu: giữ màn chờ cũ, trừ khi đã bật hàng nút (nút vẫn bấm được).
            if entry.hasData || !buttons.isEmpty || (small && cfg.showQuickActions) { overviewView(p) } else { syncPlaceholder(p) }
        } else if kind == .finance {
            if entry.hasData || !buttons.isEmpty { financeView(p) } else { syncPlaceholder(p) }
        } else if small {
            if kind == .quickActions || (!cfg.showMoneyBlock && !cfg.showQuickActions) {
                if !entry.hasData && kind != .quickActions { syncPlaceholder(p) } else { legacyKindView(p) }
            } else {
                smallComposed(p)
            }
        } else if kind == .quickActions && buttons.isEmpty && !hasCluster {
            composedView(p)       // đã tắt hàng nút và số tiền: tiêu đề + gợi ý, không vẽ 4 ô cũ
        } else if usesLegacyKindView {
            if !entry.hasData && kind != .quickActions { syncPlaceholder(p) } else { legacyKindView(p) }
        } else if kind == .quickActions && !hasCluster {
            quickActionsView(p)   // 4 ô cũ (hoặc danh sách đã chọn) lấp đầy khung
        } else {
            composedView(p)       // thiếu dữ liệu: vùng chính báo "Mở LinTin…", nút vẫn bấm được
        }
    }

    private func syncPlaceholder(_ p: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("LinTin").font(.headline).foregroundStyle(p.accent)
            Text("Mở LinTin để đồng bộ dữ liệu").font(.caption).foregroundStyle(p.muted)
        }
    }

    @ViewBuilder
    private func legacyKindView(_ p: ThemePalette) -> some View {
        switch kind {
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

    private func money(_ p: ThemePalette, income: Bool, size: CGFloat) -> some View {
        let month = periodLabel.lowercased().components(separatedBy: "/").first ?? periodLabel
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text((income ? "Thu " : "Chi ") + month)
                Image(systemName: income ? "arrow.down.left" : "arrow.up.right")
                    .foregroundStyle(income ? p.accent : Color(red: 0.96, green: 0.40, blue: 0.43))
            }
            .font(.system(size: fs * (12), weight: .medium, design: .rounded))
            .lineLimit(1).minimumScaleFactor(0.78)
            Text(income ? incomeText : expenseText)
                .font(.system(size: fs * (size), weight: .bold, design: .rounded))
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
            .font(.system(size: fs * (13), weight: .semibold, design: .rounded))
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
                if cfg.showMoneyBlock {
                    switch cfg.moneyMetric {
                    case "income": money(p, income: true, size: 20)
                    case "balance": smallMetric(p)
                    default: money(p, income: false, size: 20)
                    }
                } else {
                    overviewHeaderCompact(p)
                }
                together(p)
                if cfg.showQuickActions {
                    Spacer(minLength: 0)
                    smallPill(p)
                }
            }
        } else if cfg.customSectionOrder {
            overviewOrderedView(p)
        } else {
            GeometryReader { geo in
                let large = family == .systemLarge
                let tight = composedCompact
                let compact = tight || (!large && geo.size.height < 125)
                let gap: CGFloat = (large ? 12 : (compact ? 3 : 6)) * dn
                VStack(alignment: .leading, spacing: gap) {
                    tappable(mainURL) {
                        VStack(alignment: .leading, spacing: gap) {
                            if tight { overviewHeaderCompact(p) } else { overviewHeader(p, large: large) }
                            if agendaLimit > 0 { part("agenda") { overviewAgenda(p, large: large, limit: agendaLimit) } }
                        }
                    }
                    Spacer(minLength: 0)
                    bundle(p, large: large, compact: compact)
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
        }
    }

    // MARK: Tổng hợp theo thứ tự nhóm tuỳ chỉnh (khớp widgetOverviewBlocks / widgetOverviewSpacerAt bên Dart)

    /// Khối dọc: "date" mang theo huy hiệu thời tiết / ngày yêu đứng NGAY sau nó; đứng chỗ khác → dòng riêng.
    static func overviewBlocks(_ order: [String]) -> [(id: String, badges: [String])] {
        var out: [(id: String, badges: [String])] = []
        var i = 0
        while i < order.count {
            let id = order[i]
            if id == "date" {
                var badges: [String] = []
                var j = i + 1
                while j < order.count && (order[j] == "weather" || order[j] == "love") {
                    badges.append(order[j])
                    j += 1
                }
                out.append((id: id, badges: badges))
                i = j
            } else {
                out.append((id: id, badges: []))
                i += 1
            }
        }
        return out
    }

    /// Khoảng trống co giãn đứng trước dãy cuối chỉ gồm tiền / nút (không có → cuối).
    static func overviewSpacerAt(_ blocks: [(id: String, badges: [String])]) -> Int {
        var k = blocks.count
        while k > 0 && (blocks[k - 1].id == "money" || blocks[k - 1].id == "quick") { k -= 1 }
        return k
    }

    @ViewBuilder
    private func overviewOrderedView(_ p: ThemePalette) -> some View {
        GeometryReader { geo in
            let large = family == .systemLarge
            let tight = composedCompact
            let compact = tight || (!large && geo.size.height < 125)
            let gap: CGFloat = (large ? 12 : (compact ? 3 : 6)) * dn
            let blocks = LHTWidgetView.overviewBlocks(cfg.effectiveSectionOrder)
            let cut = LHTWidgetView.overviewSpacerAt(blocks)
            VStack(alignment: .leading, spacing: gap) {
                ForEach(0..<blocks.count, id: \.self) { i in
                    if i == cut { Spacer(minLength: 0) }
                    orderedBlock(blocks[i].id, badges: blocks[i].badges, p: p, large: large, tight: tight, compact: compact)
                }
                if cut == blocks.count { Spacer(minLength: 0) }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }

    /// Một khối của Tổng hợp. Phần thuộc vùng chính bọc Link vùng chính riêng từng khối; tiền / nút có Link riêng — không lồng Link.
    @ViewBuilder
    private func orderedBlock(_ id: String, badges: [String], p: ThemePalette, large: Bool, tight: Bool, compact: Bool) -> some View {
        switch id {
        case "date":
            tappable(mainURL) {
                if tight { overviewHeaderCompact(p, badges: badges) } else { overviewHeader(p, large: large, badges: badges) }
            }
        case "weather", "love":
            if badgeVisible(id) {
                tappable(mainURL) {
                    badge(id)
                        .font(.system(size: fs * (large ? 13 : 11), weight: .semibold, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .padding(.horizontal, 9).padding(.vertical, 3)
                        .background(Capsule().fill(p.cardTint))
                }
            }
        case "agenda":
            if agendaLimit > 0 { tappable(mainURL) { part("agenda") { overviewAgenda(p, large: large, limit: agendaLimit) } } }
        case "money":
            if hasCluster { moneyCluster(p, large: large, compact: compact) }
        default:
            if !buttons.isEmpty { dock(p, large: large) }
        }
    }

    private func badgeVisible(_ id: String) -> Bool {
        if id == "weather" { return entry.profile.showWeatherOnOverview && !entry.weatherTemp.isEmpty && entry.weatherTemp != "--°" }
        return entry.profile.showLoveOnOverview && entry.loveDays > 0
    }

    /// Huy hiệu thời tiết / ngày yêu (vùng con "weather" / "love").
    @ViewBuilder
    private func badge(_ id: String) -> some View {
        if badgeVisible(id) {
            if id == "weather" {
                part("weather") {
                    HStack(spacing: 4) {
                        Image(systemName: weatherSymbol)
                        Text(entry.weatherTemp)
                    }
                }
            } else {
                part("love") {
                    HStack(spacing: 4) {
                        Image(systemName: "heart.fill").foregroundStyle(Color(red: 0.98, green: 0.35, blue: 0.51))
                        Text("\(entry.loveDays) ngày")
                    }
                }
            }
        }
    }

    /// Huy hiệu trong hàng ngày: nil = như cũ (thời tiết rồi ngày yêu); có thứ tự → theo thứ tự đó.
    @ViewBuilder
    private func headerBadges(_ badges: [String]?) -> some View {
        if let badges = badges {
            ForEach(badges, id: \.self) { id in badge(id) }
        } else {
            overviewBadges()
        }
    }

    /// Dòng ngày một hàng (cỡ vừa khi ghép số dư/thẻ + nút, cỡ nhỏ khi tắt số tiền).
    private func overviewHeaderCompact(_ p: ThemePalette, badges: [String]? = nil) -> some View {
        let cal = Calendar(identifier: .gregorian)
        let days = ["Chủ nhật", "Thứ Hai", "Thứ Ba", "Thứ Tư", "Thứ Năm", "Thứ Sáu", "Thứ Bảy"]
        let weekday = days[cal.component(.weekday, from: entry.date) - 1]
        let solar = "\(weekday) · \(cal.component(.day, from: entry.date))/\(cal.component(.month, from: entry.date))"
        return HStack(spacing: 6) {
            if family == .systemSmall {
                // Cỡ nhỏ: âm lịch là dòng riêng (không đủ ngang để nối)
                VStack(alignment: .leading, spacing: 1) {
                    Text(solar).fontWeight(.bold)
                    if let lunar = lunarLabel {
                        Text(lunar).font(.system(size: fs * (11), weight: .semibold, design: .rounded)).foregroundStyle(p.muted)
                    }
                }
            } else {
                part("date") { Text(lunarShort.map { "\(solar) · \($0)" } ?? solar).fontWeight(.bold) }
            }
            Spacer(minLength: 0)
            if family != .systemSmall { headerBadges(badges) }
        }
        .padding(.trailing, p.code == .midnight && family != .systemSmall ? 15 : 0)
        .font(.system(size: fs * (family == .systemSmall ? 13 : 12), weight: .medium, design: .rounded))
        .lineLimit(1).minimumScaleFactor(0.72)
    }

    private func overviewHeader(_ p: ThemePalette, large: Bool, badges: [String]? = nil) -> some View {
        let cal = Calendar(identifier: .gregorian)
        let days = ["Chủ nhật", "Thứ Hai", "Thứ Ba", "Thứ Tư", "Thứ Năm", "Thứ Sáu", "Thứ Bảy"]
        let weekday = days[cal.component(.weekday, from: entry.date) - 1]
        return HStack(spacing: large ? 10 : 6) {
            // Khối ngày (số ngày + thứ/tháng/âm lịch) là MỘT vùng con "date" khi đã gán đích riêng.
            part("date") {
                HStack(spacing: large ? 10 : 6) {
                    Text("\(cal.component(.day, from: entry.date))")
                        .font(.system(size: fs * (large ? 46 : 30), weight: .bold, design: .rounded))
                    Capsule().fill(p.fg.opacity(0.35)).frame(width: 1, height: large ? 35 : 24)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(weekday).fontWeight(.bold)
                        // Vừa: âm lịch cùng dòng tháng; lớn: dòng riêng (khớp preview Flutter)
                        if let lunar = lunarShort, !large {
                            Text("Tháng \(cal.component(.month, from: entry.date)) · \(lunar)")
                        } else {
                            Text("Tháng \(cal.component(.month, from: entry.date))")
                        }
                        if let lunar = lunarLabel, large {
                            Text(lunar).font(.system(size: fs * (12), weight: .semibold, design: .rounded)).foregroundStyle(p.muted)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            if large {
                VStack(alignment: .leading, spacing: 3) { headerBadges(badges) }
            } else {
                headerBadges(badges)
            }
        }
        .padding(.trailing, p.code == .midnight ? (large ? 32 : 15) : 0)
        .font(.system(size: fs * (large ? 15 : 11), weight: .medium, design: .rounded))
        .lineLimit(1).minimumScaleFactor(0.72)
    }

    @ViewBuilder
    private func overviewBadges() -> some View {
        if entry.profile.showWeatherOnOverview && !entry.weatherTemp.isEmpty && entry.weatherTemp != "--°" {
            part("weather") {
                HStack(spacing: 4) {
                    Image(systemName: weatherSymbol)
                    Text(entry.weatherTemp)
                }
            }
        }
        if entry.profile.showLoveOnOverview && entry.loveDays > 0 {
            part("love") {
                HStack(spacing: 4) {
                    Image(systemName: "heart.fill").foregroundStyle(Color(red: 0.98, green: 0.35, blue: 0.51))
                    Text("\(entry.loveDays) ngày")
                }
            }
        }
    }

    private func overviewAgenda(_ p: ThemePalette, large: Bool, limit: Int) -> some View {
        let now = Calendar.current.component(.hour, from: entry.date) * 60
            + Calendar.current.component(.minute, from: entry.date)
        let items = entry.todayEvents.map { event -> (time: String, title: String, past: Bool) in
            let parts = event.0.prefix(5).split(separator: ":")
            if parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]) {
                return (event.0, event.1, h * 60 + m < now)
            }
            return (event.0, event.1, false)
        }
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
                    Text("LỊCH HÔM NAY").tracking(1.5).font(.system(size: fs * (11), weight: .bold)).foregroundStyle(mint)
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
        .font(.system(size: fs * (large ? 15 : 12), weight: .medium, design: .rounded))
        .lineLimit(1).minimumScaleFactor(0.82)
    }

    private func glassAmount(_ p: ThemePalette, income: Bool, large: Bool, compact: Bool) -> some View {
        let dark = p.code == .midnight || p.code == .nightCat
        let tint = income ? Color(red: 0.26, green: 0.96, blue: 0.85) : Color(red: 1, green: 0.56, blue: 0.43)
        let base = dark ? Color(red: 0.04, green: 0.10, blue: 0.19).opacity(0.82) : Color.white.opacity(0.85)
        let shape = RoundedRectangle(cornerRadius: large ? 15 : 12, style: .continuous)
        let month = periodLabel.lowercased().components(separatedBy: "/").first ?? periodLabel
        return VStack(alignment: .leading, spacing: large ? 4 : 2) {
            HStack(spacing: 5) {
                Image(systemName: income ? "arrow.down.left" : "arrow.up.right")
                    .foregroundStyle(dark ? tint : p.fg)
                Text((income ? "Thu " : "Chi ") + month)
            }
            .font(.system(size: fs * (large ? 13 : 11), weight: .medium, design: .rounded))
            Text(income ? incomeText : expenseText)
                .font(.system(size: fs * (large ? 20 : 17), weight: .bold, design: .rounded))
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
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((income ? "Thu " : "Chi ") + month + (entry.moneyMasked ? ": đã ẩn" : (moneyKnown ? ": " + (income ? incomeFull : expenseFull) : ": chưa đồng bộ")))
    }

    private var weatherSymbol: String {
        let condition = entry.weatherCond.lowercased()
        if condition.contains("dông") || condition.contains("giông") { return "cloud.bolt.rain.fill" }
        if condition.contains("mưa") { return "cloud.rain.fill" }
        if condition.contains("mây") { return "cloud.fill" }
        if condition.contains("nắng") { return "sun.max.fill" }
        return "thermometer"
    }

    /// Tài chính: số dư + thu/chi LÀ nội dung chính — dùng lại các thẻ có sẵn, công tắc Số tiền điều khiển phần nào hiện
    /// (không vẽ thêm cụm tiền thứ hai). Cấu hình cũ (số dư + thu/chi, không hàng nút) giữ nguyên giao diện và nút Thu/Chi cũ.
    @ViewBuilder
    private func financeView(_ p: ThemePalette) -> some View {
        let above = cfg.quickPlacement == "above"
        let compact = composedCompact
        VStack(alignment: .leading, spacing: (compact ? 4 : 6) * dn) {
            if family == .systemSmall {
                if !cfg.showMoneyBlock || cfg.moneyMetric == "balance" {
                    Label("Số dư", systemImage: "banknote.fill").font(.caption2).foregroundStyle(p.muted)
                    Text(balanceText).font(.headline).bold().minimumScaleFactor(0.7).lineLimit(1)
                        .accessibilityLabel(entry.moneyMasked ? "Số dư: đã ẩn" : "Số dư: \(entry.totalBalance)")
                    Spacer(minLength: 0)
                    if entry.balanceTrend.count >= 2 && cfg.flag("finance.chart") {
                        SparklineView(values: entry.balanceTrend, color: p.accent).frame(height: 36)
                    } else {
                        Text("Thu: \(incomeText)").font(.caption2).foregroundStyle(p.accent).lineLimit(1)
                    }
                } else {
                    Text("Tài chính · \(periodLabel)").font(.caption2).bold().foregroundStyle(p.muted).lineLimit(1)
                    Spacer(minLength: 0)
                    smallMetric(p)
                }
                if cfg.showQuickActions { smallPill(p) }
            } else {
                if above && !buttons.isEmpty { dock(p, large: family == .systemLarge) }
                if cfg.showBalance {
                    tappable(cfg.tapActionBySlot["balance"].flatMap { WidgetActionCode(rawValue: $0) }.flatMap { enabled($0) ? actionURL($0) : nil }) {
                        if compact {
                            HStack(spacing: 6) {
                                Label("Số dư", systemImage: "banknote.fill").font(.caption2).foregroundStyle(p.muted)
                                Text(balanceText).font(.headline).bold().minimumScaleFactor(0.5).lineLimit(1)
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                Label("Số dư", systemImage: "banknote.fill").font(.caption2).foregroundStyle(p.muted)
                                Text(balanceText).font(.title3).bold().minimumScaleFactor(0.7).lineLimit(1)
                            }
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(entry.moneyMasked ? "Số dư: đã ẩn" : (entry.balanceKnown ? "Số dư: \(entry.totalBalance)" : "Số dư: chưa đồng bộ"))
                }
                if cfg.showMoneyBlock {
                    // Mẫu Tài chính: Thu trước Chi (như cũ); "Đổi vị trí thu/chi" đảo lại — khớp preview Flutter.
                    HStack(spacing: 12) {
                        ForEach(Array(cardOrder.reversed()), id: \.self) { income in
                            tappable(slotURL(income ? "income" : "expense")) {
                                VStack(alignment: .leading) {
                                    Text(income ? "Thu" : "Chi").font(.caption2).foregroundStyle(p.muted)
                                    Text(income ? incomeText : expenseText).font(.caption).bold()
                                        .foregroundStyle(income ? p.accent : Color.red).lineLimit(1)
                                }
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(entry.moneyMasked ? (income ? "Thu: đã ẩn" : "Chi: đã ẩn")
                                : (income ? "Thu: \(incomeFull)" : "Chi: \(expenseFull)"))
                        }
                    }
                }
                ForEach(extraLines, id: \.self) { line in
                    Text(line).font(.system(size: fs * (11.5), weight: .semibold, design: .rounded)).foregroundStyle(p.accent).lineLimit(1)
                }
                if !cfg.showBalance && !cfg.showMoneyBlock {
                    tappable(slotURL("main")) {
                        Text("Tài chính · \(periodLabel)").font(.headline).lineLimit(1)
                    }
                }
                if family == .systemLarge && !entry.daily7.isEmpty && cfg.flag("finance.chart") {
                    BarChart7View(bars: entry.daily7, accent: p.accent, muted: p.muted).frame(height: buttons.count > 4 ? 56 : 76)
                }
                Spacer(minLength: 0)
                if buttons.isEmpty {
                    // Nút Thu/Chi có sẵn của mẫu Tài chính — chỉ khi hàng nút tắt (không vẽ hai lần).
                    // Link có từ iOS 14 trên widget vừa/lớn — không chặn theo iOS 17 (trước đây iOS 15.5–16 thấy hàng nút trống).
                    HStack(spacing: 8) {
                        // Chức năng Giao dịch tắt / không có quyền → không vẽ nút (không đích chết).
                        if enabled(.income) {
                            Link(destination: WidgetActionCode.income.url()) {
                                Label("Thu", systemImage: "plus").font(.caption.bold()).frame(maxWidth: .infinity).padding(.vertical, 6)
                                    .background(p.accent.opacity(0.22)).clipShape(Capsule())
                            }
                            .accessibilityLabel("Thêm khoản thu")
                        }
                        if enabled(.expense) {
                            Link(destination: WidgetActionCode.expense.url()) {
                                Label("Chi", systemImage: "minus").font(.caption.bold()).frame(maxWidth: .infinity).padding(.vertical, 6)
                                    .background(Color.red.opacity(0.20)).clipShape(Capsule())
                            }
                            .accessibilityLabel("Thêm khoản chi")
                        }
                    }
                } else if !above {
                    dock(p, large: family == .systemLarge)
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
        let events = agendaEvents
        let line: ((String, String)) -> String = { ev in [ev.0, ev.1].filter { !$0.isEmpty }.joined(separator: "  ") }

        if family == .systemSmall {
            VStack(alignment: .leading, spacing: 4) {
                Text(dow).font(.caption2).bold().foregroundStyle(p.muted)
                Text("\(dayNum)").font(.largeTitle).bold().foregroundStyle(p.accent)
                Text("Tháng \(monthNum)").font(.caption2).bold()
                if let lunar = lunarLabel {
                    Text(lunar).font(.caption2).foregroundStyle(p.muted).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
                Text(events.first.map(line) ?? "Không có lịch").font(.caption2).lineLimit(1)
            }
        } else {
            // Lớn: "Số dòng tối đa" (mặc định 3 như trước); vừa giữ 3 dòng của mẫu cũ.
            let limit = family == .systemLarge ? (Int(cfg.choice("schedule.lines")) ?? 3) : 3
            VStack(alignment: .leading, spacing: 8 * dn) {
                HStack(alignment: .top, spacing: 12) {
                    part("date") {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(dow).font(.caption2).bold().foregroundStyle(p.muted)
                            Text("\(dayNum)").font(.largeTitle).bold().foregroundStyle(p.accent)
                            Text("Tháng \(monthNum)").font(.caption2).bold()
                            if let lunar = lunarLabel {
                                Text(lunar).font(.caption2).foregroundStyle(p.muted).lineLimit(1).minimumScaleFactor(0.8)
                            }
                        }
                    }
                    Divider().overlay(p.fg.opacity(0.18))
                    part("agenda") {
                        VStack(alignment: .leading, spacing: 4) {
                            if events.isEmpty {
                                Text("Không có lịch trình hôm nay").font(.caption).foregroundStyle(p.muted)
                            } else {
                                ForEach(Array(events.prefix(limit).enumerated()), id: \.offset) { _, ev in
                                    Text(line(ev)).font(.caption).lineLimit(1)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if family == .systemLarge && cfg.flag("schedule.month") {
                    Divider().overlay(p.fg.opacity(0.18))
                    MonthMiniCalendarView(date: entry.date, eventDays: entry.monthEventDays, accent: p.accent, fg: p.fg, muted: p.muted)
                }
            }
        }
    }

    @ViewBuilder
    private func loveView(_ p: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 6 * dn) {
            HStack {
                Image(systemName: "heart.fill").foregroundStyle(p.accent)
                // "Tên hiển thị" tắt → ẩn tên (như chế độ riêng tư)
                Text(cfg.flag("love.name") ? entry.loveCoupleName : "Bên nhau").font(.subheadline).bold().lineLimit(1)
            }
            Spacer(minLength: 0)
            Text(entry.loveDays > 0 ? "\(entry.loveDays) ngày" : "Chưa đặt ngày")
                .font(family == .systemSmall ? .title3 : .title2).bold().foregroundStyle(p.fg)
            Text("Bên nhau").font(.caption).foregroundStyle(p.muted)
            if family == .systemLarge && !entry.loveMilestone.isEmpty && cfg.flag("love.milestone") {
                Divider().overlay(p.fg.opacity(0.18))
                Text("\(entry.loveMilestone) · Còn \(max(0, entry.loveMilestoneDays)) ngày")
                    .font(.caption).bold().foregroundStyle(p.accent)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func weatherView(_ p: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 6 * dn) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.weatherLabel).font(.caption).bold().lineLimit(1)
                    if cfg.flag("weather.temp") { Text(entry.weatherTemp).font(.title).bold() }
                    if cfg.flag("weather.cond") { Text(entry.weatherCond).font(.caption2).foregroundStyle(p.muted).lineLimit(1) }
                    if cfg.flag("weather.minMax") && !entry.weatherMinMax.isEmpty {
                        Text(entry.weatherMinMax).font(.caption2).foregroundStyle(p.muted).lineLimit(1)
                    }
                }
                Spacer()
                if family != .systemSmall && !entry.weatherHourly.isEmpty && cfg.flag("weather.hourly") {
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
            if family == .systemLarge && !entry.weatherDaily.isEmpty && cfg.flag("weather.daily") {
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
        VStack(alignment: .leading, spacing: 6 * dn) {
            HStack {
                Image(systemName: "flame.fill").foregroundStyle(p.accent)
                Text("\(entry.streakDays) ngày").font(.title3).bold()
            }
            Text("Chuỗi đăng bài").font(.caption).foregroundStyle(p.muted)
            if family != .systemSmall {
                Divider().overlay(p.fg.opacity(0.18))
                if cfg.flag("streak.today") {
                    Text(entry.streakPostedToday ? "✓ Đã đăng hôm nay" : "• Hôm nay chưa đăng")
                        .font(.caption).bold().foregroundStyle(entry.streakPostedToday ? p.accent : p.muted)
                }
                if cfg.flag("streak.longest") {
                    Text("Kỷ lục: \(entry.streakLongest) ngày").font(.caption2).foregroundStyle(p.muted)
                }
            }
            Spacer(minLength: 0)
            builtInRow(p)   // "Nút soạn bài" (tuỳ chọn) — Link riêng, không lồng
        }
    }

    @ViewBuilder
    private func jarsView(_ p: ThemePalette) -> some View {
        let primary = entry.jars.first(where: { $0.id == entry.profile.jarId }) ?? entry.jars.first
        if let j = primary {
            VStack(alignment: .leading, spacing: 6 * dn) {
                Text(j.name).font(.subheadline).bold().lineLimit(1)
                if family == .systemSmall {
                    Spacer(minLength: 0)
                    Text(j.hasTarget ? "\(j.pctInt)%" : j.savedText).font(.title2).bold().foregroundStyle(p.accent)
                    if j.hasTarget && cfg.flag("jars.progress") {
                        ProgressView(value: min(max(j.pct, 0), 1)).tint(p.accent)
                    }
                } else {
                    Text(j.savedText).font(.title3).bold().foregroundStyle(p.accent)
                    if j.hasTarget {
                        if cfg.flag("jars.target") {
                            Text("Mục tiêu \(j.targetText) (\(j.pctInt)%)").font(.caption2).foregroundStyle(p.muted)
                        }
                        if cfg.flag("jars.remaining") && !j.remainingText.isEmpty {
                            Text("Còn thiếu \(j.remainingText)").font(.caption2).foregroundStyle(p.muted)
                        }
                        if cfg.flag("jars.progress") { ProgressView(value: min(max(j.pct, 0), 1)).tint(p.accent) }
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
                        if cfg.flag("jars.deposit") && enabled(.jarDeposit) {
                            Link(destination: WidgetActionCode.jarDeposit.url(jarId: j.id)) {
                                Label("Nạp tiền", systemImage: "plus").font(.caption.bold()).frame(maxWidth: .infinity).padding(.vertical, 6)
                                    .background(p.accent.opacity(0.24)).clipShape(Capsule())
                            }
                            .accessibilityLabel("Nạp tiền vào hũ \(j.name)")
                        }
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
        // Danh sách nút theo cỡ (cấu hình cũ = 4 ô cũ Thu · Chi · Từ ảnh · Thêm lịch); mỗi ô có ID ổn định cho biểu tượng, nhãn và URL.
        let actions: [WidgetActionCode] = (buttons.isEmpty ? [.income, .expense, .scan, .event] : buttons).filter { enabled($0) }
        if family == .systemSmall {
            // Cỡ nhỏ: một đích chung (widgetURL) — biểu tượng / nhãn lấy cùng ID với URL, không đoán theo chuỗi URL.
            let pick = primaryAction
            VStack(spacing: 8) {
                Image(systemName: cfg.symbol(pick)).font(.largeTitle).foregroundStyle(p.accent)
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
            // Lớn: ≤ 4 nút → lưới 2 × 2 như cũ ("Tự động" / "Lưới"), "Một hàng" → 1 hàng; 5–8 nút → tối đa 4 cột × 2 hàng.
            let layout = cfg.choice("quick.layout")
            let cols = actions.count <= 4 ? (layout == "row" ? max(1, actions.count) : 2) : 4
            let rows: [[WidgetActionCode]] = stride(from: 0, to: actions.count, by: cols).map { Array(actions[$0..<min($0 + cols, actions.count)]) }
            VStack(spacing: 8 * dn) {
                ForEach(rows.indices, id: \.self) { r in
                    HStack(spacing: 8) {
                        ForEach(rows[r], id: \.self) { act in quickCell(act, p: p, compact: cols > 2) }
                    }
                }
            }
        }
    }

    private func quickCell(_ act: WidgetActionCode, p: ThemePalette, compact: Bool) -> some View {
        Link(destination: actionURL(act)) {
            VStack(spacing: 6) {
                Image(systemName: cfg.symbol(act)).font(compact ? .title3 : .title2).foregroundStyle(p.accent)
                if showButtonLabels {
                    Text(cfg.label(act)).font(compact ? .caption2 : .caption).bold().lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(p.cardTint)
            .clipShape(RoundedRectangle(cornerRadius: compact ? 14 : 16))
        }
        .accessibilityLabel(act.a11y)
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
        completion(Timeline(entries: WidgetReader.timeline(profileId: nil, now: now), policy: .after(refreshAt)))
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

/// Lựa chọn "Thao tác chính" trong Sửa tiện ích. Trừ `byConfig`, giá trị trùng ID của WidgetActionCode và nhãn trùng nhãn nút
/// (test/widget_actions_test.dart so khớp).
@available(iOS 17.0, *)
enum WidgetPrimaryChoice: String, AppEnum {
    case byConfig, quickVoice, quickText, expense, income, camera, scan, event

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Thao tác chính")
    static var caseDisplayRepresentations: [WidgetPrimaryChoice: DisplayRepresentation] = [
        .byConfig: "Theo cấu hình",
        .quickVoice: "Nói để nhập",
        .quickText: "Gõ nhanh",
        .expense: "Thêm chi",
        .income: "Thêm thu",
        .camera: "Chụp đơn",
        .scan: "Từ ảnh",
        .event: "Thêm lịch"
    ]

    /// nil = theo cấu hình.
    var action: WidgetActionCode? { WidgetActionCode(rawValue: rawValue) }
}

@available(iOS 17.0, *)
struct SelectWidgetConfigIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Chọn cấu hình Widget"
    static var description = IntentDescription("Chọn loại widget và chủ đề đã tạo trong Cài đặt → Widget.")

    @Parameter(title: "Cấu hình")
    var profile: WidgetProfileEntity?

    /// Chỉ đổi đích chạm chính của widget đang sửa. Widget đã đặt từ trước nhận giá trị mặc định "Theo cấu hình".
    @Parameter(title: "Thao tác chính", description: "Cỡ nhỏ và màn hình khoá: cả widget. Cỡ vừa, lớn: phần nền và một nút riêng, các nút khác giữ nguyên.", default: .byConfig)
    var primary: WidgetPrimaryChoice
}

@available(iOS 17.0, *)
struct LHTIntentProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> LHTEntry {
        WidgetReader.read(profileId: nil, at: Date())
    }

    func snapshot(for configuration: SelectWidgetConfigIntent, in context: Context) async -> LHTEntry {
        applied(configuration, WidgetReader.read(profileId: configuration.profile?.id, at: Date()))
    }

    /// Gắn "Thao tác chính" của ĐÚNG widget này vào entry (không ghi vào App Group nên widget khác không đổi).
    private func applied(_ configuration: SelectWidgetConfigIntent, _ entry: LHTEntry) -> LHTEntry {
        var e = entry
        e.primaryOverride = configuration.primary.action
        return e
    }

    func timeline(for configuration: SelectWidgetConfigIntent, in context: Context) async -> Timeline<LHTEntry> {
        let now = Date()
        let cal = Calendar.current
        let nextMidnight = cal.startOfDay(for: cal.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86400))
        let refreshAt = min(nextMidnight, now.addingTimeInterval(1800))
        let entries = WidgetReader.timeline(profileId: configuration.profile?.id, now: now).map { applied(configuration, $0) }
        return Timeline(entries: entries, policy: .after(refreshAt))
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
