// Widget màn hình chính iOS cho LinTin (WidgetKit + SwiftUI).
// Target LHTWidget (vn.lht.lintin.LHTWidget) dùng chung App Group "group.vn.lht.money".
// Dữ liệu do app Flutter ghi qua HomeWidget.saveWidgetData (lib/data/background.dart).

import SwiftUI
import WidgetKit

private let appGroup = "group.vn.lht.money"

struct LHTEntry: TimelineEntry {
    let date: Date
    let monthLabel: String
    let monthExpense: String
    let monthIncome: String
    let loveDays: String
    let todayEvents: String
    let hasData: Bool
}

struct LHTProvider: TimelineProvider {
    func placeholder(in context: Context) -> LHTEntry {
        LHTEntry(
            date: Date(),
            monthLabel: "Chi tháng này",
            monthExpense: "1.250.000 ₫",
            monthIncome: "15.000.000 ₫",
            loveDays: "520 ngày",
            todayEvents: "09:00 Họp nhóm",
            hasData: true
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (LHTEntry) -> Void) {
        completion(read(at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LHTEntry>) -> Void) {
        let now = Date()
        let cal = Calendar.current
        let nextMidnight = cal.startOfDay(for: cal.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86400))
        let nextHalfHour = now.addingTimeInterval(1800)
        let refreshAt = min(nextMidnight, nextHalfHour)
        completion(Timeline(entries: [read(at: now)], policy: .after(refreshAt)))
    }

    private func read(at now: Date) -> LHTEntry {
        guard let d = UserDefaults(suiteName: appGroup) else {
            return LHTEntry(date: now, monthLabel: "Chi tháng này", monthExpense: "0 ₫", monthIncome: "0 ₫", loveDays: "", todayEvents: "Mở LinTin để đồng bộ dữ liệu", hasData: false)
        }
        let rawExpense = d.string(forKey: "month_expense")
        let rawIncome = d.string(forKey: "month_income")
        let rawEvents = d.string(forKey: "events")
        let rawLoveStart = d.string(forKey: "love_start")
        let hasAnyData = rawExpense != nil || rawIncome != nil || rawEvents != nil || rawLoveStart != nil

        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let todayStr = df.string(from: today)

        let hideMoney = d.bool(forKey: "hide_money")
        var expense = rawExpense ?? "0 ₫"
        var income = rawIncome ?? "0 ₫"
        if hideMoney {
            expense = "••••••"
            income = "••••••"
        } else if let endStr = d.string(forKey: "month_end"), let endDate = df.date(from: endStr) {
            let endDay = cal.startOfDay(for: endDate)
            if today >= endDay {
                let sym = d.string(forKey: "cur_symbol") ?? "₫"
                let before = d.bool(forKey: "cur_before")
                expense = before ? "\(sym)0" : "0 \(sym)"
                income = expense
            }
        }

        // Tính số ngày yêu từ love_start (cùng quy ước với Love.days: + 1).
        var loveText = ""
        if let startStr = rawLoveStart, !startStr.isEmpty, let startDate = df.date(from: startStr) {
            let startDay = cal.startOfDay(for: startDate)
            let diff = (cal.dateComponents([.day], from: startDay, to: today).day ?? 0) + 1
            if diff > 0 {
                loveText = "\(diff) ngày"
            }
        } else if let legacyLove = d.string(forKey: "love_days"), !legacyLove.isEmpty {
            loveText = legacyLove
        }

        // Lọc lịch trình của hôm nay từ events ("yyyy-MM-dd|HH:mm|Tiêu đề").
        var todayList: [(String, String)] = []
        if let rawEvents, !rawEvents.isEmpty {
            for line in rawEvents.components(separatedBy: .newlines) where !line.isEmpty {
                let parts = line.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
                guard parts.count == 3 else { continue }
                let datePart = String(parts[0])
                guard datePart == todayStr else { continue }
                let timePart = String(parts[1]).trimmingCharacters(in: .whitespaces)
                let titlePart = String(parts[2]).trimmingCharacters(in: .whitespaces)
                if !titlePart.isEmpty {
                    todayList.append((timePart, titlePart))
                }
            }
            todayList.sort { $0.0 < $1.0 }
        }

        let eventsText: String
        if !hasAnyData {
            eventsText = "Mở LinTin để đồng bộ dữ liệu"
        } else if todayList.isEmpty {
            eventsText = d.string(forKey: "today_events") ?? "Không có lịch trình"
        } else {
            eventsText = todayList.prefix(3).map { item in
                item.0.isEmpty ? item.1 : "\(item.0) \(item.1)"
            }.joined(separator: "\n")
        }

        let label = d.string(forKey: "month_label") ?? "Chi tháng này"
        return LHTEntry(
            date: now,
            monthLabel: label,
            monthExpense: expense,
            monthIncome: income,
            loveDays: loveText,
            todayEvents: eventsText,
            hasData: hasAnyData
        )
    }
}

private struct WidgetBackgroundCompat: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.containerBackground(.fill.tertiary, for: .widget)
        } else {
            content
                .padding()
                .background(Color(.secondarySystemBackground))
        }
    }
}

struct LHTWidgetView: View {
    var entry: LHTEntry
    @Environment(\.widgetFamily) var family

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(entry.hasData ? "Chi \(entry.monthLabel.lowercased())" : "LinTin")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(entry.monthExpense)
                .font(.title3)
                .bold()
                .foregroundStyle(.red)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            if family != .systemSmall {
                Text("Thu: \(entry.monthIncome)")
                    .font(.caption)
                    .lineLimit(1)
                Divider()
                Text(entry.todayEvents)
                    .font(.caption)
                    .lineLimit(3)
            }
            Spacer(minLength: 0)
            if !entry.loveDays.isEmpty {
                Label(entry.loveDays, systemImage: "heart.fill")
                    .font(.caption)
                    .foregroundStyle(.pink)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(WidgetBackgroundCompat())
        .widgetURL(URL(string: "lhtmoney:///"))
    }
}

@main
struct LHTWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LHTWidget", provider: LHTProvider()) { entry in
            LHTWidgetView(entry: entry)
        }
        .configurationDisplayName("LinTin")
        .description("Chi tiêu tháng, lịch trình hôm nay, ngày yêu")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
