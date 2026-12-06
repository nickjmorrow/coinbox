import CoinboxCore
import SharedUI
import SwiftUI

/// The subscriptions billed to one account, as a checklist for replacing its card: tick each merchant once it has the new
/// card, see which ones moved to another account and which ended. Coinbox knows accounts, not physical cards.
/// Built from Juice direction A (design/juice/card-checklist/a.html).
struct CardChecklistView: View {
    @Binding var accountID: String
    /// The row of account chips at the top; the Mac picks the account in its own header instead.
    var showsAccountChips = true
    @Environment(AppModel.self) private var model
    @State private var confirmingStartOver = false

    var body: some View {
        let list = model.cardChecklist(accountID)
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                if showsAccountChips { accountChips }
                if let list { content(list) } else { EmptyState("Account not found", systemImage: "creditcard") }
            }
            .padding(Space.l)
            .frame(maxWidth: Layout.readableWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .screenSurface()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Start over for the next card", systemImage: "arrow.counterclockwise", role: .destructive) { confirmingStartOver = true }
                        .disabled((list?.updatedCount ?? 0) == 0)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("More")
            }
        }
        .confirmationDialog("Clear every “Updated” tick on \(list?.accountName ?? "this account")?", isPresented: $confirmingStartOver, titleVisibility: .visible) {
            Button("Clear \(list?.updatedCount ?? 0) ticks", role: .destructive) { model.startOverCard(accountID) }
        }
    }

    private var accountChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.s) {
                ForEach(model.cardSummaries(), id: \.accountID) { c in
                    FilterChip(c.accountName, isOn: c.accountID == accountID) { accountID = c.accountID }
                }
            }
        }
    }

    @ViewBuilder private func content(_ list: CardChecklist) -> some View {
        progress(list)
        if list.active.isEmpty {
            EmptyState("Nothing charging this account", systemImage: "creditcard", message: "No regular charges have come out of it lately.")
        } else {
            group("Active", count: list.active.count) {
                ForEach(list.active, id: \.subscription.key) { activeRow($0) }
            }
        }
        if !list.movedAway.isEmpty {
            group("Moved", count: list.movedAway.count) {
                ForEach(list.movedAway, id: \.key) { s in
                    ListRow(s.payee, subtitle: DisplayFormat.summary([s.cadence.name] + (s.movedOn.map { ["Since \(day($0))"] } ?? [])), leading: { EmptyView() }) {
                        amountStack(s.amount, dim: true) { Chip("Now on \(model.accountName(s.accountID))", tone: .info) }
                    }
                }
            }
        }
        if !list.ended.isEmpty {
            group("Ended", count: list.ended.count) {
                ForEach(list.ended, id: \.key) { s in
                    ListRow(s.payee, subtitle: endedDetail(s), leading: { EmptyView() }) {
                        amountStack(s.amount, dim: true) { Chip(endedTag(s)) }
                    }
                }
            }
        }
        Text("Detected from transaction history by account, not physical card.")
            .textRole(.footnote).foregroundStyle(ThemeColor.dim)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    private func progress(_ list: CardChecklist) -> some View {
        let total = list.active.count
        let done = total > 0 && list.updatedCount == total
        return Card {
            VStack(alignment: .leading, spacing: Space.m) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Card update checklist").textRole(.headline)
                    Spacer()
                    Text("\(list.updatedCount) of \(total) updated").textRole(.callout, weight: .semibold)
                        .foregroundStyle(done ? ThemeColor.done : ThemeColor.accent)
                }
                ProgressLine(total == 0 ? 0 : Double(list.updatedCount) / Double(total), tone: done ? .done : .accent, thickness: Space.xs)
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

    /// Tapping anywhere on the row ticks or unticks it.
    private func activeRow(_ item: CardChecklistItem) -> some View {
        let s = item.subscription
        let isUpdated = item.updatedOn != nil
        return Button { model.setCardUpdated(account: accountID, key: s.key, !isUpdated) } label: {
            ListRow(s.payee, subtitle: activeDetail(item), leading: { CheckCircle(isDone: isUpdated) }) {
                amountStack(s.amount, dim: isUpdated) {
                    if isUpdated { Chip("Updated", tone: .accent) } else { Text(s.cadence.name).textRole(.caption).foregroundStyle(ThemeColor.dim) }
                }
            }
        }
        .buttonStyle(.pressable)
        .sensoryFeedback(.success, trigger: isUpdated) { _, now in now }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(s.payee), \(Money.format(s.amount)), \(activeDetail(item))")
        .accessibilityValue(isUpdated ? "Updated" : "Not updated")
        .accessibilityAddTraits(.isButton)
    }

    private func amountStack(_ amount: Milliunits, dim: Bool, @ViewBuilder below: () -> some View) -> some View {
        VStack(alignment: .trailing, spacing: Space.xs) {
            Text(Money.format(amount)).textRole(.figure, weight: .semibold).foregroundStyle(dim ? ThemeColor.dim : ThemeColor.text)
            below()
        }
    }

    private func activeDetail(_ item: CardChecklistItem) -> String {
        let s = item.subscription
        if let on = item.updatedOn { return item.chargedSinceUpdate ? "Updated \(day(on)) · charged since" : "Updated \(day(on))" }
        return DisplayFormat.summary(["Last \(day(s.lastDate))", "Next \(day(s.nextExpected))"])
    }

    private func endedDetail(_ s: Subscription) -> String {
        s.state == .cancelling
            ? DisplayFormat.summary([s.cadence.name, "Next \(day(s.nextExpected))"])
            : DisplayFormat.summary([s.cadence.name, "Last charged \(day(s.lastDate))"])
    }

    private func endedTag(_ s: Subscription) -> String {
        switch s.state {
        case .cancelling: return "Cancelling"
        case .cancelled: return "Cancelled"
        default: return "Stopped"
        }
    }

    /// "Dec 14", with the year when it isn't this year (a yearly charge's last and next fall on the same day).
    private func day(_ iso: String) -> String {
        iso.prefix(4) == Fmt.today().prefix(4) ? Fmt.shortDate(iso) : "\(Fmt.shortDate(iso)), \(iso.prefix(4))"
    }
}

private enum Layout {
    /// Keeps the checklist a readable width on a wide Mac window.
    static let readableWidth: CGFloat = 640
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
