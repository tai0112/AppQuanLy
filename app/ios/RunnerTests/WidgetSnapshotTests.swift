// Kiểm thử phần đọc dữ liệu widget (LHTWidget/LHTWidgetData.swift cũng được biên dịch vào RunnerTests).
// FIXTURE dưới đây phải trùng NGUYÊN VĂN app/test/fixtures/widget_snapshot_v1.json (test Dart kiểm tra điều này).

import XCTest

final class WidgetSnapshotTests: XCTestCase {
    // FIXTURE-BEGIN
    static let fixture = #"""
{"schemaVersion":1,"generatedAt":"2026-12-07T02:00:00.000Z","validUntil":"2027-01-01","state":"ready","privacy":{"hideAmounts":false,"hideEvents":false,"hideImportant":false},"currency":{"symbol":"₫","before":false,"decimals":0},"period":{"label":"Tháng 12/2026","start":"2026-12-01","end":"2027-01-01","startDay":1,"firstDayOfWeek":1},"month":{"expense":"1.250.000 ₫","income":"15.000.000 ₫"},"daily":[{"d":"2026-12-07","v":250000.0}],"events":[{"d":"2026-12-07","t":"09:00","title":"Họp | nhóm 😀"},{"d":"2026-12-08","t":"10:00","title":"Mai"}],"important":{"title":"Sinh nhật","mode":1,"origin":"1990-12-20","next":["2026-12-20","2027-12-20","2028-12-20"]},"loveStart":"2025-12-07"}
"""#
    // FIXTURE-END

    private let today = CivilDay("2026-12-07")!

    func testParsesFixture() {
        let s = WidgetSnapshot.parse(json: Self.fixture)
        XCTAssertEqual(s.state, .ready)
        XCTAssertEqual(s.monthExpense, "1.250.000 ₫")
        XCTAssertEqual(s.monthIncome, "15.000.000 ₫")
        XCTAssertTrue(s.periodValid(today: today))
        XCTAssertFalse(s.periodValid(today: CivilDay("2027-01-01")!), "qua kỳ mới không hiện số cũ")
    }

    func testTodayEventsOnlyToday() {
        let s = WidgetSnapshot.parse(json: Self.fixture)
        XCTAssertEqual(s.todayEvents(today: today).map(\.title), ["Họp | nhóm 😀"])
    }

    func testImportantAndLoveCountByCivilDays() {
        let s = WidgetSnapshot.parse(json: Self.fixture)
        XCTAssertEqual(s.importantLine(today: today), "Sinh nhật · còn 13 ngày")
        XCTAssertEqual(s.importantLine(today: CivilDay("2026-12-20")!), "Sinh nhật · hôm nay")
        XCTAssertEqual(s.loveDays(today: today), 366)
    }

    func testUnknownOrBrokenSchemaDoesNotCrash() {
        XCTAssertEqual(WidgetSnapshot.parse(json: "{").state, .missing)
        XCTAssertEqual(WidgetSnapshot.parse(json: #"{"schemaVersion":99,"state":"ready"}"#).state, .missing)
        XCTAssertEqual(WidgetSnapshot.parse(json: #"{"schemaVersion":"1"}"#).state, .missing)
        let odd = WidgetSnapshot.parse(json: #"{"schemaVersion":1,"state":"ready","events":[1,{"d":"x"}],"month":[]}"#)
        XCTAssertEqual(odd.events.count, 0)
        XCTAssertNil(odd.monthExpense)
        XCTAssertFalse(odd.periodValid(today: today), "không có validUntil → không hiện số")
    }

    func testSignedOutHasNoData() {
        let s = WidgetSnapshot.parse(json: #"{"schemaVersion":1,"state":"signedOut","month":{"expense":"1 ₫"}}"#)
        XCTAssertEqual(s.state, .signedOut)
        XCTAssertNil(s.monthExpense)
    }

    func testLegacyLinesWithSeparators() {
        let events = WidgetSnapshot.parseEventLines("2026-12-07|09:00|A|B\nbad\n2026-13-01|10:00|x")
        XCTAssertEqual(events, [WidgetEvent(day: today, time: "09:00", title: "A|B")])
        XCTAssertNil(WidgetSnapshot.parseImportantLine("|1|x|y"))
        XCTAssertEqual(WidgetSnapshot.parseImportantLine("Kỷ niệm|2|2026-12-01|")?.mode, 2)
    }

    func testRefreshDatesIncludeMidnights() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 15))!
        let s = WidgetSnapshot.parse(json: Self.fixture)
        let marks = s.refreshDates(now: now, calendar: cal)
        XCTAssertEqual(marks.first, cal.date(from: DateComponents(year: 2026, month: 12, day: 8)))
        XCTAssertEqual(marks.count, 7)
    }
}
