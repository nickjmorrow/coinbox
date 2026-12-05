import CoinboxCore
import SharedUI
import SwiftUI

extension Income: @retroactive Identifiable {}

extension PayCadence {
    /// "every two weeks", "twice a month (the 15th and the last day)".
    var label: String {
        func day(_ d: Int) -> String { d >= 31 ? "the last day" : "the \(d)\(d % 10 == 1 && d != 11 ? "st" : d % 10 == 2 && d != 12 ? "nd" : d % 10 == 3 && d != 13 ? "rd" : "th")" }
        switch self {
        case .weekly: return "every week"
        case .biweekly: return "every two weeks"
        case let .semiMonthly(a, b): return "twice a month (\(day(a)) and \(day(b)))"
        case let .monthly(d): return "every month on \(day(d))"
        }
    }
}

/// One income: its name, take-home and schedule, and when it next pays.
struct IncomeRow: View {
    let income: Income

    private var nextPayday: String? {
        let today = Fmt.today()
        guard let n = MonthKey.dayNumber(today) else { return nil }
        return income.payDates(from: today, through: MonthKey.date(dayNumber: n + 62)).first
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(income.name).textRole(.headline).foregroundStyle(ThemeColor.text)
                Text(income.cadence.label + (nextPayday.map { ", next \(Fmt.shortDate($0))" } ?? "")).textRole(.callout).foregroundStyle(ThemeColor.dim)
            }
            Spacer()
            Text(Money.format(income.netPay)).textRole(.figure).foregroundStyle(ThemeColor.done).lineLimit(1).minimumScaleFactor(0.5)
        }.accessibilityElement(children: .combine)
    }
}

/// Add or change an income: take-home, schedule, where it lands and what comes out of the paycheck first.
struct IncomeEditor: View {
    enum Schedule: String, CaseIterable { case weekly = "Every week", biweekly = "Every two weeks", semiMonthly = "Twice a month", monthly = "Monthly" }
    struct DeductionDraft: Identifiable {
        let id = UUID()
        var kind: DeductionKind = .retirement
        var name = ""
        var amount = ""
        var employer = ""
        var accountID: String?
        var fullMatch = ""
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let existing: Income?
    @State private var name = ""
    @State private var net = ""
    @State private var gross = ""
    @State private var schedule: Schedule = .biweekly
    @State private var day1 = 15
    @State private var day2 = 31
    @State private var nextPay = Date()
    @State private var depositID: String?
    @State private var deductions: [DeductionDraft] = []

    private var cadence: PayCadence {
        switch schedule {
        case .weekly: return .weekly
        case .biweekly: return .biweekly
        case .semiMonthly: return .semiMonthly(day1: day1, day2: day2)
        case .monthly: return .monthly(day: day1)
        }
    }

    private var draft: Income? {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty, let pay = Fmt.parse(net), pay > 0, !net.isEmpty else { return nil }
        let grossPay = gross.isEmpty ? nil : Fmt.parse(gross)
        if !gross.isEmpty && grossPay == nil { return nil }
        var lines: [PayDeduction] = []
        for d in deductions {
            guard let amount = Fmt.parse(d.amount), let employer = Fmt.parse(d.employer), let match = Fmt.parse(d.fullMatch) else { return nil }
            let fallback = d.kind == .retirement ? "Retirement" : d.kind == .hsa ? "HSA" : "Deduction"
            lines.append(PayDeduction(kind: d.kind, name: d.name.isEmpty ? fallback : d.name, amount: amount, employerAmount: employer, accountID: d.accountID,
                                      fullMatchAmount: d.kind == .retirement && !d.fullMatch.isEmpty ? match : nil))
        }
        return Income(id: existing?.id ?? UUID().uuidString.lowercased(), name: name.trimmingCharacters(in: .whitespaces), netPay: pay, grossPay: grossPay, cadence: cadence,
                      nextPayDate: Fmt.iso(nextPay), depositAccountID: depositID, deductions: lines)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name, prompt: Text("Job"))
                    money("Take-home pay", $net)
                    money("Gross pay (optional)", $gross)
                    Picker("Deposited into", selection: $depositID) {
                        Text("Not set").tag(String?.none)
                        ForEach(model.cashAccounts, id: \.id) { Text($0.name).tag(String?.some($0.id)) }
                    }
                } footer: { Text("Both are per paycheck. Take-home is what lands in the bank. Gross is before taxes and deductions; the retirement savings rate is measured against it.") }
                    .listRowBackground(ThemeColor.card.view)
                Section("Schedule") {
                    Picker("Paid", selection: $schedule) { ForEach(Schedule.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    if schedule == .semiMonthly { dayPicker("First day", $day1); dayPicker("Second day", $day2) }
                    if schedule == .monthly { dayPicker("Day", $day1) }
                    DatePicker("Next payday", selection: $nextPay, displayedComponents: .date)
                }.listRowBackground(ThemeColor.card.view)
                ForEach($deductions) { $d in
                    Section {
                        Picker("Kind", selection: $d.kind) { Text("Retirement").tag(DeductionKind.retirement); Text("HSA").tag(DeductionKind.hsa); Text("Other").tag(DeductionKind.other) }
                        TextField("Name", text: $d.name, prompt: Text(d.kind == .retirement ? "401(k)" : d.kind == .hsa ? "HSA" : "Health insurance"))
                        money("Each paycheck", $d.amount)
                        if d.kind != .other {
                            money("Employer adds", $d.employer)
                            Picker("Goes into", selection: $d.accountID) {
                                Text("Not set").tag(String?.none)
                                ForEach(model.trackingAccounts, id: \.id) { Text($0.name).tag(String?.some($0.id)) }
                            }
                        }
                        if d.kind == .retirement { money("Full match at", $d.fullMatch) }
                        Button("Remove deduction", role: .destructive) { deductions.removeAll { $0.id == d.id } }
                    } header: { Text("Before it lands") } footer: {
                        if d.kind == .retirement { Text("Full match at: the contribution per paycheck that earns the whole employer match.") }
                    }.listRowBackground(ThemeColor.card.view)
                }
                Section {
                    Button { deductions.append(DeductionDraft()) } label: { Label("Add a deduction", systemImage: "plus") }
                    if let existing { Button("Delete this income", role: .destructive) { model.deleteIncome(existing.id); dismiss() } }
                }.listRowBackground(ThemeColor.card.view)
            }
            .formStyle(.grouped).scrollContentBackground(.hidden).screenSurface()
            .navigationTitle(existing == nil ? "New income" : "Income")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { if let draft, model.save(draft) { dismiss() } }.disabled(draft == nil)
                }
            }
        }
        #if os(macOS)
        .frame(width: 500, height: 620)
        #endif
        .sharedTheme(.coinbox)
        .onAppear(perform: load)
    }

    private func money(_ title: String, _ text: Binding<String>) -> some View {
        LabeledContent(title) {
            TextField(title, text: text, prompt: Text("0.00")).labelsHidden().multilineTextAlignment(.trailing).textRole(.figure)
            #if os(iOS)
                .keyboardType(.decimalPad)
            #endif
        }
    }

    private func dayPicker(_ title: String, _ day: Binding<Int>) -> some View {
        Picker(title, selection: day) {
            ForEach(1...30, id: \.self) { Text("\($0)").tag($0) }
            Text("Last day").tag(31)
        }
    }

    private func load() {
        depositID = model.cashAccounts.first { $0.kind == .checking }?.id
        guard let i = existing else { return }
        name = i.name; net = Fmt.edit(i.netPay); gross = i.grossPay.map(Fmt.edit) ?? ""; nextPay = Fmt.date(i.nextPayDate); depositID = i.depositAccountID
        switch i.cadence {
        case .weekly: schedule = .weekly
        case .biweekly: schedule = .biweekly
        case let .semiMonthly(a, b): schedule = .semiMonthly; day1 = a; day2 = b
        case let .monthly(d): schedule = .monthly; day1 = d
        }
        deductions = i.deductions.map { DeductionDraft(kind: $0.kind, name: $0.name, amount: Fmt.edit($0.amount), employer: Fmt.edit($0.employerAmount), accountID: $0.accountID, fullMatch: $0.fullMatchAmount.map(Fmt.edit) ?? "") }
    }
}

#if os(macOS)
/// The Mac's income screen: every job's pay, with a sheet to add or change one.
struct IncomeView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Income?
    @State private var adding = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text("Income").textRole(.title)
                    Text("What each paycheck brings home, when it arrives, and what comes out of it before it lands.").textRole(.callout).foregroundStyle(ThemeColor.dim)
                }
                if model.incomes.isEmpty {
                    EmptyState("No income yet", systemImage: "banknote", message: "Add your pay and its schedule.") { Button("Add income") { adding = true }.buttonStyle(.primary) }
                } else {
                    ForEach(model.incomes) { income in
                        Button { editing = income } label: { IncomeRow(income: income).cardSurface() }.buttonStyle(.pressable)
                    }
                    Button { adding = true } label: { Label("Add income", systemImage: "plus") }.buttonStyle(.secondary)
                }
            }.padding(Space.l).frame(maxWidth: 640, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
        }
        .screenSurface()
        .sheet(item: $editing) { IncomeEditor(existing: $0) }
        .sheet(isPresented: $adding) { IncomeEditor(existing: nil) }
    }
}
#endif
