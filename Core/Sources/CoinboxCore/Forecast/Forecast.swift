import Foundation
import GRDB

public enum ForecastStepStatus: String, Codable, Sendable { case done, current, upcoming, skipped }

public struct ForecastStep: Codable, Sendable, Equatable {
    public var number: Int
    public var title: String
    /// As of today.
    public var status: ForecastStepStatus
    /// What completes the step.
    public var goal: String
    /// Where it stands, or what to change.
    public var detail: String
    /// When the projection first completes it; nil when already done, when it moves no money, or when it isn't reached within the horizon.
    public var completesOn: String?
    /// True for the steps the forecast can't move money for (the employer match and the plan limit): they change at payroll.
    public var atPayroll: Bool
    /// Why it comes here in the order, in one line.
    public var why: String
    /// How far along it is, out of `needed`; both nil for steps with no amount.
    public var saved: Milliunits?
    public var needed: Milliunits?
    /// Money a month going to it while it is being filled; nil when it moves none in the period.
    public var monthlyPace: Milliunits?
    /// The first day money goes to it after today.
    public var startsOn: String?
    /// The goal this step is, for your own goals.
    public var goalID: String?
    /// When you wanted a goal by.
    public var due: String?
}

/// Where things stand a year from today.
public struct ForecastYear: Codable, Sendable, Equatable {
    public struct Group: Codable, Sendable, Equatable {
        public var name: String
        public var now: Milliunits
        public var then: Milliunits
    }

    public var through: String
    /// Steps not done today that the plan completes within the year.
    public var finished: [Int]
    /// The step you'd be working on at the end of it.
    public var current: Int?
    /// Cash, card debt and savings accounts: today and a year on.
    public var groups: [Group]
}

public struct ForecastPoint: Codable, Sendable, Equatable {
    public var date: String
    public var balance: Milliunits
}

public struct ForecastAccountLine: Codable, Sendable, Equatable {
    /// An account id, or "forecast:…" for a placeholder (an IRA or payroll deduction with no account chosen).
    public var accountID: String
    public var name: String
    /// cash, card, tracking or placeholder.
    public var role: String
    public var points: [ForecastPoint]
}

public struct ForecastMove: Codable, Sendable, Equatable {
    /// The step it serves; nil for payroll deductions.
    public var step: Int?
    public var label: String
    public var accountID: String?
    public var amount: Milliunits
}

public struct ForecastPaycheck: Codable, Sendable, Equatable {
    public var date: String
    public var incomeID: String
    public var incomeName: String
    public var netPay: Milliunits
    /// The pay is an estimate (see `Income.isEstimate`).
    public var isEstimate: Bool
    /// Where the money goes: payroll deductions first, then what the steps move.
    public var moves: [ForecastMove]
}

public struct Forecast: Codable, Sendable, Equatable {
    public static let disclaimer = "A rules-based projection from published general guidance, not individual financial advice."

    public var from: String
    public var through: String
    /// Living costs a month, as the plan uses them (see `spending`).
    public var monthlyCost: Milliunits
    public var spending: SpendingEstimate
    public var year: ForecastYear
    public var currentStep: Int?
    public var steps: [ForecastStep]
    public var accounts: [ForecastAccountLine]
    public var paychecks: [ForecastPaycheck]
    /// Payroll retirement contributions (yours and the employer's) as a share of gross pay; nil without gross pay.
    public var savingsRateBasisPoints: Int?
    public var savingsRateTargetBasisPoints: Int
    public var warnings: [String]
    /// Inputs that are estimates, one sentence each. When any is present, every date and balance here rests on them.
    public var estimates: [String]
    public var settings: ForecastSettings
    public var suggestions: [ForecastSuggestion]
    public var disclaimer: String
}

/// A forecast saved as the plan, to compare actual balances against.
public struct ForecastBaseline: Codable, Sendable, Equatable {
    public var setOn: String
    public var accounts: [ForecastAccountLine]

    public init(setOn: String, accounts: [ForecastAccountLine]) { self.setOn = setOn; self.accounts = accounts }
}

public struct ForecastDrift: Codable, Sendable, Equatable {
    public struct Point: Codable, Sendable, Equatable {
        public var date: String
        public var plan: Milliunits
        public var actual: Milliunits
        /// Actual minus plan: positive is ahead of the plan for cash and savings, and less owed for cards.
        public var difference: Milliunits
    }

    public struct Line: Codable, Sendable, Equatable {
        public var accountID: String
        public var name: String
        public var points: [Point]
    }

    public var setOn: String
    public var asOf: String
    public var accounts: [Line]
}

extension Store {
    static func forecastValue<T: Decodable>(_ key: String, _ db: Database) throws -> T? {
        try Row.fetchOne(db, sql: "SELECT body FROM forecast WHERE key = ?", arguments: [key]).map { try unjson($0["body"]) }
    }

    static func validate(_ s: ForecastSettings, _ db: Database) throws {
        let amounts = [s.starterFundFloor, s.iraAnnualLimit, s.hsaAnnualLimit, s.retirementPlanAnnualLimit, s.reservedCash]
        guard amounts.allSatisfy({ $0 >= 0 }) else { throw CoinboxError.invalid("forecast amounts can't be negative") }
        guard (0...24).contains(s.starterFundMonths), (0...24).contains(s.emergencyFundMonths) else { throw CoinboxError.invalid("fund sizes are 0 to 24 months of costs") }
        guard (0...10000).contains(s.highInterestAPRBasisPoints), (0...10000).contains(s.retirementSavingsRateBasisPoints) else {
            throw CoinboxError.invalid("rates are basis points, 0 to 10000 (1000 = 10%)")
        }
        if let a = s.emergencyFundAmount, a <= 0 { throw CoinboxError.invalid("a set emergency fund must be more than zero") }
        var ids = Set<String>()
        for g in s.goals {
            guard !g.name.trimmingCharacters(in: .whitespaces).isEmpty else { throw CoinboxError.invalid("a goal needs a name") }
            guard g.amount > 0 else { throw CoinboxError.invalid("a goal's amount must be more than zero") }
            guard ids.insert(g.id).inserted else { throw CoinboxError.invalid("two goals share the id \(g.id)") }
            if let due = g.due, !MonthKey.isValidDate(due) { throw CoinboxError.invalid("a goal's date must look like 2026-01-31") }
        }
        for id in [s.emergencyAccountID, s.iraAccountID, s.hsaAccountID].compactMap({ $0 }) + s.goals.compactMap(\.accountID) where try account(id, db) == nil {
            throw CoinboxError.notFound("account \(id)")
        }
    }
}

extension Coinbox {
    public func forecastSettings() throws -> ForecastSettings { try db.read { try Store.forecastValue("settings", $0) } ?? ForecastSettings() }
    public func forecastBaseline() throws -> ForecastBaseline? { try db.read { try Store.forecastValue("baseline", $0) } }

    /// Every account projected paycheck by paycheck from `today` for `months` months, under the steps in docs/forecast-rules.md.
    public func forecast(from today: String, months: Int = 12) throws -> Forecast {
        guard MonthKey.isValidDate(today), let month = MonthKey.containing(date: today) else { throw CoinboxError.invalid("the start date must look like 2026-01-31") }
        guard (1...600).contains(months) else { throw CoinboxError.invalid("the horizon is 1 to 600 months") }
        let day = Int(today.suffix(2)) ?? 1
        func date(after count: Int) -> String {
            let end = month.adding(months: count)
            return end.string + String(format: "-%02d", min(day, end.dayCount))
        }
        let settings = try forecastSettings()
        let hiddenGroups = Set(try categoryGroups().filter(\.hidden).map(\.id))
        let categories = try categories()
        let living = Set(categories.filter { $0.kind == .normal && !$0.hidden && !hiddenGroups.contains($0.groupID) }.map(\.id))
        let targets = try targets()
        let accounts = try accounts()
        let transactions = try transactions(accountID: nil)
        let spending = SpendingEstimate.make(
            choice: settings.spendingBasis, monthlyFromTargets: TargetMath.costToBeMe(targets.filter { living.contains($0.categoryID) }, asOf: month),
            today: today, transactions: transactions, accounts: accounts, categories: categories, targeted: Set(targets.map(\.categoryID)),
            payeeNames: Dictionary(try payees().map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }))
        // What has already gone into an IRA or HSA this calendar year, as far as transfers show it.
        let yearStart = today.prefix(4) + "-01-01"
        let contributed = transactions.filter { $0.transferPairID != nil && $0.amount > 0 && $0.date >= yearStart && $0.date <= today }
            .reduce(into: [String: Milliunits]()) { $0[$1.accountID, default: 0] += $1.amount }
        let incomes = try incomes(), open = accounts.filter { !$0.closed }, balances = try accountBalances(), terms = try cardTerms()
        func engine(through: String) -> ForecastEngine {
            ForecastEngine(settings: settings, today: today, through: through, yearThrough: date(after: 12), spending: spending,
                           incomes: incomes, accounts: open, balances: balances, terms: terms, contributed: contributed)
        }
        var run = engine(through: date(after: months))
        var forecast = run.run()
        // A horizon shorter than a year still answers "where will I be in a year".
        if months < 12 { var year = engine(through: date(after: 12)); forecast.year = year.run().year }
        return forecast
    }

    /// The saved plan against actual balances, at each plan date up to `asOf`; nil when no plan is saved.
    public func forecastDrift(asOf: String) throws -> ForecastDrift? {
        guard let baseline = try forecastBaseline() else { return nil }
        let names = Dictionary(try accounts().map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        var lines: [ForecastDrift.Line] = []
        try db.read { db in
            for line in baseline.accounts where names[line.accountID] != nil {
                var points: [ForecastDrift.Point] = []
                for p in line.points where p.date <= asOf {
                    let actual: Milliunits = try Int64.fetchOne(db, sql: "SELECT COALESCE(SUM(amount), 0) FROM transactions WHERE account_id = ? AND date <= ?",
                                                                arguments: [line.accountID, p.date]) ?? 0
                    points.append(.init(date: p.date, plan: p.balance, actual: actual, difference: actual - p.balance))
                }
                lines.append(.init(accountID: line.accountID, name: names[line.accountID] ?? line.name, points: points))
            }
        }
        return ForecastDrift(setOn: baseline.setOn, asOf: asOf, accounts: lines)
    }
}
