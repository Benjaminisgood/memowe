import Foundation

struct AnniversaryOccurrence {
    let id: String
    let date: Date
    let components: DateComponents
}

enum AnniversaryDate {
    static func upcoming(_ entries: [[String: Any]], now: Date, timeZone: TimeZone, limit: Int) -> [AnniversaryOccurrence] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let currentYear = calendar.component(.year, from: now)
        var result = [AnniversaryOccurrence]()
        for entry in entries {
            guard let id = entry["id"] as? String, let date = entry["date"] as? String,
                  let annual = entry["annual"] as? Bool else { continue }
            let fields = date.split(separator: "-").compactMap { Int($0) }
            guard fields.count == 3 else { continue }
            let (origin, month, day) = (fields[0], fields[1], fields[2])
            guard (1...9999).contains(origin),
                  let original = calendar.date(from: DateComponents(year: origin, month: month, day: day, hour: 9)),
                  calendar.component(.month, from: original) == month,
                  calendar.component(.day, from: original) == day else { continue }
            var year = annual ? max(origin, currentYear) : origin
            var added = 0
            while year <= 9999 && added < limit {
                let parts = DateComponents(calendar: Calendar(identifier: .gregorian),
                                           year: year, month: month, day: day, hour: 9, minute: 0)
                if let moment = calendar.date(from: parts), moment > now,
                   calendar.component(.month, from: moment) == month,
                   calendar.component(.day, from: moment) == day {
                    result.append(AnniversaryOccurrence(id: id + "." + String(year), date: moment, components: parts))
                    added += 1
                }
                if !annual { break }
                year += 1
            }
        }
        return Array(result.sorted { ($0.date, $0.id) < ($1.date, $1.id) }.prefix(limit))
    }
}
