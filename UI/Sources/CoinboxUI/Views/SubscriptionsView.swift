#if os(macOS)
import CoinboxCore
import SharedUI
import SwiftUI

/// A cleanup pass over what charges on a schedule: the monthly and yearly cost up top, then each subscription to keep, cancel or
/// set aside as not a subscription. Ones marked to cancel stay listed until their next charge doesn't come.
struct SubscriptionsView: View {
    @Environment(AppModel.self) private var model
    @State private var showStopped = false
    @State private var showIgnored = false

    var body: some View {
        let report = model.subscriptions()
        let all = report?.subscriptions ?? []
        VStack(spacing: 0) {
            header(report, unreviewed: all.filter { $0.state == .active && $0.decision == nil }.count)
            Divider().overlay(ThemeColor.line)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.xl) {
                    if all.isEmpty { Text("No regular charges found yet.").foregroundStyle(ThemeColor.dim) }
                    section("To review", all.filter { $0.state == .active && $0.decision == nil })
                    section("To cancel", all.filter { $0.state == .cancelling }, note: "Still charging. These move to Cancelled once an expected charge doesn't come.")
                    section("Keeping", all.filter { $0.state == .active && $0.decision == .keep })
                    section("Cancelled", all.filter { $0.state == .cancelled })
                    collapsible("Stopped charging", all.filter { $0.state == .stopped }, open: $showStopped,
                                note: "No charge when one was due. Cancelled already, or charging under a name Coinbox doesn't recognise yet.")
                    collapsible("Not subscriptions", all.filter { $0.state == .ignored }, open: $showIgnored)
                }
                .padding(.horizontal, Space.l).padding(.vertical, Space.l)
            }
        }
        .screenSurface()
    }

    // MARK: header

    private func header(_ r: SubscriptionReport?, unreviewed: Int) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .firstTextBaseline) {
                Text("Subscriptions").textRole(.title)
                Spacer()
                if let r {
                    figure("A month", r.monthlyTotal, ThemeColor.text)
                    figure("A year", r.yearlyTotal, ThemeColor.text)
                    if r.monthlySavings > 0 { figure("Cancelling saves", r.monthlySavings, ThemeColor.done, suffix: "/mo") }
                }
            }
            Text(unreviewed == 0 ? "Everything still charging has a decision." : "\(unreviewed) to review. Keep, cancel, or set aside what isn't a subscription (rent, utilities).")
                .foregroundStyle(ThemeColor.dim)
        }
        .padding(.horizontal, Space.l).padding(.vertical, Space.l).background(ThemeColor.bar)
    }

    private func figure(_ title: String, _ amount: Milliunits, _ color: ThemeColor, suffix: String = "") -> some View {
        VStack(alignment: .trailing, spacing: Space.xxs) {
            Text(title).textRole(.caption).foregroundStyle(ThemeColor.dim)
            Text(Money.format(amount) + suffix).textRole(.figureMedium).foregroundStyle(color)
        }
        .padding(.leading, Space.xl)
    }

    // MARK: sections

    @ViewBuilder private func section(_ title: String, _ subs: [Subscription], note: String? = nil) -> some View {
        if !subs.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
                sectionTitle(title, subs)
                if let note { Text(note).textRole(.callout).foregroundStyle(ThemeColor.dim) }
                ForEach(subs, id: \.key) { SubscriptionRow(subscription: $0) }
            }
        }
    }

    @ViewBuilder private func collapsible(_ title: String, _ subs: [Subscription], open: Binding<Bool>, note: String? = nil) -> some View {
        if !subs.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
                Button { withAnimation(Motion.standard) { open.wrappedValue.toggle() } } label: {
                    HStack(spacing: Space.s) {
                        Image(systemName: "chevron.right").rotationEffect(.degrees(open.wrappedValue ? 90 : 0)).textRole(.columnHeader)
                        sectionTitle(title, subs)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if open.wrappedValue {
                    Group {
                        if let note { Text(note).textRole(.callout).foregroundStyle(ThemeColor.dim) }
                        ForEach(subs, id: \.key) { SubscriptionRow(subscription: $0) }
                    }
                    .enters(from: .top)
                }
            }
        }
    }

    private func sectionTitle(_ title: String, _ subs: [Subscription]) -> some View {
        HStack {
            Text(title).textRole(.headline)
            Text("\(subs.count)").foregroundStyle(ThemeColor.faint)
            Spacer()
            Text(Money.format(subs.reduce(0) { $0 + $1.monthlyCost }) + "/mo").textRole(.figureCallout).foregroundStyle(ThemeColor.dim)
        }
    }
}

private struct SubscriptionRow: View {
    @Environment(AppModel.self) private var model
    let subscription: Subscription

    var body: some View {
        let s = subscription
        Card {
            HStack(spacing: Space.m) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(spacing: Space.s) {
                        Text(s.payee).textRole(.headline).lineLimit(1)
                        if let was = s.previousAmount {
                            Chip("\(s.amount > was ? "up" : "down") from \(Money.format(was))", tone: s.amount > was ? .danger : .done, filled: true)
                        }
                    }
                    Text(detail(s)).textRole(.callout).foregroundStyle(ThemeColor.dim).lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: Space.xxs) {
                    Text(Money.format(s.amount) + " " + per(s.cadence)).textRole(.figure).fontWeight(.semibold)
                    Text(Money.format(s.yearlyCost) + " a year").textRole(.figureCallout).foregroundStyle(ThemeColor.dim)
                }
                decisionButtons(s)
            }
        }
    }

    private func detail(_ s: Subscription) -> String {
        var parts = [model.categoryName(s.categoryID)].filter { !$0.isEmpty }
        parts.append("\(s.charges) charges since \(Fmt.shortDate(s.firstDate))")
        switch s.state {
        case .active, .cancelling: parts.append("next around \(Fmt.shortDate(s.nextExpected))")
        case .cancelled, .stopped, .ignored: parts.append("last \(Fmt.shortDate(s.lastDate))")
        }
        return DisplayFormat.summary(parts)
    }

    private func per(_ c: SubscriptionCadence) -> String {
        switch c {
        case .weekly: return "a week"
        case .biweekly: return "every 2 weeks"
        case .monthly: return "a month"
        case .quarterly: return "every 3 months"
        case .yearly: return "a year"
        }
    }

    /// Clicking the decision already made clears it.
    private func decisionButtons(_ s: Subscription) -> some View {
        HStack(spacing: Space.xs) {
            choice("Keep", .keep, s, tint: ThemeColor.done)
            choice("Cancel", .cancel, s, tint: ThemeColor.accent)
            choice("Not one", .ignore, s, tint: ThemeColor.dim, help: "Not a subscription: rent, a utility, a regular shop. Hidden from the totals.")
        }
        .frame(width: 220, alignment: .trailing)
    }

    private func choice(_ title: String, _ decision: SubscriptionDecision, _ s: Subscription, tint: ThemeColor, help: String? = nil) -> some View {
        let chosen = s.decision == decision
        return Button { model.decide(subscription: s.key, chosen ? nil : decision) } label: {
            Text(title).textRole(.callout).fontWeight(chosen ? .semibold : .regular)
                .foregroundStyle(chosen ? ThemeColor.background : ThemeColor.text)
                .padding(.horizontal, Space.m).padding(.vertical, Space.xs)
                .background(Capsule().fill(chosen ? tint : ThemeColor.field))
        }
        .buttonStyle(.plain)
        .help(help ?? (chosen ? "Clear the decision" : title))
    }
}
#endif
