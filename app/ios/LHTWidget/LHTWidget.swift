// Widget màn hình chính iOS của LinTin (WidgetKit + SwiftUI). Target "LHTWidget" (app extension) trong Runner.xcodeproj.
// Dữ liệu: snapshot JSON do app Flutter ghi vào App Group "group.vn.lht.money" (lib/data/widget_snapshot.dart),
// phân tích trong LHTWidgetData.swift. Widget không gọi mạng, không đọc token, không chạy nền.
// iOS tự quyết định thời điểm vẽ lại; app yêu cầu vẽ lại khi dữ liệu đổi, timeline có mốc mỗi nửa đêm và ngày hết kỳ.

import SwiftUI
import UIKit
import WidgetKit

// MARK: - Timeline

struct LinTinEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    /// Bản xem trước trong thư viện widget (dữ liệu minh hoạ, không phải dữ liệu người dùng).
    var isPreview = false
}

struct LinTinProvider: TimelineProvider {
    private func current() -> WidgetSnapshot {
        WidgetSnapshot.load(from: UserDefaults(suiteName: lintinAppGroup))
    }

    func placeholder(in context: Context) -> LinTinEntry {
        LinTinEntry(date: Date(), snapshot: .preview, isPreview: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (LinTinEntry) -> Void) {
        let s = current()
        // Thư viện widget khi máy chưa có dữ liệu: hiện bản minh hoạ để người dùng biết widget trông thế nào
        if context.isPreview && s.state != .ready {
            completion(LinTinEntry(date: Date(), snapshot: .preview, isPreview: true))
        } else {
            completion(LinTinEntry(date: Date(), snapshot: s))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LinTinEntry>) -> Void) {
        let now = Date()
        let s = current()
        let marks = s.refreshDates(now: now)
        let entries = [LinTinEntry(date: now, snapshot: s)] + marks.map { LinTinEntry(date: $0, snapshot: s) }
        // Hết các mốc đã biết → xin timeline mới (iOS quyết định thời điểm thực tế)
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

extension WidgetSnapshot {
    /// Dữ liệu minh hoạ cho thư viện widget — không chứa dữ liệu khách hàng.
    static var preview: WidgetSnapshot {
        var s = WidgetSnapshot()
        s.state = .ready
        let today = CivilDay(Date())
        s.validUntil = CivilDay(Calendar.current.date(byAdding: .month, value: 1, to: Date()) ?? Date())
        s.periodLabel = "Tháng này"
        s.monthExpense = "3.250.000 ₫"
        s.monthIncome = "15.000.000 ₫"
        s.events = [WidgetEvent(day: today, time: "09:00", title: "Họp nhóm"), WidgetEvent(day: today, time: "19:30", title: "Ăn tối")]
        return s
    }
}

// MARK: - Liên kết mở app (tham số homeWidget để plugin home_widget nhận ra)

enum LinTinLink {
    static func url(_ path: String, _ query: String = "") -> URL {
        URL(string: "lhtmoney://\(path)?\(query.isEmpty ? "" : query + "&")homeWidget")!
    }

    static let home = url("home")
    static let schedule = url("schedule")
    static let addExpense = url("tx/add", "type=1")
    static let addIncome = url("tx/add", "type=2")
}

// MARK: - Giao diện

private let expenseColor = Color(red: 0.94, green: 0.33, blue: 0.31)
private let incomeColor = Color(red: 0.07, green: 0.65, blue: 0.58)

extension View {
    /// Nền widget: iOS 17+ dùng containerBackground (bắt buộc từ iOS 17); iOS 15.5/16 dùng nền + lề thủ công.
    @ViewBuilder
    func lintinBackground() -> some View {
        if #available(iOS 17.0, *) {
            containerBackground(for: .widget) { Color(UIColor.systemBackground) }
        } else {
            padding(14).background(Color(UIColor.systemBackground))
        }
    }

    /// Phần tô màu theo chế độ tinted/accented (iOS 16+).
    @ViewBuilder
    func lintinAccent() -> some View {
        if #available(iOS 16.0, *) {
            widgetAccentable()
        } else {
            self
        }
    }
}

struct MoneyRow: View {
    let label: String
    let value: String
    let color: Color
    let big: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption2).foregroundColor(.secondary)
            Text(value)
                .font(big ? .title3.weight(.bold) : .subheadline.weight(.semibold))
                .foregroundColor(color)
                .lineLimit(1)
                .minimumScaleFactor(0.55) // số tiền dài thu nhỏ vừa ô thay vì bị cắt
                .privacySensitive()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Khối tiền kỳ này (dùng cho cả small và medium).
struct MoneyBlock: View {
    let s: WidgetSnapshot
    let today: CivilDay

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("LinTin").font(.caption.weight(.bold)).lintinAccent()
                if s.periodValid(today: today), !s.periodLabel.isEmpty {
                    Text("· \(s.periodLabel)").font(.caption2).foregroundColor(.secondary).lineLimit(1)
                }
            }
            switch s.state {
            case .signedOut:
                Notice(text: "Đăng nhập LinTin để xem chi tiêu")
            case .missing:
                Notice(text: "Mở LinTin để hiện dữ liệu")
            case .empty where s.periodValid(today: today):
                Notice(text: "Chưa có giao dịch. Chạm để thêm khoản đầu tiên")
            case .ready, .empty:
                if s.periodValid(today: today), let expense = s.monthExpense, let income = s.monthIncome {
                    MoneyRow(label: "Chi kỳ này", value: expense, color: expenseColor, big: true)
                    MoneyRow(label: "Thu", value: income, color: incomeColor, big: false)
                } else {
                    // Qua kỳ mới mà app chưa cập nhật → không hiện số kỳ cũ
                    Notice(text: "Kỳ mới đã bắt đầu. Mở LinTin để cập nhật")
                }
            }
        }
    }
}

struct Notice: View {
    let text: String
    var body: some View {
        Text(text).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

struct LinTinWidgetView: View {
    let entry: LinTinEntry
    @Environment(\.widgetFamily) private var family

    private var today: CivilDay { CivilDay(entry.date) }
    private var s: WidgetSnapshot { entry.snapshot }

    var body: some View {
        content.lintinBackground()
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .systemMedium: medium
        default: small
        }
    }

    private var tapURL: URL {
        s.state == .empty ? LinTinLink.addExpense : LinTinLink.home
    }

    // Small: chỉ một đích chạm (giới hạn của WidgetKit)
    private var small: some View {
        VStack(alignment: .leading, spacing: 4) {
            MoneyBlock(s: s, today: today)
            Spacer(minLength: 0)
            if let love = s.loveDays(today: today) {
                Label("\(love) ngày", systemImage: "heart.fill").font(.caption2).foregroundColor(.pink).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(tapURL)
    }

    // Medium: tiền | lịch hôm nay + ngày quan trọng; nút thêm chi / thu là Link riêng
    private var medium: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                MoneyBlock(s: s, today: today)
                Spacer(minLength: 0)
                if s.state == .ready || s.state == .empty {
                    HStack(spacing: 6) {
                        Link(destination: LinTinLink.addExpense) { Pill(text: "+ Chi", color: expenseColor) }
                        Link(destination: LinTinLink.addIncome) { Pill(text: "+ Thu", color: incomeColor) }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Link(destination: LinTinLink.schedule) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Hôm nay").font(.caption.weight(.semibold)).lintinAccent()
                    let events = s.todayEvents(today: today)
                    if s.state == .ready || s.state == .empty {
                        if events.isEmpty {
                            Text("Không có lịch trình").font(.caption).foregroundColor(.secondary)
                        } else {
                            ForEach(Array(events.prefix(3).enumerated()), id: \.offset) { _, e in
                                HStack(alignment: .firstTextBaseline, spacing: 4) {
                                    Text(e.time).font(.caption2.monospacedDigit()).foregroundColor(.secondary)
                                    Text(e.title).font(.caption).lineLimit(1)
                                }
                            }
                            if events.count > 3 {
                                Text("+\(events.count - 3) lịch khác").font(.caption2).foregroundColor(.secondary)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    if let line = s.importantLine(today: today) {
                        Label(line, systemImage: "star.fill").font(.caption2).foregroundColor(.orange).lineLimit(2)
                    }
                    if let love = s.loveDays(today: today) {
                        Label("\(love) ngày", systemImage: "heart.fill").font(.caption2).foregroundColor(.pink).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .widgetURL(LinTinLink.home)
    }
}

struct Pill: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundColor(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(color.opacity(0.14)))
    }
}

// MARK: - Khai báo widget

struct LHTWidget: Widget {
    /// Giữ nguyên kind cũ — app gọi HomeWidget.updateWidget(iOSName: "LHTWidget").
    let kind = "LHTWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: LinTinProvider()) { entry in
            LinTinWidgetView(entry: entry)
        }
        .configurationDisplayName("LinTin")
        .description("Chi tiêu kỳ này, lịch trình hôm nay và ngày quan trọng.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct LinTinWidgets: WidgetBundle {
    var body: some Widget {
        LHTWidget()
    }
}
