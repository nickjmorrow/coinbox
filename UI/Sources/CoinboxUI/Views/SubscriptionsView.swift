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
            Divider().overlay(Theme.line)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    if all.isEmpty { Text("No regular charges found yet.").foregroundStyle(Theme.dim) }
                    section("To review", all.filter { $0.state == .active && $0.decision == nil })
                    section("To cancel", all.filter { $0.state == .cancelling }, note: "Still charging. These move to Cancelled once an expected charge doesn't come.")
                    section("Keeping", all.filter { $0.state == .active && $0.decision == .keep })
                    section("Cancelled", all.filter { $0.state == .cancelled })
                    collapsible("Stopped charging", all.filter { $0.state == .stopped }, open: $showStopped,
                                note: "No charge when one was due. Cancelled already, or charging under a name Coinbox doesn't recognise yet.")
                    collapsible("Not subscriptions", all.filter { $0.state == .ignored }, open: $showIgnored)
                }
                .padding(.horizontal, 20).padding(.vertical, 16)
            }
        }
        .background(Theme.background)
    }

    // MARK: header

    private func header(_ r: SubscriptionReport?, unreviewed: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Subscriptions").font(.title2.weight(.semibold))
                Spacer()
                if let r {
                    figure("A month", r.monthlyTotal, Theme.text)
                    figure("A year", r.yearlyTotal, Theme.text)
                    if r.monthlySavings > 0 { figure("Cancelling saves", r.monthlySavings, Theme.done, suffix: "/mo") }
                }
            }
            Text(unreviewed == 0 ? "Everything still charging has a decision." : "\(unreviewed) to review. Keep, cancel, or set aside what isn't a subscription (rent, utilities).")
                .foregroundStyle(Theme.dim)
        }
        .padding(.horizontal, 20).padding(.vertical, 16).background(Theme.bar)
    }

    private func figure(_ title: String, _ amount: Milliunits, _ color: Color, suffix: String = "") -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(title).font(.caption).foregroundStyle(Theme.dim)
            Text(Money.format(amount) + suffix).font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit().foregroundStyle(color)
        }
        .padding(.leading, 24)
    }

    // MARK: sections

    @ViewBuilder private func section(_ title: String, _ subs: [Subscription], note: String? = nil) -> some View {
        if !subs.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                sectionTitle(title, subs)
                if let note { Text(note).font(.callout).foregroundStyle(Theme.dim) }
                ForEach(subs, id: \.key) { SubscriptionRow(subscription: $0) }
            }
        }
    }

    @ViewBuilder private func collapsible(_ title: String, _ subs: [Subscription], open: Binding<Bool>, note: String? = nil) -> some View {
        if !subs.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Button { withAnimation(.snappyUI) { open.wrappedValue.toggle() } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").rotationEffect(.degrees(open.wrappedValue ? 90 : 0)).font(.caption.weight(.semibold))
                        sectionTitle(title, subs)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if open.wrappedValue {
                    Group {
                        if let note { Text(note).font(.callout).foregroundStyle(Theme.dim) }
                        ForEach(subs, id: \.key) { SubscriptionRow(subscription: $0) }
                    }
                    .appears(from: .top)
                }
            }
        }
    }

    private func sectionTitle(_ title: String, _ subs: [Subscription]) -> some View {
        HStack {
            Text(title).font(.headline)
            Text("\(subs.count)").foregroundStyle(Theme.faint)
            Spacer()
            Text(Money.format(subs.reduce(0) { $0 + $1.monthlyCost }) + "/mo").font(.callout).monospacedDigit().foregroundStyle(Theme.dim)
        }
    }
}

private struct SubscriptionRow: View {
    @Environment(AppModel.self) private var model
    let subscription: Subscription

    var body: some View {
        let s = subscription
        Card {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(s.payee).font(.headline).lineLimit(1)
                        if let was = s.previousAmount {
                            Pill(text: "\(s.amount > was ? "up" : "down") from \(Money.format(was))", fill: s.amount > was ? Theme.danger : Theme.done)
                        }
                    }
                    Text(detail(s)).font(.callout).foregroundStyle(Theme.dim).lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Money.format(s.amount) + " " + per(s.cadence)).font(.headline).monospacedDigit()
                    Text(Money.format(s.yearlyCost) + " a year").font(.callout).monospacedDigit().foregroundStyle(Theme.dim)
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
        return parts.joined(separator: " · ")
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
        HStack(spacing: 4) {
            choice("Keep", .keep, s, tint: Theme.done)
            choice("Cancel", .cancel, s, tint: Theme.accent)
            choice("Not one", .ignore, s, tint: Theme.dim, help: "Not a subscription: rent, a utility, a regular shop. Hidden from the totals.")
        }
        .frame(width: 220, alignment: .trailing)
    }

    private func choice(_ title: String, _ decision: SubscriptionDecision, _ s: Subscription, tint: Color, help: String? = nil) -> some View {
        let chosen = s.decision == decision
        return Button { model.decide(subscription: s.key, chosen ? nil : decision) } label: {
            Text(title).font(.callout.weight(chosen ? .semibold : .regular))
                .foregroundStyle(chosen ? Theme.background : Theme.text)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(chosen ? tint : Theme.field))
        }
        .buttonStyle(.plain)
        .help(help ?? (chosen ? "Clear the decision" : title))
    }
}
#endif
