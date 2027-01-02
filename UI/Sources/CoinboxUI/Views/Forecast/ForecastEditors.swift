import CoinboxCore
import SharedUI
import SwiftUI

// MARK: - Plan settings

/// Every threshold the steps use, each beside the value published sources suggest.
struct AssumptionsEditor: View {
    enum FundSize: String, CaseIterable { case months = "Months of costs", amount = "A set amount" }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var s = ForecastSettings()
    @State private var size: FundSize = .months
    @State private var fund = ""
    @State private var floor = ""
    @State private var cutoff = ""
    @State private var ira = ""
    @State private var hsa = ""
    @State private var planLimit = ""
    @State private var rate = ""
    @State private var reserved = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    money("Starter fund at least", $floor)
                    suggestion("starterFundFloor", current: Fmt.parse(floor)) { floor = Fmt.edit($0) }
                    StepperRow("Or this many months of costs", value: $s.starterFundMonths, in: 0...12)
                    suggestion("starterFundMonths", current: Int64(s.starterFundMonths)) { s.starterFundMonths = Int($0) }
                    PickerRow("Size the full fund by", selection: $size, options: FundSize.allCases) { $0.rawValue }
                    if size == .months {
                        StepperRow("Full fund, in months of costs", value: $s.emergencyFundMonths, in: 0...24)
                        suggestion("emergencyFundMonths", current: Int64(s.emergencyFundMonths)) { s.emergencyFundMonths = Int($0) }
                    } else {
                        money("Full fund", $fund)
                    }
                    accountPicker("Emergency fund in", $s.emergencyAccountID, model.cashAccounts, none: "First savings account")
                    money("Set aside (taxes, known bills)", $reserved)
                } header: { Text("Emergency fund") } footer: { Text("Set-aside cash is never counted as spare.") }
                .listRowBackground(ThemeColor.card.view)
                Section {
                    field("High-interest cutoff APR %", $cutoff)
                    suggestion("highInterestAPRBasisPoints", current: basisPoints(cutoff).map(Int64.init)) { cutoff = plain(Int($0)) }
                } header: { Text("Debt") } footer: { Text("Cards at or above this rate are paid down first, highest rate first.") }
                .listRowBackground(ThemeColor.card.view)
                Section {
                    field("Savings rate target %", $rate)
                    suggestion("retirementSavingsRateBasisPoints", current: basisPoints(rate).map(Int64.init)) { rate = plain(Int($0)) }
                    money("IRA a year", $ira)
                    suggestion("iraAnnualLimit", current: Fmt.parse(ira)) { ira = Fmt.edit($0) }
                    accountPicker("IRA account", $s.iraAccountID, model.trackingAccounts, none: "None yet")
                    money("HSA a year", $hsa)
                    suggestion("hsaAnnualLimit", current: Fmt.parse(hsa)) { hsa = Fmt.edit($0) }
                    accountPicker("HSA account", $s.hsaAccountID, model.trackingAccounts, none: "No HSA")
                    money("Employer plan a year", $planLimit)
                    suggestion("retirementPlanAnnualLimit", current: Fmt.parse(planLimit)) { planLimit = Fmt.edit($0) }
                } header: { Text("Retirement") } footer: { Text("The HSA step is skipped without an HSA account. Suggestions are published rules of thumb and limits, not advice about you.") }
                .listRowBackground(ThemeColor.card.view)
                Section {
                    Button("Use every suggested value", role: .destructive) { model.resetForecastSettings(); dismiss() }
                } footer: { Text("Your goals and account choices stay.") }.listRowBackground(ThemeColor.card.view)
            }
            .formStyle(.grouped).rowsInList().listSurface()
            .navigationTitle("Plan Settings")
            .sheetActions(doneTitle: "Save", doneDisabled: draft == nil, onCancel: { dismiss() }, onDone: { if let d = draft, model.save(d) { dismiss() } })
        }
        #if os(macOS)
        .frame(width: 560, height: 680)
        #endif
        .sharedTheme(.coinbox)
        .onAppear(perform: load)
    }

    private var draft: ForecastSettings? {
        var d = s
        guard let f = Fmt.parse(floor), let i = Fmt.parse(ira), let h = Fmt.parse(hsa), let p = Fmt.parse(planLimit), let r = Fmt.parse(reserved),
              let c = basisPoints(cutoff), let t = basisPoints(rate) else { return nil }
        if size == .months { d.emergencyFundAmount = nil } else {
            guard let a = Fmt.parse(fund), a > 0 else { return nil }
            d.emergencyFundAmount = a
        }
        d.starterFundFloor = f; d.iraAnnualLimit = i; d.hsaAnnualLimit = h; d.retirementPlanAnnualLimit = p; d.reservedCash = r
        d.highInterestAPRBasisPoints = c; d.retirementSavingsRateBasisPoints = t
        return d
    }

    private func basisPoints(_ text: String) -> Int? { Decimal(string: text.trimmingCharacters(in: .whitespaces)).map { Int(truncating: NSDecimalNumber(decimal: $0 * 100)) } }
    private func plain(_ basisPoints: Int) -> String { percent(basisPoints).replacingOccurrences(of: "%", with: "") }

    private func load() {
        s = model.forecastSettings
        size = s.emergencyFundAmount == nil ? .months : .amount
        fund = s.emergencyFundAmount.map(Fmt.edit) ?? ""
        floor = Fmt.edit(s.starterFundFloor); ira = Fmt.edit(s.iraAnnualLimit); hsa = Fmt.edit(s.hsaAnnualLimit); planLimit = Fmt.edit(s.retirementPlanAnnualLimit)
        reserved = Fmt.edit(s.reservedCash)
        cutoff = plain(s.highInterestAPRBasisPoints)
        rate = plain(s.retirementSavingsRateBasisPoints)
    }

    /// "Suggested: …", the range and its source, with one tap to take it.
    @ViewBuilder private func suggestion(_ key: String, current: Int64?, use: @escaping (Int64) -> Void) -> some View {
        if let v = ForecastSuggestion.forKey(key) {
            let shown = key.hasSuffix("Months") ? "\(v.value)" : key.hasSuffix("BasisPoints") ? percent(Int(v.value)) : Money.format(v.value)
            VStack(alignment: .leading, spacing: Space.xxs) {
                ViewThatFits(in: .horizontal) {
                    HStack { suggested(shown, matches: current == v.value); Spacer(); useButton(v.value, current: current, use: use) }
                    VStack(alignment: .leading, spacing: Space.xs) { suggested(shown, matches: current == v.value); useButton(v.value, current: current, use: use) }
                }
                Text("\(v.note) (\(v.source))").textRole(.footnote).foregroundStyle(ThemeColor.dim)
            }
        }
    }

    private func suggested(_ value: String, matches: Bool) -> some View {
        Label("Suggested: \(value)", systemImage: matches ? "checkmark" : "lightbulb").textRole(.footnote, weight: .semibold).foregroundStyle(matches ? ThemeColor.done : ThemeColor.accent)
    }

    @ViewBuilder private func useButton(_ value: Int64, current: Int64?, use: @escaping (Int64) -> Void) -> some View {
        if current != value { Button("Use suggested") { use(value) }.buttonStyle(.secondary).controlSize(.small) }
    }

    private func money(_ title: String, _ text: Binding<String>) -> some View {
        LabeledContent(title) {
            TextField(title, text: text, prompt: Text("0.00")).labelsHidden().multilineTextAlignment(.trailing).textRole(.figure)
            #if os(iOS)
                .keyboardType(.decimalPad)
            #endif
        }
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        LabeledContent(title) {
            TextField(title, text: text).labelsHidden().multilineTextAlignment(.trailing).textRole(.figure)
            #if os(iOS)
                .keyboardType(.decimalPad)
            #endif
        }
    }

    private func accountPicker(_ title: String, _ id: Binding<String?>, _ accounts: [Account], none: String) -> some View {
        PickerRow(title, selection: id, options: [nil] + accounts.map { String?.some($0.id) }) { $0.map { model.accountName($0) } ?? none }
    }
}

// MARK: - Your goals

/// A goal being added or changed. `isNew` goals go to the end of the list.
struct GoalDraft: Identifiable {
    var id = UUID().uuidString.lowercased()
    var isNew = true
    var name = ""
    var amount = ""
    var hasDue = false
    var due = Date().addingTimeInterval(365 * 86400)
    var accountID: String?

    init() {}

    init(_ g: ForecastGoal) {
        id = g.id; isNew = false; name = g.name; amount = Fmt.edit(g.amount); accountID = g.accountID
        if let d = g.due { hasDue = true; due = Fmt.date(d) }
    }

    var goal: ForecastGoal? {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty, let a = Fmt.parse(amount), a > 0 else { return nil }
        return ForecastGoal(id: id, name: name.trimmingCharacters(in: .whitespaces), amount: a, due: hasDue ? Fmt.iso(due) : nil, accountID: accountID)
    }
}

struct GoalEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var draft: GoalDraft
    @State private var confirmingDelete = false

    private var goals: [ForecastGoal] { model.forecastSettings.goals }
    private var index: Int? { goals.firstIndex { $0.id == draft.id } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, such as a trip", text: $draft.name).separatorAtRowStart()
                    LabeledContent("Amount") {
                        TextField("Amount", text: $draft.amount, prompt: Text("0.00")).labelsHidden().multilineTextAlignment(.trailing).textRole(.figure)
                        #if os(iOS)
                            .keyboardType(.decimalPad)
                        #endif
                    }
                    ToggleRow("By a date", isOn: $draft.hasDue)
                    if draft.hasDue { DateRow("Date", date: $draft.due) }
                    PickerRow("Saved in", selection: $draft.accountID, options: [nil] + model.trackingAccounts.map { String?.some($0.id) }) {
                        $0.map { model.accountName($0) } ?? "Cash, with the emergency fund"
                    }
                } footer: { Text("Goals are filled after the standard steps, in the order they're listed. A date doesn't move a goal up; the plan says whether it makes it.") }
                .listRowBackground(ThemeColor.card.view)
                if let index {
                    Section {
                        Button { move(from: index, by: -1) } label: { Label("Fund earlier", systemImage: "arrow.up") }.disabled(index == 0)
                        Button { move(from: index, by: 1) } label: { Label("Fund later", systemImage: "arrow.down") }.disabled(index == goals.count - 1)
                        Button(role: .destructive) { confirmingDelete = true } label: { Label("Delete goal", systemImage: "trash") }
                    }.listRowBackground(ThemeColor.card.view)
                }
            }
            .formStyle(.grouped).rowsInList().listSurface()
            .navigationTitle(draft.isNew ? "New Goal" : "Goal")
            .sheetActions(doneTitle: "Save", doneDisabled: draft.goal == nil, onCancel: { dismiss() }, onDone: save)
            .confirmationDialog("Delete this goal?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete goal", role: .destructive) { write(goals.filter { $0.id != draft.id }) }
            }
        }
        #if os(macOS)
        .frame(width: 520, height: 520)
        #endif
        .sharedTheme(.coinbox)
    }

    private func save() {
        guard let goal = draft.goal else { return }
        var all = goals
        if let index { all[index] = goal } else { all.append(goal) }
        write(all)
    }

    private func move(from: Int, by: Int) {
        var all = goals
        all.swapAt(from, from + by)
        var s = model.forecastSettings
        s.goals = all
        model.save(s)
    }

    private func write(_ all: [ForecastGoal]) {
        var s = model.forecastSettings
        s.goals = all
        if model.save(s) { dismiss() }
    }
}
