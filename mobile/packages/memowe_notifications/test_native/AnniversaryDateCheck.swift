import Foundation

@main enum AnniversaryDateCheck {
    static func check(_ date: String, _ annual: Bool, _ start: String, _ expected: String?, _ zone: String) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: zone)!
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let entries: [[String: Any]] = [["id": "test", "date": date, "annual": annual]]
        let result = AnniversaryDate.upcoming(entries, now: formatter.date(from: start)!, timeZone: formatter.timeZone,
                                             limit: 2)
        precondition(result.first.map { formatter.string(from: $0.date) } == expected, date)
        if annual && expected != nil { precondition(result.count == 2) }
    }

    static func main() {
        check("2024-02-29", true, "2028-02-29 09:00", "2032-02-29 09:00", "Asia/Shanghai")
        check("2096-02-29", true, "2099-05-01 12:00", "2104-02-29 09:00", "UTC")
        check("2028-01-01", true, "2026-12-31 18:00", "2028-01-01 09:00", "Asia/Shanghai")
        check("2026-12-03", false, "2026-12-04 00:00", nil, "UTC")
        check("2027-02-29", true, "2026-12-04 00:00", nil, "UTC")
        check("2027-03-14", false, "2027-03-13 10:00", "2027-03-14 09:00", "America/New_York")
        print("iOS anniversary calendar cases passed")
    }
}
