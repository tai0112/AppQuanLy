// Đọc dữ liệu widget do app Flutter ghi vào App Group (lib/data/widget_snapshot.dart).
// Chỉ dùng Foundation → biên dịch được trong cả target LHTWidget lẫn RunnerTests (kiểm thử phân tích dữ liệu).
// Nguyên tắc: không bao giờ crash vì dữ liệu lạ/hỏng; không hiện số giả khi chưa có dữ liệu; tính ngày theo ngày dân sự.

import Foundation

let lintinAppGroup = "group.vn.lht.money"
let lintinSnapshotKey = "lintin_snapshot_v1"
let lintinSupportedSchema = 1

/// Ngày dân sự "yyyy-MM-dd" (không giờ, không múi giờ) → so sánh / đếm ngày bằng lịch, không chia 86400.
struct CivilDay: Comparable, Hashable {
    let year: Int
    let month: Int
    let day: Int

    init?(_ text: String?) {
        guard let text = text else { return nil }
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d), y > 0
        else { return nil }
        year = y
        month = m
        day = d
    }

    init(_ date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        year = c.year ?? 1970
        month = c.month ?? 1
        day = c.day ?? 1
    }

    /// Nửa đêm đầu ngày theo lịch hiện tại.
    func date(calendar: Calendar = .current) -> Date? {
        calendar.date(from: DateComponents(year: year, month: month, day: day))
    }

    /// Số ngày từ self tới other (dương nếu other sau).
    func days(to other: CivilDay, calendar: Calendar = .current) -> Int? {
        guard let a = date(calendar: calendar), let b = other.date(calendar: calendar) else { return nil }
        return calendar.dateComponents([.day], from: a, to: b).day
    }

    static func < (l: CivilDay, r: CivilDay) -> Bool {
        (l.year, l.month, l.day) < (r.year, r.month, r.day)
    }
}

struct WidgetEvent: Equatable {
    let day: CivilDay
    let time: String
    let title: String
}

struct WidgetImportant: Equatable {
    let title: String
    /// 1 = đếm ngược tới lần tới; 2 = đếm số ngày từ ngày gốc.
    let mode: Int
    let origin: CivilDay?
    let next: [CivilDay]
}

struct WidgetSnapshot: Equatable {
    enum State: String {
        case ready, empty, signedOut
        /// Chưa có dữ liệu (chưa mở app lần nào) hoặc phiên bản dữ liệu không đọc được.
        case missing
    }

    var state: State = .missing
    var validUntil: CivilDay?
    var hideAmounts = false
    var periodLabel = ""
    var monthExpense: String?
    var monthIncome: String?
    var events: [WidgetEvent] = []
    var important: WidgetImportant?
    var loveStart: CivilDay?

    static let missing = WidgetSnapshot()

    // MARK: Đọc

    /// Đọc từ App Group: ưu tiên snapshot JSON; không có thì đọc các khoá rời (định dạng Android) nếu có.
    static func load(from defaults: UserDefaults?) -> WidgetSnapshot {
        guard let d = defaults else { return .missing }
        if let json = d.string(forKey: lintinSnapshotKey) {
            return parse(json: json)
        }
        return parseLegacy(d)
    }

    /// Phân tích JSON snapshot. Lỗi / phiên bản không hỗ trợ → .missing (widget mời mở app), không crash.
    static func parse(json: String) -> WidgetSnapshot {
        guard let data = json.data(using: .utf8),
              let any = try? JSONSerialization.jsonObject(with: data),
              let root = any as? [String: Any],
              let version = root["schemaVersion"] as? Int,
              version == lintinSupportedSchema
        else { return .missing }

        var s = WidgetSnapshot()
        s.state = State(rawValue: root["state"] as? String ?? "") ?? .missing
        if s.state == .signedOut || s.state == .missing { return s }
        s.validUntil = CivilDay(root["validUntil"] as? String)
        let privacy = root["privacy"] as? [String: Any]
        s.hideAmounts = privacy?["hideAmounts"] as? Bool ?? false
        s.periodLabel = (root["period"] as? [String: Any])?["label"] as? String ?? ""
        let month = root["month"] as? [String: Any]
        s.monthExpense = month?["expense"] as? String
        s.monthIncome = month?["income"] as? String
        if let list = root["events"] as? [Any] {
            s.events = list.compactMap { item in
                guard let e = item as? [String: Any], let day = CivilDay(e["d"] as? String) else { return nil }
                return WidgetEvent(day: day, time: e["t"] as? String ?? "", title: e["title"] as? String ?? "")
            }
        }
        if let imp = root["important"] as? [String: Any], let title = imp["title"] as? String, !title.isEmpty {
            let next = (imp["next"] as? [Any] ?? []).compactMap { CivilDay($0 as? String) }
            s.important = WidgetImportant(title: title, mode: imp["mode"] as? Int ?? 1, origin: CivilDay(imp["origin"] as? String), next: next)
        }
        s.loveStart = CivilDay(root["loveStart"] as? String)
        return s
    }

    /// Khoá rời (định dạng dòng của widget Android) — dự phòng khi chưa có snapshot JSON.
    static func parseLegacy(_ d: UserDefaults) -> WidgetSnapshot {
        guard let end = d.string(forKey: "month_end"), let validUntil = CivilDay(end) else { return .missing }
        var s = WidgetSnapshot()
        s.state = .ready
        s.validUntil = validUntil
        s.hideAmounts = d.bool(forKey: "hide_amounts")
        s.periodLabel = d.string(forKey: "month_label") ?? ""
        s.monthExpense = d.string(forKey: "month_expense")
        s.monthIncome = d.string(forKey: "month_income")
        s.events = parseEventLines(d.string(forKey: "events") ?? "")
        s.important = parseImportantLine(d.string(forKey: "important") ?? "")
        s.loveStart = CivilDay(d.string(forKey: "love_start"))
        return s
    }

    /// "ngày|giờ|tiêu đề" mỗi dòng; tiêu đề có thể chứa '|' (chỉ tách 2 lần đầu).
    static func parseEventLines(_ raw: String) -> [WidgetEvent] {
        raw.split(whereSeparator: \.isNewline).compactMap { line in
            let p = line.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
            guard p.count == 3, let day = CivilDay(String(p[0])) else { return nil }
            return WidgetEvent(day: day, time: String(p[1]), title: String(p[2]))
        }
    }

    /// "tiêu đề|chế độ|ngày gốc|ngày1,ngày2,ngày3".
    static func parseImportantLine(_ raw: String) -> WidgetImportant? {
        let p = raw.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard p.count >= 4, !p[0].trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let next = p[3].split(separator: ",").compactMap { CivilDay(String($0)) }
        return WidgetImportant(title: p[0], mode: Int(p[1]) ?? 1, origin: CivilDay(p[2]), next: next)
    }

    // MARK: Tính theo "hôm nay"

    /// Số liệu kỳ còn hiệu lực (chưa qua ngày đầu kỳ sau). Hết kỳ → không gắn số kỳ cũ vào kỳ mới.
    func periodValid(today: CivilDay) -> Bool {
        guard state == .ready || state == .empty, let end = validUntil else { return false }
        return today < end
    }

    func todayEvents(today: CivilDay) -> [WidgetEvent] {
        events.filter { $0.day == today }
    }

    /// Số ngày yêu (tính cả ngày bắt đầu), nil nếu chưa đặt / ngày tương lai.
    func loveDays(today: CivilDay) -> Int? {
        guard let start = loveStart, let n = start.days(to: today), n >= 0 else { return nil }
        return n + 1
    }

    /// Dòng ngày quan trọng giống widget Android; nil nếu hết các lần đã biết (chờ app cập nhật).
    func importantLine(today: CivilDay) -> String? {
        guard let imp = important else { return nil }
        if imp.mode == 2 {
            guard let origin = imp.origin, let n = origin.days(to: today) else { return nil }
            if n > 0 { return "\(imp.title) · đã \(n) ngày" }
            if n == 0 { return "\(imp.title) · hôm nay" }
            return "\(imp.title) · còn \(-n) ngày"
        }
        guard let next = imp.next.first(where: { !($0 < today) }), let n = today.days(to: next) else { return nil }
        return n == 0 ? "\(imp.title) · hôm nay" : "\(imp.title) · còn \(n) ngày"
    }

    /// Các mốc cần vẽ lại: mỗi nửa đêm trong 7 ngày tới (lịch hôm nay, đếm ngày) và ngày hết kỳ.
    func refreshDates(now: Date, calendar: Calendar = .current) -> [Date] {
        var dates: [Date] = []
        let start = calendar.startOfDay(for: now)
        for i in 1...7 {
            if let d = calendar.date(byAdding: .day, value: i, to: start) { dates.append(d) }
        }
        if let end = validUntil?.date(calendar: calendar), end > now, !dates.contains(end) { dates.append(end) }
        return dates.sorted()
    }
}
