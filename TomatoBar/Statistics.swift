import Combine
import Foundation

struct TBStatsDuration {
    var focus: TimeInterval = 0
    var rest: TimeInterval = 0
    var total: TimeInterval { focus + rest }

    mutating func add(_ seconds: TimeInterval, kind: TBRecordedInterval.Kind) {
        switch kind {
        case .work: focus += seconds
        case .rest: rest += seconds
        }
    }
}

struct TBStatsDay: Identifiable {
    let date: Date
    let duration: TBStatsDuration
    let focusMinutes: Int
    let restMinutes: Int

    var id: Date { date }
    var totalMinutes: Int { focusMinutes + restMinutes }
}

struct TBStatsWeek {
    let number: Int
    let days: [TBStatsDay]

    var totalMinutes: Int { days.reduce(0) { $0 + $1.totalMinutes } }
}

struct TBStatistics {
    let calendar: Calendar
    private var durations: [Date: TBStatsDuration] = [:]

    init(intervals: [TBRecordedInterval] = [], timeZone: TimeZone = .current) {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = timeZone
        self.calendar = calendar

        for interval in intervals {
            var cursor = interval.start
            while cursor < interval.end, let day = calendar.dateInterval(of: .day, for: cursor) {
                let end = min(day.end, interval.end)
                guard end > cursor else { break }
                durations[day.start, default: TBStatsDuration()]
                    .add(end.timeIntervalSince(cursor), kind: interval.kind)
                cursor = end
            }
        }
    }

    func startOfWeek(containing date: Date) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)!.start
    }

    func day(containing date: Date) -> TBStatsDay {
        let start = calendar.startOfDay(for: date)
        return week(containing: start).days.first { $0.date == start }!
    }

    func week(containing date: Date) -> TBStatsWeek {
        let start = startOfWeek(containing: date)
        let dates = (0..<7).map {
            calendar.startOfDay(for: calendar.date(byAdding: .day, value: $0, to: start)!)
        }
        let values = dates.map { durations[$0, default: TBStatsDuration()] }
        let totals = values.map { $0.total / 60 }
        let dayMinutes = Self.distribute(totals, total: Int(totals.reduce(0, +).rounded()))
        let days = dates.indices.map { index in
            let duration = values[index]
            let minutes = Self.distribute([duration.focus / 60, duration.rest / 60], total: dayMinutes[index])
            return TBStatsDay(date: dates[index], duration: duration,
                              focusMinutes: minutes[0], restMinutes: minutes[1])
        }
        return TBStatsWeek(number: calendar.component(.weekOfYear, from: start), days: days)
    }

    // Keep the original order for equal remainders: Monday first, focus first.
    private static func distribute(_ values: [Double], total: Int) -> [Int] {
        var minutes = values.map { Int($0.rounded(.down)) }
        let remainder = total - minutes.reduce(0, +)
        let order = values.indices.sorted {
            let left = values[$0] - Double(minutes[$0])
            let right = values[$1] - Double(minutes[$1])
            return left == right ? $0 < $1 : left > right
        }
        for index in order.prefix(remainder) {
            minutes[index] += 1
        }
        return minutes
    }
}

struct TBStatsSelection {
    private(set) var today: Date
    private(set) var currentWeek: Date
    private(set) var visibleWeek: Date
    var pinnedDay: Date?
    var previewDay: Date?
    private var suppressedPreviewDay: Date?

    var selectedDay: Date { previewDay ?? pinnedDay ?? today }
    var canGoForward: Bool { visibleWeek < currentWeek }

    init(now: Date, statistics: TBStatistics) {
        today = statistics.calendar.startOfDay(for: now)
        currentWeek = statistics.startOfWeek(containing: now)
        visibleWeek = currentWeek
    }

    mutating func clickDay(_ day: Date) {
        if pinnedDay == day {
            pinnedDay = nil
            previewDay = nil
            suppressedPreviewDay = day
        } else {
            pinDay(day)
        }
    }

    mutating func pinDay(_ day: Date) {
        pinnedDay = day
        previewDay = nil
        suppressedPreviewDay = nil
    }

    mutating func hoverDay(_ day: Date, hovering: Bool) {
        if hovering {
            guard suppressedPreviewDay != day else { return }
            previewDay = day
        } else {
            if previewDay == day { previewDay = nil }
            if suppressedPreviewDay == day { suppressedPreviewDay = nil }
        }
    }

    mutating func moveWeek(by offset: Int, calendar: Calendar) {
        guard let next = calendar.date(byAdding: .weekOfYear, value: offset, to: visibleWeek),
              let week = calendar.dateInterval(of: .weekOfYear, for: next)?.start,
              week <= currentWeek else { return }
        visibleWeek = week
        previewDay = nil
        suppressedPreviewDay = nil
    }

    mutating func changeTimeZone(from oldCalendar: Calendar, to statistics: TBStatistics) {
        let newCalendar = statistics.calendar
        func moved(_ date: Date) -> Date {
            let components = oldCalendar.dateComponents([.year, .month, .day], from: date)
            return newCalendar.startOfDay(for: newCalendar.date(from: components) ?? date)
        }
        today = moved(today)
        currentWeek = statistics.startOfWeek(containing: today)
        visibleWeek = statistics.startOfWeek(containing: moved(visibleWeek))
        pinnedDay = pinnedDay.map(moved)
        previewDay = nil
        suppressedPreviewDay = nil
    }
}

struct TBStatsFormat {
    let calendar: Calendar
    private static let english = Locale(identifier: "en_US_POSIX")

    static func duration(_ minutes: Int) -> String {
        let hours = minutes / 60
        let remainder = minutes % 60
        if hours == 0 { return "\(remainder) min" }
        return remainder == 0 ? "\(hours) h" : "\(hours) h \(remainder) min"
    }

    static func chartMinutes(_ minutes: Int) -> String {
        "\(minutes) min"
    }

    static func percentage(_ seconds: TimeInterval, of total: TimeInterval) -> String {
        guard total > 0 else { return "—" }
        return String(format: "%.1f%%", locale: english, 100 * seconds / total)
    }

    func day(_ date: Date, today: Date) -> String {
        if calendar.isDate(date, inSameDayAs: today) { return "Today" }
        let sameYear = calendar.isDate(date, equalTo: today, toGranularity: .year)
        return format(date, as: sameYear ? "d MMM" : "d MMM yyyy")
    }

    func week(_ week: TBStatsWeek) -> String {
        let start = week.days[0].date
        let end = week.days[6].date
        let startFormat: String
        if !calendar.isDate(start, equalTo: end, toGranularity: .year) {
            startFormat = "d MMM yyyy"
        } else if calendar.isDate(start, equalTo: end, toGranularity: .month) {
            startFormat = "d"
        } else {
            startFormat = "d MMM"
        }
        return "W\(week.number) · \(format(start, as: startFormat))–\(format(end, as: "d MMM yyyy"))"
    }

    private func format(_ date: Date, as pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Self.english
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}


enum TBStatsXLSXExporter {
    private static let english = Locale(identifier: "en_US_POSIX")

    /// Builds a minimal Open XML workbook containing a daily focus summary and tag breakdown.
    static func xlsx(intervals: [TBRecordedInterval], timeZone: TimeZone = .current) -> Data {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = timeZone

        var dailyTotals: [Date: [String: TimeInterval]] = [:]
        var tags = Set<String>()

        for interval in intervals where interval.kind == .work && interval.end > interval.start {
            let cleanedTag = interval.tag?.trimmingCharacters(in: .whitespacesAndNewlines)
            let tag: String
            if let cleanedTag, !cleanedTag.isEmpty {
                tag = cleanedTag
            } else {
                tag = "Untagged"
            }
            tags.insert(tag)

            var cursor = interval.start
            while cursor < interval.end, let day = calendar.dateInterval(of: .day, for: cursor) {
                let end = min(day.end, interval.end)
                guard end > cursor else { break }
                dailyTotals[day.start, default: [:]][tag, default: 0] += end.timeIntervalSince(cursor)
                cursor = end
            }
        }

        let orderedTags = tags.sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
        let headers = ["Date", "Total Focus (minutes)"] + orderedTags.map {
            "Tag: \($0) (minutes)"
        }
        var sheetRows = [String]()
        let lastColumn = columnName(headers.count - 1)
        let today = calendar.startOfDay(for: Date())
        let firstDate = dailyTotals.keys.min() ?? today
        let lastDate = max(today, dailyTotals.keys.max() ?? today)
        var reportDates = [Date]()
        var dateCursor = firstDate
        while dateCursor <= lastDate {
            reportDates.append(dateCursor)
            guard let nextDate = calendar.date(byAdding: .day, value: 1, to: dateCursor) else {
                break
            }
            dateCursor = nextDate
        }
        let lastRow = reportDates.count + 1

        var headerRow = "<row r=\"1\">"
        for (column, title) in headers.enumerated() {
            headerRow += inlineStringCell(reference: cellReference(column: column, row: 1), value: title)
        }
        headerRow += "</row>"
        sheetRows.append(headerRow)

        let formatter = DateFormatter()
        formatter.locale = english
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"

        for (offset, date) in reportDates.enumerated() {
            let rowNumber = offset + 2
            let values = dailyTotals[date, default: [:]]
            let totalSeconds = values.values.reduce(0, +)
            var row = "<row r=\"\(rowNumber)\">"
            row += inlineStringCell(
                reference: cellReference(column: 0, row: rowNumber),
                value: formatter.string(from: date)
            )
            row += numericCell(
                reference: cellReference(column: 1, row: rowNumber),
                value: decimalMinutes(totalSeconds)
            )
            for (tagIndex, tag) in orderedTags.enumerated() {
                row += numericCell(
                    reference: cellReference(column: tagIndex + 2, row: rowNumber),
                    value: decimalMinutes(values[tag, default: 0])
                )
            }
            row += "</row>"
            sheetRows.append(row)
        }

        let worksheet = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
          <dimension ref="A1:\(lastColumn)\(lastRow)"/>
          <sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>
          <sheetFormatPr defaultRowHeight="18"/>
          <sheetData>\(sheetRows.joined())</sheetData>
          <autoFilter ref="A1:\(lastColumn)\(lastRow)"/>
        </worksheet>
        """

        let workbook = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
          <sheets><sheet name="Daily Focus" sheetId="1" r:id="rId1"/></sheets>
        </workbook>
        """
        let rootRelationships = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
        </Relationships>
        """
        let workbookRelationships = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
        </Relationships>
        """
        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>
          <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
          <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
        </Types>
        """

        return makeZip([
            ("[Content_Types].xml", Data(contentTypes.utf8)),
            ("_rels/.rels", Data(rootRelationships.utf8)),
            ("xl/workbook.xml", Data(workbook.utf8)),
            ("xl/_rels/workbook.xml.rels", Data(workbookRelationships.utf8)),
            ("xl/worksheets/sheet1.xml", Data(worksheet.utf8)),
        ])
    }

    private static func decimalMinutes(_ seconds: TimeInterval) -> String {
        String(format: "%.2f", locale: english, seconds / 60)
    }

    private static func xmlEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private static func inlineStringCell(reference: String, value: String) -> String {
        "<c r=\"\(reference)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(xmlEscape(value))</t></is></c>"
    }

    private static func numericCell(reference: String, value: String) -> String {
        "<c r=\"\(reference)\"><v>\(value)</v></c>"
    }

    private static func cellReference(column: Int, row: Int) -> String {
        "\(columnName(column))\(row)"
    }

    private static func columnName(_ index: Int) -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        var value = index + 1
        var result = ""
        while value > 0 {
            let remainder = (value - 1) % 26
            result = String(letters[remainder]) + result
            value = (value - 1) / 26
        }
        return result
    }

    private static func makeZip(_ files: [(String, Data)]) -> Data {
        var archive = Data()
        var centralDirectory = Data()

        for (name, contents) in files {
            let nameData = Data(name.utf8)
            let checksum = crc32(contents)
            let localOffset = UInt32(archive.count)

            appendUInt32(0x04034b50, to: &archive)
            appendUInt16(20, to: &archive)
            appendUInt16(0, to: &archive)
            appendUInt16(0, to: &archive)
            appendUInt16(0, to: &archive)
            appendUInt16(0x0021, to: &archive)
            appendUInt32(checksum, to: &archive)
            appendUInt32(UInt32(contents.count), to: &archive)
            appendUInt32(UInt32(contents.count), to: &archive)
            appendUInt16(UInt16(nameData.count), to: &archive)
            appendUInt16(0, to: &archive)
            archive.append(nameData)
            archive.append(contents)

            appendUInt32(0x02014b50, to: &centralDirectory)
            appendUInt16(20, to: &centralDirectory)
            appendUInt16(20, to: &centralDirectory)
            appendUInt16(0, to: &centralDirectory)
            appendUInt16(0, to: &centralDirectory)
            appendUInt16(0, to: &centralDirectory)
            appendUInt16(0x0021, to: &centralDirectory)
            appendUInt32(checksum, to: &centralDirectory)
            appendUInt32(UInt32(contents.count), to: &centralDirectory)
            appendUInt32(UInt32(contents.count), to: &centralDirectory)
            appendUInt16(UInt16(nameData.count), to: &centralDirectory)
            appendUInt16(0, to: &centralDirectory)
            appendUInt16(0, to: &centralDirectory)
            appendUInt16(0, to: &centralDirectory)
            appendUInt16(0, to: &centralDirectory)
            appendUInt32(0, to: &centralDirectory)
            appendUInt32(localOffset, to: &centralDirectory)
            centralDirectory.append(nameData)
        }

        let centralOffset = UInt32(archive.count)
        archive.append(centralDirectory)

        appendUInt32(0x06054b50, to: &archive)
        appendUInt16(0, to: &archive)
        appendUInt16(0, to: &archive)
        appendUInt16(UInt16(files.count), to: &archive)
        appendUInt16(UInt16(files.count), to: &archive)
        appendUInt32(UInt32(centralDirectory.count), to: &archive)
        appendUInt32(centralOffset, to: &archive)
        appendUInt16(0, to: &archive)
        return archive
    }

    private static func appendUInt16(_ value: UInt16, to data: inout Data) {
        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
    }

    private static func appendUInt32(_ value: UInt32, to data: inout Data) {
        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0 ..< 8 {
                crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
            }
        }
        return crc ^ 0xFFFF_FFFF
    }
}

enum TBPanelTab: CaseIterable {
    case stats, settings

    var title: String {
        switch self {
        case .stats: return "Stats"
        case .settings: return NSLocalizedString("TBPopoverView.settings.label", comment: "Settings label")
        }
    }
}

final class TBStatsPanelModel: ObservableObject {
    @Published var tab: TBPanelTab = .stats
    @Published var selection: TBStatsSelection
    @Published private(set) var statistics: TBStatistics
    @Published private(set) var historyError: Error?
    @Published private(set) var resetCount = 0
    @Published private(set) var showsDayFocus = false
    @Published private(set) var firstDayFocusRequest = 0
    private var awaitsFirstDayTab = true

    private var intervals: [TBRecordedInterval] = []

    init(now: Date = Date(), timeZone: TimeZone = .current) {
        let statistics = TBStatistics(timeZone: timeZone)
        self.statistics = statistics
        selection = TBStatsSelection(now: now, statistics: statistics)
    }

    func reset(now: Date = Date(), timeZone: TimeZone = .current) {
        refreshTimeZone(to: timeZone)
        selection = TBStatsSelection(now: now, statistics: statistics)
        tab = .stats
        showsDayFocus = false
        awaitsFirstDayTab = true
        resetCount += 1
    }

    func refreshCurrentDay(now: Date = Date()) {
        let today = statistics.calendar.startOfDay(for: now)
        guard today != selection.today else { return }
        selection = TBStatsSelection(now: now, statistics: statistics)
    }

    func clickDay(_ day: Date) {
        showsDayFocus = false
        awaitsFirstDayTab = false
        selection.clickDay(day)
    }

    func handleDayTab(backward: Bool) -> Bool {
        if !showsDayFocus { showsDayFocus = true }
        let startAtMonday = awaitsFirstDayTab && !backward
        awaitsFirstDayTab = false
        if startAtMonday {
            firstDayFocusRequest += 1
        }
        return startAtMonday
    }

    func updateHistory(_ snapshot: TBHistorySnapshot) {
        intervals = snapshot.intervals
        statistics = TBStatistics(intervals: intervals, timeZone: statistics.calendar.timeZone)
        historyError = nil
    }

    func failReading(_ error: Error) {
        historyError = error
    }

    func refreshTimeZone(to timeZone: TimeZone = .current) {
        let calendar = statistics.calendar
        guard calendar.timeZone != timeZone else { return }
        let updated = TBStatistics(intervals: intervals, timeZone: timeZone)
        selection.changeTimeZone(from: calendar, to: updated)
        statistics = updated
    }
}
