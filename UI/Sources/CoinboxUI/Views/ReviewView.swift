#if os(macOS)
import CoinboxCore
import SharedUI
import SwiftUI

/// A month looking back: what each category spent next to what the following month has set aside.
/// Categories the next month looks short on carry a gold mark; clicking a row shows where the money went and offers to plan for it.
struct ReviewView: View {
    @Environment(AppModel.self) private var model
    @State private var month = MonthKey.current().previous
    @State private var expanded: Set<String> = []

    var body: some View {
        let review = model.review(month)
        VStack(spacing: 0) {
            header(review)
            Divider().overlay(ThemeColor.line)
            ScrollView {
                if let review {
                    LazyVStack(alignment: .leading, spacing: Space.xl) {
                        ForEach(review.groups, id: \.groupID) { group($0, total: review.spent) }
                    }
                    .padding(.horizontal, Space.l).padding(.vertical, Space.l)
                }
            }
        }
        .screenSurface()
    }

    private var next: MonthKey { month.next }

    /// Short by at least $25, and not because this month was a one-off.
    private func isShort(_ c: CategoryReview) -> Bool { c.planGap <= -25_000 && !unusual(c) }

    /// Spending well above the three-month average reads as a one-off, not a pace to plan for.
    private func unusual(_ c: CategoryReview) -> Bool { c.averageSpent > 0 && c.spent > c.averageSpent * 18 / 10 }

    // MARK: header

    private func header(_ r: MonthReview?) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.xs) {
                Button { month = month.previous } label: { Image(systemName: "chevron.left") }.buttonStyle(.borderless).accessibilityLabel("Previous month")
                Text(month.name).textRole(.title).foregroundStyle(ThemeColor.text).accessibilityAddTraits(.isHeader)
                Button { month = month.next } label: { Image(systemName: "chevron.right") }.buttonStyle(.borderless).accessibilityLabel("Next month")
                Spacer()
                if let r {
                    figure("In", r.income, .text)
                    figure("Out", r.spent, .text)
                    figure("Net", r.income - r.spent, r.income >= r.spent ? .done : .danger)
                }
            }
            if let r {
                let short = r.groups.flatMap(\.categories).filter(isShort)
                Text(short.isEmpty
                     ? "\(next.name)'s plan covers \(month.name)'s spending."
                     : "\(next.name)'s plan is \(Money.format(-short.reduce(0) { $0 + $1.planGap })) under \(month.name)'s spending in \(short.count) categories, marked below.")
                    .textRole(.body).foregroundStyle(ThemeColor.dim)
            }
        }
        .padding(.horizontal, Space.l).padding(.vertical, Space.l).background(ThemeColor.bar)
    }

    private func figure(_ title: String, _ amount: Milliunits, _ color: ThemeColor) -> some View {
        VStack(alignment: .trailing, spacing: Space.xxs) {
            Text(title).textRole(.caption).foregroundStyle(ThemeColor.dim)
            // Rounded like the app's other money figures; SharedUI's figure roles have no rounded design.
            Text(Money.format(amount)).font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit().foregroundStyle(color)
        }
        .accessibilityElement(children: .combine)
        .padding(.leading, Space.xl)
    }

    // MARK: groups

    private func group(_ g: GroupReview, total: Milliunits) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(g.name).textRole(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(month.name).frame(width: 110, alignment: .trailing)
                Text(next.name).frame(width: 110, alignment: .trailing)
            }
            .font(.caption.weight(.semibold)).foregroundStyle(ThemeColor.dim).padding(.bottom, Space.s)
            ForEach(g.categories, id: \.categoryID) { row($0) }
            Divider().overlay(ThemeColor.line).padding(.top, Space.xxs)
            HStack {
                Text(total > 0 && g.spent > 0 ? "\(Int((Double(g.spent) / Double(total) * 100).rounded()))% of spending" : "").textRole(.caption).foregroundStyle(ThemeColor.dim)
                Spacer()
                Text(Money.format(g.spent)).frame(width: 110, alignment: .trailing)
                Text(Money.format(g.nextAssigned)).frame(width: 110, alignment: .trailing)
            }
            .font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(ThemeColor.text).padding(.top, Space.s)
        }
    }

    @ViewBuilder private func row(_ c: CategoryReview) -> some View {
        let open = expanded.contains(c.categoryID)
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(Motion.standard) { if open { expanded.remove(c.categoryID) } else { expanded.insert(c.categoryID) } }
            } label: {
                HStack(spacing: Space.s) {
                    Circle().fill(isShort(c) ? AnyShapeStyle(ThemeColor.record) : AnyShapeStyle(.clear)).frame(width: 6, height: 6).accessibilityHidden(true)
                    Text(c.name).lineLimit(1).foregroundStyle(ThemeColor.text)
                    Spacer()
                    Text(Money.format(c.spent)).foregroundStyle(c.spent == 0 ? ThemeColor.dim : ThemeColor.text).frame(width: 110, alignment: .trailing)
                    Text(Money.format(c.nextFunded)).foregroundStyle(isShort(c) ? ThemeColor.record : c.nextFunded == 0 ? ThemeColor.dim : ThemeColor.text).frame(width: 110, alignment: .trailing)
                }
                .monospacedDigit().padding(.vertical, Space.xs).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isShort(c) ? "Short next month" : "")
            .background(open ? RoundedRectangle(cornerRadius: Radius.small, style: .continuous).fill(ThemeColor.card).padding(.horizontal, -Space.s) : nil)
            if open { details(c).enters(from: .top) }
        }
    }

    private func details(_ c: CategoryReview) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(unusual(c) ? "Usually \(Money.format(c.averageSpent)) a month; \(month.name) looks like a one-off." : "Usually \(Money.format(c.averageSpent)) a month.")
                .foregroundStyle(ThemeColor.dim)
            ForEach(c.topPayees, id: \.name) { p in
                HStack {
                    Text(p.name).lineLimit(1)
                    if p.count > 1 { Text("×\(p.count)").foregroundStyle(ThemeColor.dim) }
                    Spacer()
                    Text(Money.format(p.spent)).monospacedDigit()
                }
                .foregroundStyle(ThemeColor.dim)
            }
            if c.planGap < 0 {
                HStack(spacing: Space.s) {
                    Spacer()
                    if c.averageSpent > c.nextFunded && c.averageSpent < c.spent {
                        Button("Plan \(Money.format(c.averageSpent)) (usual)") { cover(c, to: c.averageSpent) }.buttonStyle(.bordered)
                    }
                    Button("Plan \(Money.format(c.spent)) (\(month.name))") { cover(c, to: c.spent) }.buttonStyle(.bordered)
                }
            }
        }
        .font(.callout).padding(.leading, Space.m).padding(.vertical, Space.s)
    }

    /// Raises the next month's assignment so the category has `amount` set aside there.
    private func cover(_ c: CategoryReview, to amount: Milliunits) {
        guard amount > c.nextFunded else { return }
        model.setAssigned(c.categoryID, month: next, c.nextAssigned + amount - c.nextFunded)
    }
}

extension MonthKey {
    /// "October", or "October 2025" outside this year.
    var name: String {
        let full = title
        return year == MonthKey.current().year ? String(full.split(separator: " ").first ?? "") : full
    }
}
#endif
