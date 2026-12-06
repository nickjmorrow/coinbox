import CoinboxCore
import SharedUI
import SwiftUI

enum Fmt {
    /// The amount as typed into a field: "1234.50", no symbols.
    static func edit(_ m: Milliunits) -> String {
        let cents = Money.divideRounded(abs(m), 10)
        return (m < 0 && cents > 0 ? "-" : "") + "\(cents / 100)." + String(format: "%02d", cents % 100)
    }

    /// "$1,234.56", "-5", "12" → milliunits; nil if it isn't a plain amount.
    static func parse(_ s: String) -> Milliunits? {
        let t = s.replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        return SimpleFIN.parseAmount(t.isEmpty ? "0" : t)
    }

    static func shortDate(_ iso: String) -> String {
        guard iso.count == 10, let m = Int(iso.dropFirst(5).prefix(2)), let d = Int(iso.suffix(2)), (1...12).contains(m) else { return iso }
        return ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][m - 1] + " \(d)"
    }

    static func today() -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        return String(format: "%04d-%02d-%02d", c.year ?? 2026, c.month ?? 1, c.day ?? 1)
    }

    static func date(_ iso: String) -> Date {
        let p = iso.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return Date() }
        return Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) ?? Date()
    }

    static func iso(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 2026, c.month ?? 1, c.day ?? 1)
    }
}

/// A money amount on a capsule: what a category has available, Ready to Assign. With a tone it is SharedUI's large
/// filled `Chip`; an empty amount (no tone) is the same chip, quiet.
struct AmountPill: View {
    let text: String
    let tone: Chip.Tone?
    var body: some View {
        if let tone {
            Chip(text, tone: tone, filled: true, size: .large)
        } else {
            Chip(text, size: .large).quiet()
        }
    }
}

/// Category choices grouped by their group, searchable: a form row, or with `inline` a dropdown outside a form
/// (a table cell or split line adds `.dropdownStyle(.valueOnly)`).
struct CategoryPicker: View {
    @Environment(AppModel.self) private var model
    let title: String
    @Binding var selection: String?
    var allowNone = true
    var includeCards = true
    var inline = false

    var body: some View {
        if inline {
            Dropdown(title.isEmpty ? "Category" : title, selection: $selection, sections: sections, label: name).searchable()
        } else {
            PickerRow(title, selection: $selection, sections: sections, name: name).searchable()
        }
    }

    private var sections: [OptionSection<String?>] {
        var result: [OptionSection<String?>] = []
        if allowNone { result.append(OptionSection(options: [nil])) }
        for entry in model.planGroups {
            let cats = entry.categories.filter { includeCards || $0.kind == .normal || entry.group.id != CategoryGroup.cardPaymentsID }
            if !cats.isEmpty { result.append(OptionSection(entry.group.name, options: cats.map { String?.some($0.id) })) }
        }
        if allowNone || selection == CoinboxCore.Category.readyToAssignID {
            result.append(OptionSection("Inflow", options: [CoinboxCore.Category.readyToAssignID]))
        }
        return result
    }

    private func name(_ id: String?) -> String {
        guard let id else { return allowNone ? "None" : "Choose" }
        if id == CoinboxCore.Category.readyToAssignID { return "Ready to Assign" }
        return model.category(id)?.name ?? "Choose"
    }
}

extension CoinboxCore.Transaction: @retroactive Identifiable {}
extension CoinboxCore.Category: @retroactive Identifiable {}
extension CategoryGroup: @retroactive Identifiable {}
