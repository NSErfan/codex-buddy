import Foundation

public struct DayLabelFormatter {
    private let calendar: Calendar
    private let today: Date
    private let yesterday: Date?
    private let firstRecentDay: Date?
    private let dateFormatter: DateFormatter
    private let weekdayFormatter: DateFormatter
    private var labels: [Date: String] = [:]

    public init(calendar: Calendar = .current, referenceDate: Date = .now) {
        self.calendar = calendar
        today = calendar.startOfDay(for: referenceDate)
        yesterday = calendar.date(byAdding: .day, value: -1, to: today)
        firstRecentDay = calendar.date(byAdding: .day, value: -6, to: today)

        dateFormatter = DateFormatter()
        dateFormatter.calendar = calendar
        dateFormatter.timeZone = calendar.timeZone
        dateFormatter.locale = calendar.locale ?? .current
        dateFormatter.dateStyle = .long
        dateFormatter.timeStyle = .none

        weekdayFormatter = DateFormatter()
        weekdayFormatter.calendar = calendar
        weekdayFormatter.timeZone = calendar.timeZone
        weekdayFormatter.locale = calendar.locale ?? .current
        weekdayFormatter.setLocalizedDateFormatFromTemplate("EEEE")
    }

    public mutating func label(for date: Date) -> String {
        let day = calendar.startOfDay(for: date)
        if let cached = labels[day] { return cached }

        let label: String
        if day == today { label = "Today" }
        else if day == yesterday { label = "Yesterday" }
        else if let firstRecentDay, day >= firstRecentDay, day < today { label = weekdayFormatter.string(from: day) }
        else { label = dateFormatter.string(from: day) }
        labels[day] = label
        return label
    }
}
