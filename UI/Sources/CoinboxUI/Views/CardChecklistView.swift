import CoinboxCore
import SharedUI
import SwiftUI

/// The subscriptions billed to one account, as a checklist for replacing its card: tick each merchant once it has the new
/// card, see which ones moved to another account and which ended. Coinbox knows accounts, not physical cards.
struct CardChecklistView: View {
    let accountID: String
    @Environment(AppModel.self) private var model
    @State private var confirmingStartOver = false

    var body: some View {
        ScrollView {
            if let list = model.cardChecklist(accountID) {
                content(list).padding(Space.l)
            } else {
                EmptyState("Account not found", systemImage: "creditcard")
            }
        }
        .screenSurface()
    }

    private func content(_ list: CardChecklist) -> some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            summary(list)
            if list.active.isEmpty {
                EmptyState("Nothing charging this account", systemImage: "creditcard",
                           message: "No regular charges have come out of it lately.")
            } else {
                group("Still charging", count: list.active.count) {
                    ForEach(list.active, id: \.subscription.key) { item in
                        CheckRow(item.subscription.payee, subtitle: activeDetail(item), value: amount(item.subscription), isDone: updated(item))
                    }
                }
            }
            if !list.movedAway.isEmpty {
                group("Moved to another account", count: list.movedAway.count) {
                    ForEach(list.movedAway, id: \.key) { s in
                        ListRow(s.payee, subtitle: movedDetail(s), value: amount(s))
                    }
                }
            }
            if !list.ended.isEmpty {
                group("Ended", count: list.ended.count) {
                    ForEach(list.ended, id: \.key) { s in
                        ListRow(s.payee, subtitle: endedDetail(s), value: amount(s)).done()
                    }
                }
            }
            Text("Coinbox sees which account paid, not which card, so every card on this account is listed together.")
                .textRole(.footnote).foregroundStyle(ThemeColor.dim)
            if list.updatedCount > 0 {
                Button("Start over for the next card", role: .destructive) { confirmingStartOver = true }
                    .buttonStyle(.secondary)
                    .confirmationDialog("Clear every “Updated” tick on \(list.accountName)?", isPresented: $confirmingStartOver, titleVisibility: .visible) {
                        Button("Clear \(list.updatedCount) ticks", role: .destructive) { model.startOverCard(accountID) }
                    }
            }
        }
        .frame(maxWidth: 640, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    private func summary(_ list: CardChecklist) -> some View {
        let total = list.active.count
        let done = total > 0 && list.updatedCount == total
        return VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline) {
                Text(total == 0 ? "No subscriptions" : "\(list.updatedCount) of \(total) updated").textRole(.headline)
                Spacer()
                if total > 0 { Text(Money.format(list.monthlyTotal) + " a month").textRole(.figureCallout).foregroundStyle(ThemeColor.dim) }
            }
            if total > 0 {
                ProgressLine(Double(list.updatedCount) / Double(total), tone: done ? .done : .accent, thickness: Space.xs)
                Text(done ? "Every subscription on this account has the new card." : "Tick each one once it has the new card details. Soonest charge first.")
                    .textRole(.callout).foregroundStyle(ThemeColor.dim)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func group(_ title: String, count: Int, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(title, count: count)
            RowGroup { rows() }
        }
    }

    private func updated(_ item: CardChecklistItem) -> Binding<Bool> {
        Binding(get: { item.updatedOn != nil }, set: { model.setCardUpdated(account: accountID, key: item.subscription.key, $0) })
    }

    /// "Dec 14", with the year when it isn't this year (a yearly charge's last and next fall on the same day).
    private func day(_ iso: String) -> String {
        iso.prefix(4) == Fmt.today().prefix(4) ? Fmt.shortDate(iso) : "\(Fmt.shortDate(iso)), \(iso.prefix(4))"
    }

    private func amount(_ s: Subscription) -> String { Money.format(s.amount) }

    private func activeDetail(_ item: CardChecklistItem) -> String {
        let s = item.subscription
        var parts = [s.cadence.name, "last \(day(s.lastDate))", "next \(day(s.nextExpected))"]
        if let on = item.updatedOn { parts = [s.cadence.name, item.chargedSinceUpdate ? "charged since update" : "updated \(day(on))"] }
        return DisplayFormat.summary(parts)
    }

    private func movedDetail(_ s: Subscription) -> String {
        DisplayFormat.summary(["Now on \(model.accountName(s.accountID))", s.movedOn.map { "since \(day($0))" } ?? "", s.cadence.name].filter { !$0.isEmpty })
    }

    private func endedDetail(_ s: Subscription) -> String {
        switch s.state {
        case .cancelling: return DisplayFormat.summary(["Marked to cancel", "next \(day(s.nextExpected))"])
        case .cancelled: return "Cancelled, last charged \(day(s.lastDate))"
        default: return "Stopped, last charged \(day(s.lastDate))"
        }
    }
}

extension SubscriptionCadence {
    /// "Monthly", "Every 2 weeks".
    var name: String {
        switch self {
        case .weekly: return "Weekly"
        case .biweekly: return "Every 2 weeks"
        case .monthly: return "Monthly"
        case .quarterly: return "Every 3 months"
        case .yearly: return "Yearly"
        }
    }
}
