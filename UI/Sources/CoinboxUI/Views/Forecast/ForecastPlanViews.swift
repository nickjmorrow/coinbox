import Charts
import CoinboxCore
import SharedUI
import SwiftUI

private extension ForecastStep {
    var isGoal: Bool { goalID != nil }
    /// The steps money actually moves to, which the timeline shows.
    var fills: Bool { !atPayroll && status != .done && status != .skipped && needed != nil }
}

/// "2027-03-14" → "Mar 2027".
private func monthYear(_ iso: String) -> String { "\(Fmt.shortDate(iso).prefix(3)) \(iso.prefix(4))" }
private func fullDate(_ iso: String) -> String { "\(Fmt.shortDate(iso)), \(iso.prefix(4))" }

private func list(_ names: [String]) -> String {
    ListFormatter.localizedString(byJoining: names)
}

// MARK: - A year from now

/// What the plan finishes in the next year, what comes after, and where the money is then.
struct YearCard: View {
    let forecast: Forecast

    private var year: ForecastYear { forecast.year }
    private func names(_ numbers: [Int]) -> [String] { forecast.steps.filter { numbers.contains($0.number) }.map(\.title) }
    private var done: [String] { forecast.steps.filter { $0.status == .done && $0.number > 0 }.map(\.title) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel("In a year, by \(monthYear(year.through))")
            VStack(alignment: .leading, spacing: Space.m) {
                Text(year.finished.isEmpty ? "No new goal finishes in the next year on this path." : "You'll have finished \(list(names(year.finished))).")
                    .textRole(.titleSmall).foregroundStyle(ThemeColor.text)
                if !done.isEmpty { Text("Already done: \(list(done)).").textRole(.callout).foregroundStyle(ThemeColor.done) }
                if let n = year.current, let step = forecast.steps.first(where: { $0.number == n }) {
                    Text("You'll be working on \(step.title).").textRole(.callout).foregroundStyle(ThemeColor.text)
                }
                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(year.groups, id: \.name) { GroupRow(group: $0) }
                }
                timeline
                if !forecast.estimates.isEmpty { Text("Based on estimates.").textRole(.footnote).foregroundStyle(ThemeColor.warning) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).cardSurface(.regular, edge: ThemeColor.accent)
        }
    }

    @ViewBuilder private var timeline: some View {
        let rows = forecast.steps.filter { $0.fills && ($0.startsOn ?? $0.completesOn).map { $0 <= year.through } == true }
        if !rows.isEmpty {
            Chart(rows, id: \.number) { step in
                let end = step.completesOn.map { min($0, year.through) } ?? year.through
                let start = step.startsOn ?? forecast.from
                BarMark(xStart: .value("Starts", Fmt.date(start)),
                        // A step done in a day still needs a bar wide enough to see.
                        xEnd: .value("Finishes", max(Fmt.date(end), Fmt.date(start).addingTimeInterval(6 * 86400))),
                        y: .value("Step", step.title), height: .fixed(Space.m))
                    .foregroundStyle(step.completesOn.map { $0 <= year.through } == true ? ThemeColor.done : ThemeColor.accent)
                    .accessibilityLabel(step.title)
                    .accessibilityValue("\(fullDate(start)) to \(step.completesOn.map(fullDate) ?? "after the year")")
            }
            .chartXScale(domain: Fmt.date(forecast.from)...Fmt.date(year.through))
            .chartXAxis { AxisMarks(values: .stride(by: .month, count: 3)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.month(.abbreviated)) } }
            .chartYAxis { AxisMarks(preset: .aligned, position: .leading) { _ in AxisValueLabel().font(.caption) } }
            .chartYScale(domain: rows.map(\.title))
            .frame(height: CGFloat(rows.count) * 30 + 24)
            Label("Finishes within the year", systemImage: "circle.fill").textRole(.footnote).foregroundStyle(ThemeColor.done)
            if rows.contains(where: { $0.completesOn.map { $0 > year.through } ?? true }) {
                Label("Carries on after it", systemImage: "circle.fill").textRole(.footnote).foregroundStyle(ThemeColor.accent)
            }
        }
    }
}

private struct GroupRow: View {
    let group: ForecastYear.Group

    var body: some View {
        let change = group.then - group.now
        // Less debt is good news; more of anything else is.
        let good = group.name == "Card debt" ? change <= 0 : change >= 0
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) { name; Spacer(); amounts(change, good) }
            VStack(alignment: .leading, spacing: Space.xxs) { name; amounts(change, good) }
        }
        .accessibilityElement(children: .combine)
    }

    private var name: some View { Text(group.name).textRole(.callout).foregroundStyle(ThemeColor.dim) }

    private func amounts(_ change: Milliunits, _ good: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Text("\(Money.format(group.now)) → \(Money.format(group.then))").textRole(.figureCallout).foregroundStyle(ThemeColor.text)
            Text("\(change >= 0 ? "+" : "")\(Money.format(change))").textRole(.figureFootnote).foregroundStyle(good ? ThemeColor.done : ThemeColor.warning)
        }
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

/// The goals in order: what each is and why it comes there, how far along, how fast and when.
struct StepsCard: View {
    let forecast: Forecast
    let paychecksPerYear: Int
    let editGoal: (GoalDraft) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionLabel("Your goals, in order")
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(forecast.steps.enumerated()), id: \.element.number) { index, step in
                    if index > 0 { Divider().overlay(ThemeColor.line) }
                    row(step)
                        .padding(.horizontal, Space.l).padding(.vertical, Space.m)
                        .background { if step.status == .current { Rectangle().fill(ThemeColor.accent.soft()) } }
                }
            }.cardSurface(.rows)
            Button { editGoal(GoalDraft()) } label: { Label("Add a goal…", systemImage: "plus") }.buttonStyle(.secondary)
        }
    }

    private func row(_ step: ForecastStep) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            StepMark(status: step.status)
            VStack(alignment: .leading, spacing: Space.xs) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) { title(step); Spacer(); when(step) }
                    VStack(alignment: .leading, spacing: Space.xxs) { title(step); when(step) }
                }
                Text(step.why).textRole(.footnote).foregroundStyle(ThemeColor.dim)
                progress(step)
                if let line = paceLine(step) { Text(line).textRole(.callout).foregroundStyle(ThemeColor.text) }
                if let line = dueLine(step) { Label(line.text, systemImage: line.late ? "exclamationmark.triangle" : "checkmark").textRole(.footnote).foregroundStyle(line.late ? ThemeColor.warning : ThemeColor.done) }
                if step.status == .current || step.atPayroll && step.status != .done || step.status == .skipped, !step.detail.isEmpty {
                    Text(step.detail).textRole(.footnote).foregroundStyle(ThemeColor.dim)
                }
                if step.number == 7, let rate = forecast.savingsRateBasisPoints {
                    Text("Retirement savings: \(percent(rate)) of pay, your target is \(percent(forecast.savingsRateTargetBasisPoints)).").textRole(.footnote).foregroundStyle(ThemeColor.text)
                }
                if let id = step.goalID, let goal = forecast.settings.goals.first(where: { $0.id == id }) {
                    Button("Edit goal…") { editGoal(GoalDraft(goal)) }.buttonStyle(.secondary).controlSize(.small)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private func title(_ step: ForecastStep) -> some View {
        Text(step.number == 0 ? step.title : "\(step.number). \(step.title)").textRole(.headline)
            .foregroundStyle(step.status == .skipped ? ThemeColor.dim : ThemeColor.text)
    }

    private func when(_ step: ForecastStep) -> some View {
        let word: String
        switch step.status {
        case .done: word = "Done"
        case .skipped: word = "Skipped"
        default:
            if step.atPayroll { word = "Set at payroll" } else if step.completesOn == forecast.from { word = "You have the cash now" } else if let d = step.completesOn {
                word = "Finishes \(fullDate(d))" + (forecast.estimates.isEmpty ? "" : " (est.)")
            } else if step.needed != nil { word = "Not in this period" } else { word = step.status == .current ? "Now" : "Next" }
        }
        return Text(word).textRole(.footnote, weight: .semibold).foregroundStyle(step.status == .done ? ThemeColor.done : step.status == .skipped ? ThemeColor.dim : ThemeColor.accent)
    }

    @ViewBuilder private func progress(_ step: ForecastStep) -> some View {
        if let needed = step.needed, needed > 0, let saved = step.saved, step.status != .skipped {
            let payroll = step.number == 2 ? " a paycheck" : step.number == 7 ? " a year" : ""
            let text = step.number == 3 && step.status != .done ? "\(Money.format(needed)) to pay off" : "\(Money.format(saved)) of \(Money.format(needed))\(payroll)"
            ProgressLine(Double(saved) / Double(needed), tone: step.status == .done ? .done : .accent, thickness: Space.xs, label: "\(step.title) progress")
            Text(text).textRole(.figureFootnote).foregroundStyle(ThemeColor.dim)
        }
    }

    private func paceLine(_ step: ForecastStep) -> String? {
        guard let pace = step.monthlyPace, pace > 0 else { return nil }
        let check = paychecksPerYear > 0 ? " (\(Money.format(Money.divideRounded(pace * 12, Int64(paychecksPerYear)))) a paycheck)" : ""
        let from = step.startsOn.map { ", starting \(monthYear($0))" } ?? ""
        return "About \(Money.format(pace)) a month\(check)\(from)"
    }

    private func dueLine(_ step: ForecastStep) -> (text: String, late: Bool)? {
        guard let due = step.due, step.status != .done else { return nil }
        let late = step.completesOn.map { $0 > due } ?? true
        return (late ? "Later than your date, \(fullDate(due))" : "In time for \(fullDate(due))", late)
    }
}

// MARK: - Spending

/// What a month costs, both ways, which one the plan uses, and what was left out.
struct SpendingCard: View {
    @Environment(AppModel.self) private var model
    let spending: SpendingEstimate

    private var choice: Binding<SpendingBasis> {
        Binding(get: { spending.basis }, set: { basis in
            var s = model.forecastSettings
            s.spendingBasis = basis
            model.save(s)
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel("Living costs")
            VStack(alignment: .leading, spacing: Space.s) {
                Text("\(Money.format(spending.monthly)) a month, from \(spending.basis == .history ? "what you spend" : "your targets")").textRole(.titleSmall).foregroundStyle(ThemeColor.text)
                if spending.monthlyFromHistory != nil {
                    SegmentedPill("Living costs from", selection: choice, options: [SpendingBasis.history, .targets]) { $0 == .history ? "Your spending" : "Your targets" }
                }
                amount("Your spending", spending.monthlyFromHistory)
                amount("Your targets", spending.monthlyFromTargets)
                Text(explanation).textRole(.footnote).foregroundStyle(ThemeColor.dim)
                if !spending.oneOffs.isEmpty {
                    Text("Left out as one-offs").textRole(.label).foregroundStyle(ThemeColor.dim)
                    ForEach(Array(spending.oneOffs.prefix(5).enumerated()), id: \.offset) { _, o in
                        HStack(alignment: .firstTextBaseline) {
                            Text("\(fullDate(o.date)) · \(o.payee)").textRole(.callout).foregroundStyle(ThemeColor.text).lineLimit(1)
                            Spacer()
                            Text(Money.format(o.amount)).textRole(.figureCallout).foregroundStyle(ThemeColor.text)
                        }.accessibilityElement(children: .combine)
                    }
                    if spending.oneOffs.count > 5 { Text("and \(spending.oneOffs.count - 5) more").textRole(.footnote).foregroundStyle(ThemeColor.dim) }
                }
                if spending.uncategorized > 0 {
                    Label("\(spending.uncategorized) payments have no category and aren't counted.", systemImage: "exclamationmark.triangle").textRole(.footnote).foregroundStyle(ThemeColor.warning)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).cardSurface()
        }
    }

    private func amount(_ name: String, _ value: Milliunits?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).textRole(.callout).foregroundStyle(ThemeColor.dim)
            Spacer()
            Text(value.map { "\(Money.format($0)) a month" } ?? "Not enough history").textRole(.figureCallout).foregroundStyle(ThemeColor.text)
        }.accessibilityElement(children: .combine)
    }

    private var explanation: String {
        guard let first = spending.months.first, let last = spending.months.last, spending.monthlyFromHistory != nil else {
            return "Your spending is used once there are \(SpendingEstimate.minimumMonths) full months of transactions."
        }
        let empty = spending.emptyMonths.isEmpty ? "" : " \(spending.emptyMonths.count) months with no transactions aren't counted."
        return "Spending is the average of \(spending.months.count) full months, \(monthYear(first + "-01")) to \(monthYear(last + "-01")). Yearly and other irregular bills are averaged in."
            + " A large purchase with no target and nothing like it from the same payee is left out." + empty
    }
}
