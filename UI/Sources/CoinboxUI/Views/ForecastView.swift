import Charts
import CoinboxCore
import SharedUI
import SwiftUI

/// Where each account is headed, paycheck by paycheck, if spare money follows the steps in docs/forecast-rules.md. Shared by the Mac and the iPhone.
struct ForecastView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("forecastMonths") private var months = 12
    @State private var editingIncome: Income?
    @State private var addingIncome = false
    @State private var editingAssumptions = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                header
                if let fc = model.forecast(months: months) {
                    let plan = model.forecastPlan()
                    if !fc.estimates.isEmpty { EstimatesNote(estimates: fc.estimates) }
                    ForEach(fc.warnings, id: \.self) { w in
                        Label(w, systemImage: "exclamationmark.triangle").textRole(.callout).foregroundStyle(ThemeColor.warning)
                    }
                    if let n = fc.currentStep, let step = fc.steps.first(where: { $0.number == n }) { NowCard(step: step, forecast: fc) }
                    StepsCard(forecast: fc)
                    accounts(fc, plan: plan)
                    paychecks(fc)
                }
                pay
                actions
            }
            .padding(Space.l)
            .frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
        }
        .screenSurface()
        .sheet(item: $editingIncome) { IncomeEditor(existing: $0) }
        .sheet(isPresented: $addingIncome) { IncomeEditor(existing: nil) }
        .sheet(isPresented: $editingAssumptions) { AssumptionsEditor() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            #if os(macOS)
                Text("Forecast").textRole(.title)
            #endif
            Text(Forecast.disclaimer).textRole(.footnote).foregroundStyle(ThemeColor.dim)
            Picker("Horizon", selection: $months) {
                Text("1 year").tag(12); Text("2 years").tag(24); Text("5 years").tag(60)
            }.pickerStyle(.segmented).labelsHidden()
        }
    }

    // MARK: Accounts

    private func accounts(_ fc: Forecast, plan: (baseline: ForecastBaseline, drift: ForecastDrift)?) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionLabel("Accounts")
            if let plan { Text("Dashed: your plan from \(Fmt.shortDate(plan.baseline.setOn)). Dots: actual balances.").textRole(.footnote).foregroundStyle(ThemeColor.dim) }
            ForEach(fc.accounts.filter { line in line.points.contains { $0.balance != 0 } }, id: \.accountID) { line in
                AccountForecastCard(line: line, plan: plan?.baseline.accounts.first { $0.accountID == line.accountID },
                                    actual: plan?.drift.accounts.first { $0.accountID == line.accountID })
            }
        }
    }

    // MARK: Paychecks

    private func paychecks(_ fc: Forecast) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionLabel("Next paychecks")
            if fc.paychecks.isEmpty { Text("No paydays in this period.").textRole(.callout).foregroundStyle(ThemeColor.dim) }
            ForEach(Array(fc.paychecks.prefix(6).enumerated()), id: \.offset) { _, check in
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(Fmt.shortDate(check.date)) · \(check.incomeName)").textRole(.headline).foregroundStyle(ThemeColor.text)
                        Spacer()
                        if check.isEstimate { Chip("Estimate", tone: .warning) }
                        Text(Money.format(check.netPay)).textRole(.figure).foregroundStyle(ThemeColor.done)
                    }
                    ForEach(Array(check.moves.enumerated()), id: \.offset) { _, move in
                        HStack(alignment: .firstTextBaseline) {
                            Text(move.step.map { "Step \($0): \(move.label)" } ?? "\(move.label) (from pay)").textRole(.callout).foregroundStyle(ThemeColor.dim)
                            Spacer()
                            Text(Money.format(move.amount)).textRole(.figureCallout).foregroundStyle(ThemeColor.text)
                        }
                    }
                }.cardSurface().accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: Pay and actions

    private var pay: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionLabel("Pay")
            ForEach(model.incomes) { income in
                Button { editingIncome = income } label: { IncomeRow(income: income).cardSurface() }.buttonStyle(.pressable)
            }
            Button { addingIncome = true } label: { Label("Add income", systemImage: "plus") }.buttonStyle(.secondary)
        }
    }

    private var actions: some View {
        ViewThatFits {
            HStack(spacing: Space.m) { actionButtons }
            VStack(alignment: .leading, spacing: Space.m) { actionButtons }
        }
    }

    @ViewBuilder private var actionButtons: some View {
        Button { editingAssumptions = true } label: { Label("Assumptions", systemImage: "slider.horizontal.3") }.buttonStyle(.secondary)
        Button { model.setForecastPlan(months: months) } label: { Label(model.forecastPlanSetOn == nil ? "Set as my plan" : "Replace my plan", systemImage: "flag") }.buttonStyle(.secondary)
        if model.forecastPlanSetOn != nil { Button("Clear plan", role: .destructive) { model.clearForecastPlan() }.buttonStyle(.secondary) }
    }
}

// MARK: - Steps

/// A step's mark: SharedUI's check circle for done and upcoming steps, an arrow for the current one and a dash for a
/// skipped one, all at the check circle's size.
private struct StepMark: View {
    let status: ForecastStepStatus
    var body: some View {
        Group {
            switch status {
            case .done, .upcoming: CheckCircle(isDone: status == .done)
            case .current: Image(systemName: "arrow.right.circle.fill").resizable().foregroundStyle(ThemeColor.accent)
            case .skipped: Image(systemName: "minus.circle").resizable().foregroundStyle(ThemeColor.dim)
            }
        }
        .frame(width: CheckCircle.size, height: CheckCircle.size)
        .accessibilityHidden(true)
    }
}

private extension ForecastStepStatus {
    var word: String {
        switch self {
        case .done: return "Done"
        case .current: return "Now"
        case .upcoming: return "Next"
        case .skipped: return "Skipped"
        }
    }

    var color: ThemeColor {
        switch self {
        case .done: return .done
        case .current: return .accent
        case .upcoming, .skipped: return .dim
        }
    }
}

/// The step to work on now: what completes it, where it stands, and when the forecast gets there.
private struct NowCard: View {
    let step: ForecastStep
    let forecast: Forecast

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline) {
                Text("Now · step \(step.number)").textRole(.label).foregroundStyle(ThemeColor.accent)
                Spacer()
                if !step.atPayroll { Chip(step.completesOn == nil ? "Not reached" : "On this path", tone: step.completesOn == nil ? .warning : .done) }
            }
            Text(step.title).textRole(.titleSmall).foregroundStyle(ThemeColor.text)
            Text("Done when: \(step.goal)").textRole(.callout).foregroundStyle(ThemeColor.text)
            Text(step.detail).textRole(.callout).foregroundStyle(ThemeColor.dim)
            if step.atPayroll {
                Text("Change this with your employer's payroll; the forecast moves no money for it.").textRole(.callout).foregroundStyle(ThemeColor.accent)
            } else {
                Text(step.completesOn.map { "On this path: done by \(DisplayFormat.day(Fmt.date($0)))" + (forecast.estimates.isEmpty ? "" : ", based on estimates") }
                    ?? "Not reached in this period.")
                    .textRole(.callout).foregroundStyle(step.completesOn == nil ? ThemeColor.warning : ThemeColor.done)
            }
            if let rate = forecast.savingsRateBasisPoints {
                Text("Retirement savings rate \(percent(rate)) of gross pay (target \(percent(forecast.savingsRateTargetBasisPoints))).").textRole(.footnote).foregroundStyle(ThemeColor.dim)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).cardSurface(.regular, edge: ThemeColor.accent)
    }
}

/// What the forecast rests on that isn't real yet: estimated pay, stand-in card rates. Every date and balance below depends on them.
private struct EstimatesNote: View {
    let estimates: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Label("Built on estimates", systemImage: "questionmark.circle").textRole(.headline).foregroundStyle(ThemeColor.warning)
            ForEach(estimates, id: \.self) { Text($0).textRole(.callout).foregroundStyle(ThemeColor.text) }
            Text("Dates and balances below use these numbers. Enter the real ones to clear this.").textRole(.footnote).foregroundStyle(ThemeColor.dim)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(Space.m)
        .background(ThemeColor.warning.soft(), in: .rect(cornerRadius: Radius.control, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

func percent(_ basisPoints: Int) -> String { Money.percent(basisPoints) }

private struct StepsCard: View {
    let forecast: Forecast

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionLabel("Steps", count: forecast.steps.count)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(forecast.steps.enumerated()), id: \.element.number) { index, step in
                    if index > 0 { Divider().overlay(ThemeColor.line) }
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        StepMark(status: step.status)
                        VStack(alignment: .leading, spacing: Space.xxs) {
                            HStack(alignment: .firstTextBaseline) {
                                Text("\(step.number). \(step.title)").textRole(.headline).foregroundStyle(step.status == .skipped ? ThemeColor.dim : ThemeColor.text)
                                Spacer()
                                Text(step.status == .done ? step.status.word : step.completesOn.map { Fmt.shortDate($0) + ", " + String($0.prefix(4)) + (forecast.estimates.isEmpty ? "" : " (est.)") }
                                    ?? step.status.word)
                                    .textRole(.footnote).foregroundStyle(step.status.color)
                            }
                            Text(step.goal).textRole(.callout).foregroundStyle(ThemeColor.dim)
                            if step.status != .done { Text(step.detail).textRole(.footnote).foregroundStyle(ThemeColor.dim) }
                        }
                    }
                    .padding(.horizontal, Space.l).padding(.vertical, Space.m)
                    .background { if step.status == .current { Rectangle().fill(ThemeColor.accent.soft()) } }
                    .accessibilityElement(children: .combine)
                }
            }.cardSurface(.rows)
        }
    }
}

// MARK: - Account charts

/// One account's projected line, with the saved plan dashed and actual balances as dots when a plan is set.
private struct AccountForecastCard: View {
    let line: ForecastAccountLine
    let plan: ForecastAccountLine?
    let actual: ForecastDrift.Line?

    private var first: Milliunits { line.points.first?.balance ?? 0 }
    private var last: Milliunits { line.points.last?.balance ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline) {
                Text(line.name).textRole(.headline).foregroundStyle(ThemeColor.text)
                Spacer()
                Text("\(Money.format(first)) → \(Money.format(last))").textRole(.figureCallout).foregroundStyle(last >= first ? ThemeColor.done : ThemeColor.text)
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            if let drift = actual?.points.last {
                Text("\(drift.difference >= 0 ? "Ahead of" : "Behind") plan by \(Money.format(abs(drift.difference))) on \(Fmt.shortDate(drift.date))")
                    .textRole(.footnote).foregroundStyle(drift.difference >= 0 ? ThemeColor.done : ThemeColor.warning)
            }
            Chart {
                ForEach(line.points, id: \.date) { p in
                    LineMark(x: .value("Date", Fmt.date(p.date)), y: .value("Balance", dollars(p.balance)), series: .value("Line", "Forecast")).foregroundStyle(ThemeColor.accent)
                }
                if let plan {
                    ForEach(plan.points, id: \.date) { p in
                        LineMark(x: .value("Date", Fmt.date(p.date)), y: .value("Balance", dollars(p.balance)), series: .value("Line", "Plan"))
                            .foregroundStyle(ThemeColor.dim).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                }
                if let actual {
                    ForEach(actual.points, id: \.date) { p in
                        PointMark(x: .value("Date", Fmt.date(p.date)), y: .value("Balance", dollars(p.actual))).foregroundStyle(ThemeColor.done).symbolSize(24)
                    }
                }
            }
            .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { if let d = v.as(Double.self) { Text(compact(d)).textRole(.fine) } } } }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.month(.abbreviated).year(.twoDigits)) } }
            .frame(height: 140)
            .accessibilityLabel("\(line.name): \(Money.format(first)) now, \(Money.format(last)) by \(Fmt.shortDate(line.points.last?.date ?? ""))")
        }.cardSurface()
    }

    private func dollars(_ m: Milliunits) -> Double { Double(m) / 1000 }
    private func compact(_ d: Double) -> String { abs(d) >= 1000 ? String(format: "$%.0fk", d / 1000) : String(format: "$%.0f", d) }
}

// MARK: - Assumptions

/// Every threshold the steps use, with the sources' values as defaults.
struct AssumptionsEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var s = ForecastSettings()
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
                    StepperRow("Or this many months of costs", value: $s.starterFundMonths, in: 0...12)
                    StepperRow("Full fund, in months of costs", value: $s.emergencyFundMonths, in: 0...24)
                    accountPicker("Emergency fund in", $s.emergencyAccountID, model.cashAccounts, none: "First savings account")
                    money("Set aside (taxes, known bills)", $reserved)
                } header: { Text("Emergency fund") } footer: { Text("Set-aside cash is never counted as spare.") }
                .listRowBackground(ThemeColor.card.view)
                Section {
                    field("High-interest cutoff APR %", $cutoff)
                } header: { Text("Debt") } footer: { Text("Cards at or above this rate are paid down first, highest rate first.") }
                .listRowBackground(ThemeColor.card.view)
                Section {
                    money("IRA a year", $ira)
                    accountPicker("IRA account", $s.iraAccountID, model.trackingAccounts, none: "None yet")
                    money("HSA a year", $hsa)
                    accountPicker("HSA account", $s.hsaAccountID, model.trackingAccounts, none: "No HSA")
                    money("Employer plan a year", $planLimit)
                    field("Savings rate target %", $rate)
                } header: { Text("Retirement") } footer: { Text("Defaults are the IRS limits for 2027. The HSA step is skipped without an HSA account.") }
                .listRowBackground(ThemeColor.card.view)
                Section {
                    Button("Reset to the sources' defaults", role: .destructive) { model.resetForecastSettings(); dismiss() }
                }.listRowBackground(ThemeColor.card.view)
            }
            .formStyle(.grouped).rowsInList().listSurface()
            .navigationTitle("Assumptions")
            .sheetActions(doneTitle: "Save", doneDisabled: draft == nil, onCancel: { dismiss() }, onDone: { if let d = draft, model.save(d) { dismiss() } })
        }
        #if os(macOS)
        .frame(width: 520, height: 640)
        #endif
        .sharedTheme(.coinbox)
        .onAppear(perform: load)
    }

    private var draft: ForecastSettings? {
        var d = s
        guard let f = Fmt.parse(floor), let i = Fmt.parse(ira), let h = Fmt.parse(hsa), let p = Fmt.parse(planLimit), let r = Fmt.parse(reserved),
              let c = basisPoints(cutoff), let t = basisPoints(rate) else { return nil }
        d.starterFundFloor = f; d.iraAnnualLimit = i; d.hsaAnnualLimit = h; d.retirementPlanAnnualLimit = p; d.reservedCash = r
        d.highInterestAPRBasisPoints = c; d.retirementSavingsRateBasisPoints = t
        return d
    }

    private func basisPoints(_ text: String) -> Int? { Decimal(string: text.trimmingCharacters(in: .whitespaces)).map { Int(truncating: NSDecimalNumber(decimal: $0 * 100)) } }

    private func load() {
        s = model.forecastSettings
        floor = Fmt.edit(s.starterFundFloor); ira = Fmt.edit(s.iraAnnualLimit); hsa = Fmt.edit(s.hsaAnnualLimit); planLimit = Fmt.edit(s.retirementPlanAnnualLimit)
        reserved = Fmt.edit(s.reservedCash)
        cutoff = percent(s.highInterestAPRBasisPoints).replacingOccurrences(of: "%", with: "")
        rate = percent(s.retirementSavingsRateBasisPoints).replacingOccurrences(of: "%", with: "")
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
        Picker(title, selection: id) {
            Text(none).tag(String?.none)
            ForEach(accounts, id: \.id) { Text($0.name).tag(Optional($0.id)) }
        }
    }
}
