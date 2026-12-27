import Foundation

/// The same content drives the native surface, the bitmap and the phone preview.
struct ContextBoard: Equatable, Sendable {
    struct Row: Equatable, Sendable {
        let label: String
        let value: String

        init(_ label: String, _ value: String) {
            self.label = ContextBoard.line(label, limit: 9)
            self.value = ContextBoard.line(value, limit: 30 - self.label.count)
        }
    }

    let title: String
    let rows: [Row]

    init(_ title: String, rows: [Row]) {
        self.title = Self.line(title, limit: 32)
        self.rows = Array(rows.prefix(3))
    }

    var text: String {
        ([title] + rows.map { $0.label.isEmpty ? $0.value : "\($0.label)  \($0.value)" })
            .joined(separator: "\n")
    }

    // Keep a single external field from adding rows or exceeding the G1 byte cap,
    // even for long composed characters. Truncate only at grapheme boundaries.
    private static func line(_ text: String, limit: Int) -> String {
        var line = ""
        let clean = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for character in clean {
            guard line.count < limit, line.utf8.count + character.utf8.count <= limit * 3 else {
                if !line.isEmpty { line.removeLast() }
                return line + "…"
            }
            line.append(character)
        }
        return line
    }

    static func status(now: Date, battery: G1BatteryState) -> ContextBoard {
        func percent(_ value: Int?) -> String { value.map { "\($0)%" } ?? "--" }
        return ContextBoard(now.formatted(date: .omitted, time: .shortened), rows: [
            Row("", now.formatted(.dateTime.weekday(.wide).month().day())),
            Row("G1", "L \(percent(battery.leftPercent))   R \(percent(battery.rightPercent))"),
            Row("Case", percent(battery.casePercent))
        ])
    }
}

extension GlanceCard {
    init(id: String, board: ContextBoard, expiresAt: Date) {
        self.init(id: id, pages: [board.text], expiresAt: expiresAt, board: board)
    }
}
