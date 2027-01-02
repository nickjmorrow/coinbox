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
    @State private var editingGoal: GoalDraft?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                header
                if let fc = model.forecast(months: months) {
                    let plan = model.forecastPlan()
                    if !fc.estimates.isEmpty {
                        EstimatesNote(estimates: fc.estimates, enterPay: model.incomes.first(where: \.isEstimate).map { income in { editingIncome = income } })
                    }
                    ForEach(fc.warnings, id: \.self) { w in
                        Label(w, systemImage: "exclamationmark.triangle").textRole(.callout).foregroundStyle(ThemeColor.warning)
                    }
                    YearCard(forecast: fc)
                    StepsCard(forecast: fc, paychecksPerYear: model.incomes.reduce(0) { $0 + $1.cadence.paychecksPerYear }, editGoal: { editingGoal = $0 })
                    SpendingCard(spending: fc.spending)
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
        .sheet(item: $editingGoal) { GoalEditor(draft: $0) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            #if os(macOS)
                Text("Forecast").textRole(.title)
            #endif
            Text(Forecast.disclaimer).textRole(.footnote).foregroundStyle(ThemeColor.dim)
            SegmentedPill("Horizon", selection: $months, options: [12, 24, 60]) { $0 == 12 ? "1 year" : "\($0 / 12) years" }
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
        Button { editingAssumptions = true } label: { Label("Plan settings", systemImage: "slider.horizontal.3") }.buttonStyle(.secondary)
        Button { model.setForecastPlan(months: months) } label: { Label(model.forecastPlanSetOn == nil ? "Set as my plan" : "Replace my plan", systemImage: "flag") }.buttonStyle(.secondary)
        if model.forecastPlanSetOn != nil { Button("Clear plan", role: .destructive) { model.clearForecastPlan() }.buttonStyle(.secondary) }
    }
}

// MARK: - Estimates

/// What the forecast rests on that isn't real yet: estimated pay, stand-in card rates. Every date and balance below depends on them.
private struct EstimatesNote: View {
    let estimates: [String]
    /// Opens the estimated pay to replace it; nil when the pay is real.
    let enterPay: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Label("Built on estimates", systemImage: "questionmark.circle").textRole(.headline).foregroundStyle(ThemeColor.warning)
            ForEach(estimates, id: \.self) { Text($0).textRole(.callout).foregroundStyle(ThemeColor.text) }
            Text("Dates and balances below use these numbers. Enter the real ones to clear this.").textRole(.footnote).foregroundStyle(ThemeColor.dim)
            if let enterPay { Button("Enter your real pay", action: enterPay).buttonStyle(.primary(compact: true)) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(Space.m)
        .background(ThemeColor.warning.soft(), in: .rect(cornerRadius: Radius.control, style: .continuous))
    }
}

func percent(_ basisPoints: Int) -> String { Money.percent(basisPoints) }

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
