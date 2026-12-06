import Foundation
import GRDB

/// What the person decided about a payee that charges on a schedule.
public enum SubscriptionDecision: String, Codable, Sendable, CaseIterable {
    case keep, cancel
    /// A regular charge that isn't a subscription (rent, a usual bar); hidden from the review.
    case ignore
}

public struct SubscriptionMark: Codable, Sendable, Equatable {
    /// The payee id, or `raw:` and the bank's payee text (letters only, lowercased) for charges that have no payee yet.
    public var key: String
    public var decision: SubscriptionDecision

    public init(key: String, decision: SubscriptionDecision) { self.key = key; self.decision = decision }

    static let rawPrefix = "raw:"
}

public enum SubscriptionCadence: String, Codable, Sendable {
    case weekly, biweekly, monthly, quarterly, yearly

    var days: Double {
        switch self {
        case .weekly: return 7
        case .biweekly: return 14
        case .monthly: return 30.44
        case .quarterly: return 91.31
        case .yearly: return 365.25
        }
    }
    /// The gaps between charges, in days, that count as this cadence.
    var gapRange: ClosedRange<Int> {
        switch self {
        case .weekly: return 5...9
        case .biweekly: return 12...16
        case .monthly: return 25...36
        case .quarterly: return 80...100
        case .yearly: return 340...390
        }
    }
    var chargesPerYear: Int64 {
        switch self {
        case .weekly: return 52
        case .biweekly: return 26
        case .monthly: return 12
        case .quarterly: return 4
        case .yearly: return 1
        }
    }
}

public enum SubscriptionState: String, Codable, Sendable {
    /// Still charging.
    case active
    /// Marked to cancel and still charging.
    case cancelling
    /// Marked to cancel and the expected charge didn't come.
    case cancelled
    /// Not marked to cancel, but it stopped charging.
    case stopped
    /// Marked as not a subscription.
    case ignored
}

public struct Subscription: Codable, Sendable, Equatable {
    /// What a mark is recorded against: the payee id, or `raw:…` for bank text with no payee.
    public var key: String
    /// The payee's name, or the latest bank text.
    public var payee: String
    public var categoryID: String?
    public var cadence: SubscriptionCadence
    /// The latest charge, positive.
    public var amount: Milliunits
    /// The charge before the latest, when the price changed.
    public var previousAmount: Milliunits?
    public var monthlyCost: Milliunits
    public var yearlyCost: Milliunits
    public var charges: Int
    public var firstDate: String
    public var lastDate: String
    public var nextExpected: String
    public var state: SubscriptionState
    public var decision: SubscriptionDecision?
    /// The account the latest charge came out of.
    public var accountID: String
    /// When the charges moved to `accountID` from another account recently: that account, and the first charge on the new one.
    public var movedFromAccountID: String?
    public var movedOn: String?
}

public struct SubscriptionReport: Codable, Sendable, Equatable {
    public var asOf: String
    /// What the active subscriptions (including ones marked to cancel) cost.
    public var monthlyTotal: Milliunits
    public var yearlyTotal: Milliunits
    /// What cancelling everything marked to cancel would save.
    public var monthlySavings: Milliunits
    /// Active first, most expensive first.
    public var subscriptions: [Subscription]
}

enum SubscriptionDetector {
    static let minimumCharges = 3
    /// A category whose name has this in it marks its payees as likely subscriptions, so two charges are enough.
    static let subscriptionCategoryWord = "subscription"
    /// Share of the gaps between charges that must fit the cadence (a missed or doubled month is allowed in a long history).
    static let regularShare = 0.75
    /// The last few charges must each be within this fraction of the latest (allows a price rise, not a varying bill).
    static let amountTolerance = 0.25
    static let recentChargesChecked = 3
    /// A charge is overdue, and the subscription counted as stopped, this many cadences after the last one (plus a few days' grace).
    static let overdueCadences = 1.5
    static let graceDays = 5.0
    /// Shorter payee names are too likely to turn up inside unrelated bank text.
    static let shortestMatchedName = 4
    /// A move to another account older than this is history, not news.
    static let recentMoveDays = 180

    struct Charge { var date: String; var day: Int; var amount: Milliunits; var categoryID: String?; var accountID: String }

    static func detect(transactions: [Transaction], payees: [Payee], categories: [Category], marks: [SubscriptionMark], asOf: String) -> SubscriptionReport {
        let payeeByID = Dictionary(payees.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let categoryName = Dictionary(categories.map { ($0.id, $0.name.lowercased()) }, uniquingKeysWith: { a, _ in a })
        let decisions = Dictionary(marks.map { ($0.key, $0.decision) }, uniquingKeysWith: { a, _ in a })
        let today = MonthKey.dayNumber(asOf) ?? 0
        let resolve = payeeResolver(transactions: transactions, payees: payees)
        var byPayee: [String: [Charge]] = [:]
        var rawName: [String: String] = [:]
        for t in transactions.sorted(by: { $0.date < $1.date }) where t.amount < 0 && t.transferPairID == nil && t.date <= asOf {
            guard let key = resolve(t), let day = MonthKey.dayNumber(t.date) else { continue }
            if let p = payeeByID[key], p.transferAccountID != nil { continue }
            if payeeByID[key] == nil { rawName[key] = t.rawPayee }
            byPayee[key, default: []].append(Charge(date: t.date, day: day, amount: -t.amount, categoryID: t.categoryID ?? t.splits.first?.categoryID, accountID: t.accountID))
        }
        var found: [Subscription] = []
        for (pid, unsorted) in byPayee {
            let charges = unsorted.sorted { ($0.day, $0.amount) < ($1.day, $1.amount) }
            guard let last = charges.last else { continue }
            let likely = last.categoryID.flatMap { categoryName[$0] }?.contains(subscriptionCategoryWord) ?? false
            guard charges.count >= (likely ? 2 : minimumCharges), let cadence = cadence(charges), steadyAmount(charges) else { continue }
            let overdue = Double(last.day) + cadence.days * overdueCadences + graceDays
            let isCharging = Double(today) <= overdue
            let decision = decisions[pid]
            let state: SubscriptionState
            switch decision {
            case .ignore: state = .ignored
            case .cancel: state = isCharging ? .cancelling : .cancelled
            case .keep, nil: state = isCharging ? .active : .stopped
            }
            let previous = charges.count >= 2 ? charges[charges.count - 2].amount : last.amount
            let move = recentMove(charges, today: today)
            let yearly = last.amount * cadence.chargesPerYear
            found.append(Subscription(key: pid, payee: payeeByID[pid]?.name ?? rawName[pid] ?? pid, categoryID: charges.last(where: { $0.categoryID != nil })?.categoryID, cadence: cadence, amount: last.amount,
                                      previousAmount: previous == last.amount ? nil : previous, monthlyCost: Money.divideRounded(yearly, 12), yearlyCost: yearly,
                                      charges: charges.count, firstDate: charges[0].date, lastDate: last.date,
                                      nextExpected: MonthKey.date(dayNumber: last.day + Int(cadence.days.rounded())), state: state, decision: decision,
                                      accountID: last.accountID, movedFromAccountID: move?.from, movedOn: move?.on))
        }
        let order: [SubscriptionState] = [.active, .cancelling, .cancelled, .stopped, .ignored]
        found.sort { (order.firstIndex(of: $0.state)!, -$0.yearlyCost, $0.payee) < (order.firstIndex(of: $1.state)!, -$1.yearlyCost, $1.payee) }
        let charging = found.filter { $0.state == .active || $0.state == .cancelling }
        let yearlyTotal = charging.reduce(0) { $0 + $1.yearlyCost }
        let savings = found.filter { $0.state == .cancelling }.reduce(0) { $0 + $1.yearlyCost }
        return SubscriptionReport(asOf: asOf, monthlyTotal: Money.divideRounded(yearlyTotal, 12), yearlyTotal: yearlyTotal,
                                  monthlySavings: Money.divideRounded(savings, 12), subscriptions: found)
    }

    /// Letters only, lowercased: "HELP.HBOMAX.COM" and "HBO Max" become "helphbomaxcom" and "hbomax".
    static func normalized(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter }) }

    /// Which payee a charge belongs to: its own payee; else the payee that bank text was given before; else the used payee with the longest name
    /// found inside the bank text; else the bank text itself (`raw:…`). Imports often arrive with no payee, so the bank text has to count.
    /// Unused payees are skipped because old imports leave unused near-duplicates ("Disneyplus" beside "Disney+") that would split a history.
    static func payeeResolver(transactions: [Transaction], payees: [Payee]) -> (Transaction) -> String? {
        var learned: [String: String] = [:]
        for t in transactions { if let pid = t.payeeID, let raw = t.rawPayee { learned[normalized(raw)] = pid } }
        let used = Set(transactions.compactMap(\.payeeID))
        let names = payees.filter { $0.transferAccountID == nil && used.contains($0.id) }.map { (normalized($0.name), $0.id) }.filter { $0.0.count >= shortestMatchedName }.sorted { $0.0.count > $1.0.count }
        return { t in
            if let pid = t.payeeID { return pid }
            guard let raw = t.rawPayee else { return nil }
            let text = normalized(raw)
            guard !text.isEmpty else { return nil }
            if let pid = learned[text] { return pid }
            if let match = names.first(where: { text.contains($0.0) }) { return match.1 }
            return SubscriptionMark.rawPrefix + text
        }
    }

    /// The cadence most of the gaps between charges fit, if any.
    static func cadence(_ charges: [Charge]) -> SubscriptionCadence? {
        let gaps = zip(charges, charges.dropFirst()).map { $1.day - $0.day }
        guard !gaps.isEmpty else { return nil }
        let median = gaps.sorted()[gaps.count / 2]
        guard let c = [SubscriptionCadence.weekly, .biweekly, .monthly, .quarterly, .yearly].first(where: { $0.gapRange.contains(median) }) else { return nil }
        let fitting = gaps.filter { c.gapRange.contains($0) }.count
        return Double(fitting) >= Double(gaps.count) * regularShare ? c : nil
    }

    /// The account the charges came from before the latest run on one account, when that run began within `recentMoveDays`.
    static func recentMove(_ charges: [Charge], today: Int) -> (from: String, on: String)? {
        guard let current = charges.last?.accountID, let before = charges.lastIndex(where: { $0.accountID != current }) else { return nil }
        let firstOnCurrent = charges[before + 1]
        guard today - firstOnCurrent.day <= recentMoveDays else { return nil }
        return (charges[before].accountID, firstOnCurrent.date)
    }

    static func steadyAmount(_ charges: [Charge]) -> Bool {
        let latest = Double(charges.last!.amount)
        return charges.suffix(recentChargesChecked).allSatisfy { abs(Double($0.amount) - latest) <= latest * amountTolerance }
    }
}

extension MonthKey {
    /// The "YYYY-MM-DD" for a count of days since 1970-01-01 (the inverse of `dayNumber`).
    public static func date(dayNumber z0: Int) -> String {
        // Civil from days (Howard Hinnant's algorithm).
        let z = z0 + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp + (mp < 10 ? 3 : -9)
        return String(format: "%04d-%02d-%02d", yoe + era * 400 + (m <= 2 ? 1 : 0), m, d)
    }
}

extension Store {
    static func subscriptionMark(_ key: String, _ db: Database) throws -> SubscriptionMark? {
        try Row.fetchOne(db, sql: "SELECT * FROM subscription_marks WHERE key = ?", arguments: [key]).flatMap(decodeSubscriptionMark)
    }
    static func decodeSubscriptionMark(_ row: Row) -> SubscriptionMark? {
        SubscriptionDecision(rawValue: row["decision"]).map { SubscriptionMark(key: row["key"], decision: $0) }
    }
}

extension Coinbox {
    public func subscriptionMarks() throws -> [SubscriptionMark] {
        try db.read { try Row.fetchAll($0, sql: "SELECT * FROM subscription_marks ORDER BY key").compactMap(Store.decodeSubscriptionMark) }
    }

    /// Payees that charge a steady amount on a regular schedule, found from the transaction history, with what was decided about each.
    public func subscriptions(asOf: String) throws -> SubscriptionReport {
        guard MonthKey.isValidDate(asOf) else { throw CoinboxError.invalid("the date must look like 2026-01-31") }
        return SubscriptionDetector.detect(transactions: try transactions(), payees: try payees(), categories: try categories(), marks: try subscriptionMarks(), asOf: asOf)
    }
}
