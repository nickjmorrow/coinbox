import Foundation
import GRDB

/// How often a paycheck arrives.
/// JSON: {"type": "weekly"}, {"type": "biweekly"}, {"type": "semiMonthly", "day1": 15, "day2": 31}, {"type": "monthly", "day": 1}.
/// A day past the end of a month means its last day, so 31 is "the last day of every month".
public enum PayCadence: Codable, Sendable, Equatable {
    case weekly
    case biweekly
    case semiMonthly(day1: Int, day2: Int)
    case monthly(day: Int)

    private enum Keys: String, CodingKey { case type, day1, day2, day }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "weekly": self = .weekly
        case "biweekly": self = .biweekly
        case "semiMonthly": self = .semiMonthly(day1: try c.decode(Int.self, forKey: .day1), day2: try c.decode(Int.self, forKey: .day2))
        case "monthly": self = .monthly(day: try c.decode(Int.self, forKey: .day))
        case let other: throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "unknown pay cadence \(other)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .weekly: try c.encode("weekly", forKey: .type)
        case .biweekly: try c.encode("biweekly", forKey: .type)
        case let .semiMonthly(a, b): try c.encode("semiMonthly", forKey: .type); try c.encode(a, forKey: .day1); try c.encode(b, forKey: .day2)
        case let .monthly(d): try c.encode("monthly", forKey: .type); try c.encode(d, forKey: .day)
        }
    }

    public var paychecksPerYear: Int {
        switch self {
        case .weekly: return 52
        case .biweekly: return 26
        case .semiMonthly: return 24
        case .monthly: return 12
        }
    }

    /// The days of the month a calendar cadence pays on; empty for weekly and biweekly.
    var monthDays: [Int] {
        switch self {
        case .weekly, .biweekly: return []
        case let .semiMonthly(a, b): return [a, b]
        case let .monthly(d): return [d]
        }
    }
}

public enum DeductionKind: String, Codable, Sendable, CaseIterable { case retirement, hsa, other }

/// Money taken out of a paycheck before it is deposited, and what the employer adds beside it.
public struct PayDeduction: Codable, Sendable, Equatable {
    public var kind: DeductionKind
    public var name: String
    /// What comes out of each paycheck.
    public var amount: Milliunits
    /// What the employer adds each paycheck (a retirement match, an HSA contribution).
    public var employerAmount: Milliunits
    /// The tracking account the money lands in, when there is one.
    public var accountID: String?
    /// Retirement only: the per-paycheck contribution that earns the whole employer match. Nil when there is no match or it isn't known.
    public var fullMatchAmount: Milliunits?

    public init(kind: DeductionKind, name: String, amount: Milliunits, employerAmount: Milliunits = 0, accountID: String? = nil, fullMatchAmount: Milliunits? = nil) {
        self.kind = kind; self.name = name; self.amount = amount; self.employerAmount = employerAmount; self.accountID = accountID; self.fullMatchAmount = fullMatchAmount
    }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(kind: try c.decodeIfPresent(DeductionKind.self, forKey: .kind) ?? .other, name: try c.decode(String.self, forKey: .name),
                  amount: try c.decode(Milliunits.self, forKey: .amount), employerAmount: try c.decodeIfPresent(Milliunits.self, forKey: .employerAmount) ?? 0,
                  accountID: try c.decodeIfPresent(String.self, forKey: .accountID), fullMatchAmount: try c.decodeIfPresent(Milliunits.self, forKey: .fullMatchAmount))
    }
}

/// A job or other regular pay: what lands in the bank each payday, when, and what was taken out first.
public struct Income: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    /// Take-home pay per paycheck: what is deposited.
    public var netPay: Milliunits
    /// Pay per paycheck before taxes and deductions; the retirement savings rate is measured against it.
    public var grossPay: Milliunits?
    public var cadence: PayCadence
    /// A payday, "YYYY-MM-DD": the first one this schedule covers. Weekly and biweekly pay counts from it.
    public var nextPayDate: String
    /// The account the pay is deposited into.
    public var depositAccountID: String?
    public var deductions: [PayDeduction]
    /// The amounts are an estimate (from an offer letter, say) until a real pay stub replaces them; anything computed from them says so.
    public var isEstimate: Bool

    public init(id: String = UUID().uuidString.lowercased(), name: String, netPay: Milliunits, grossPay: Milliunits? = nil, cadence: PayCadence, nextPayDate: String,
                depositAccountID: String? = nil, deductions: [PayDeduction] = [], isEstimate: Bool = false) {
        self.id = id; self.name = name; self.netPay = netPay; self.grossPay = grossPay; self.cadence = cadence; self.nextPayDate = nextPayDate
        self.depositAccountID = depositAccountID; self.deductions = deductions; self.isEstimate = isEstimate
    }

    /// Lenient: `name`, `netPay`, `cadence` and `nextPayDate` are required.
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString.lowercased(), name: try c.decode(String.self, forKey: .name),
                  netPay: try c.decode(Milliunits.self, forKey: .netPay), grossPay: try c.decodeIfPresent(Milliunits.self, forKey: .grossPay),
                  cadence: try c.decode(PayCadence.self, forKey: .cadence), nextPayDate: try c.decode(String.self, forKey: .nextPayDate),
                  depositAccountID: try c.decodeIfPresent(String.self, forKey: .depositAccountID),
                  deductions: try c.decodeIfPresent([PayDeduction].self, forKey: .deductions) ?? [],
                  isEstimate: try c.decodeIfPresent(Bool.self, forKey: .isEstimate) ?? false)
    }

    /// Paydays from `from` through `through` (both "YYYY-MM-DD", inclusive), oldest first. None fall before `nextPayDate`.
    public func payDates(from: String, through: String) -> [String] {
        let start = max(from, nextPayDate)
        guard start <= through, let anchor = MonthKey.dayNumber(nextPayDate), let first = MonthKey.dayNumber(start), let last = MonthKey.dayNumber(through) else { return [] }
        switch cadence {
        case .weekly, .biweekly:
            let step = cadence == .weekly ? 7 : 14
            let skipped = (first - anchor + step - 1) / step
            return stride(from: anchor + skipped * step, through: last, by: step).map(MonthKey.date(dayNumber:))
        case .semiMonthly, .monthly:
            guard let firstMonth = MonthKey.containing(date: start), let lastMonth = MonthKey.containing(date: through) else { return [] }
            let days = Set(cadence.monthDays)
            return firstMonth.monthsThrough(lastMonth).flatMap { m in
                Set(days.map { min($0, m.dayCount) }).sorted().map { m.string + String(format: "-%02d", $0) }
            }.filter { $0 >= start && $0 <= through }
        }
    }
}

extension Store {
    static func income(_ id: String, _ db: Database) throws -> Income? {
        try Row.fetchOne(db, sql: "SELECT body FROM incomes WHERE id = ?", arguments: [id]).map { try unjson($0["body"]) }
    }

    /// Refuses pay the projection can't make sense of.
    static func validate(_ i: Income, _ db: Database) throws {
        guard !i.name.trimmingCharacters(in: .whitespaces).isEmpty else { throw CoinboxError.invalid("an income needs a name") }
        guard i.netPay > 0 else { throw CoinboxError.invalid("net pay per paycheck must be more than zero") }
        if let g = i.grossPay, g < i.netPay { throw CoinboxError.invalid("gross pay can't be less than net pay") }
        guard MonthKey.isValidDate(i.nextPayDate) else { throw CoinboxError.invalid("the next pay date must look like 2026-01-31") }
        guard i.cadence.monthDays.allSatisfy((1...31).contains) else { throw CoinboxError.invalid("pay days are days of the month, 1 to 31 (31 means the last day)") }
        if case let .semiMonthly(a, b) = i.cadence, a == b { throw CoinboxError.invalid("semi-monthly pay needs two different days") }
        if let a = i.depositAccountID, try account(a, db) == nil { throw CoinboxError.notFound("account \(a)") }
        for d in i.deductions {
            guard d.amount >= 0, d.employerAmount >= 0, (d.fullMatchAmount ?? 0) >= 0 else { throw CoinboxError.invalid("deduction amounts can't be negative") }
            if let a = d.accountID, try account(a, db) == nil { throw CoinboxError.notFound("account \(a)") }
        }
    }
}

extension Coinbox {
    public func income(id: String) throws -> Income? { try db.read { try Store.income(id, $0) } }
    public func incomes() throws -> [Income] {
        let all: [Income] = try db.read { try Row.fetchAll($0, sql: "SELECT body FROM incomes").map { try unjson($0["body"]) } }
        return all.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }
}
