import Foundation

/// Which monthly living cost the plan uses. `automatic` takes the history once there is enough of it.
public enum SpendingBasis: String, Codable, Sendable, CaseIterable { case automatic, history, targets }

/// What a month costs, worked out two ways: from what was actually spent, and from the category targets.
public struct SpendingEstimate: Codable, Sendable, Equatable {
    /// A large purchase left out of the average because nothing says it will happen again.
    public struct OneOff: Codable, Sendable, Equatable {
        public var date: String
        public var payee: String
        public var amount: Milliunits
    }

    /// Fewer complete months of data than this and the history isn't used.
    public static let minimumMonths = 3
    /// The most months looked back over.
    public static let windowMonths = 12
    /// A purchase is never a one-off below this, however small a usual month is.
    static let oneOffFloor: Milliunits = 500_000

    /// The choice in the settings.
    public var choice: SpendingBasis
    /// What the plan uses: `history` or `targets`.
    public var basis: SpendingBasis
    public var monthlyFromTargets: Milliunits
    /// Nil with fewer than `minimumMonths` complete months.
    public var monthlyFromHistory: Milliunits?
    /// The months averaged, "YYYY-MM", oldest first.
    public var months: [String]
    /// Months inside the window with no transactions at all: left out, since they are more likely missing than free.
    public var emptyMonths: [String]
    public var oneOffs: [OneOff]
    /// Outflows in those months with no category, which the history can't count.
    public var uncategorized: Int

    public var monthly: Milliunits { basis == .history ? monthlyFromHistory ?? monthlyFromTargets : monthlyFromTargets }

    private struct Purchase { var id: String; var month: String; var date: String; var payee: String?; var categoryID: String; var amount: Milliunits }

    /// `today`'s own month is not counted: it isn't over.
    static func make(choice: SpendingBasis, monthlyFromTargets: Milliunits, today: String, transactions: [Transaction], accounts: [Account],
                     categories: [Category], targeted: Set<String>, payeeNames: [String: String]) -> SpendingEstimate {
        let onBudget = Set(accounts.filter(\.onBudget).map(\.id))
        let investing = Set(accounts.filter { $0.kind == .asset }.map(\.id))
        let spending = Set(categories.filter { $0.kind == .normal }.map(\.id))
        let byID = Dictionary(transactions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let mine = transactions.filter { onBudget.contains($0.accountID) && $0.date <= today && $0.memo != "Starting Balance" }

        var purchases: [Purchase] = []
        var uncategorized: [String] = []
        for t in mine {
            if let pair = t.transferPairID.flatMap({ byID[$0] }), investing.contains(pair.accountID) { continue }   // saving, not spending
            let payee = t.payeeID.flatMap { payeeNames[$0] } ?? t.rawPayee
            let lines = t.splits.isEmpty ? t.categoryID.map { [($0, t.amount)] } ?? [] : t.splits.map { ($0.categoryID, $0.amount) }
            if lines.isEmpty, t.transferPairID == nil, t.amount < 0 { uncategorized.append(t.date) }
            for (category, amount) in lines where spending.contains(category) {
                purchases.append(Purchase(id: t.id, month: String(t.date.prefix(7)), date: t.date, payee: payee, categoryID: category, amount: -amount))
            }
        }

        let dates = mine.map(\.date)
        var months: [String] = [], empty: [String] = []
        if let thisMonth = MonthKey.containing(date: today), let first = dates.min(), var start = MonthKey.containing(date: first) {
            // A first month that begins part-way through would read as a cheap month.
            if (Int(first.suffix(2)) ?? 1) > 7 { start = start.next }
            let last = thisMonth.adding(months: -1)
            start = max(start, thisMonth.adding(months: -windowMonths))
            let active = Set(dates.map { String($0.prefix(7)) })
            for m in start <= last ? start.monthsThrough(last) : [] {
                if active.contains(m.string) { months.append(m.string) } else { empty.append(m.string) }
            }
        }

        let counted = Set(months)
        let inWindow = purchases.filter { counted.contains($0.month) }
        var history: Milliunits?
        var oneOffs: [OneOff] = []
        if months.count >= minimumMonths {
            let totals = months.map { m in inWindow.filter { $0.month == m }.reduce(0) { $0 + $1.amount } }.sorted()
            let median = (totals[(totals.count - 1) / 2] + totals[totals.count / 2]) / 2
            let threshold = max(oneOffFloor, median / 4)
            let recurs = { (p: Purchase) in
                p.payee != nil && purchases.contains { $0.id != p.id && $0.payee == p.payee && abs($0.amount - p.amount) * 4 <= p.amount }
            }
            let large = inWindow.filter { $0.amount > threshold && !targeted.contains($0.categoryID) && !recurs($0) }
            oneOffs = large.map { OneOff(date: $0.date, payee: $0.payee ?? "No payee", amount: $0.amount) }.sorted { ($0.date, $0.payee) > ($1.date, $1.payee) }
            let total = inWindow.reduce(0) { $0 + $1.amount } - large.reduce(0) { $0 + $1.amount }
            history = max(0, Money.divideRounded(total, Int64(months.count)))
        }
        let useHistory = choice != .targets && (history ?? 0) > 0
        return SpendingEstimate(choice: choice, basis: useHistory ? .history : .targets, monthlyFromTargets: monthlyFromTargets, monthlyFromHistory: history,
                                months: months, emptyMonths: empty, oneOffs: oneOffs, uncategorized: uncategorized.filter { counted.contains(String($0.prefix(7))) }.count)
    }
}
