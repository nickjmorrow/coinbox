import Foundation
import GRDB

/// The thresholds the forecast's steps use. Each default is the published value docs/forecast-rules.md cites.
public struct ForecastSettings: Codable, Sendable, Equatable {
    public var starterFundFloor: Milliunits = 1_000_000
    public var starterFundMonths: Int = 1
    public var highInterestAPRBasisPoints: Int = 1000
    public var emergencyFundMonths: Int = 3
    public var iraAnnualLimit: Milliunits = 7_500_000
    public var hsaAnnualLimit: Milliunits = 4_500_000
    public var retirementPlanAnnualLimit: Milliunits = 25_500_000
    public var retirementSavingsRateBasisPoints: Int = 1500
    /// Cash set aside for something already known (a tax bill), never counted as spare.
    public var reservedCash: Milliunits = 0
    /// Where the emergency fund is shown; nil means the first savings account.
    public var emergencyAccountID: String?
    /// Where IRA contributions go; nil shows them in a placeholder line.
    public var iraAccountID: String?
    /// The HSA; step 6 is skipped while it is nil, because only a high-deductible health plan can have one.
    public var hsaAccountID: String?

    public init() {}

    /// Lenient: every field is optional and falls back to its default.
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init()
        starterFundFloor = try c.decodeIfPresent(Milliunits.self, forKey: .starterFundFloor) ?? starterFundFloor
        starterFundMonths = try c.decodeIfPresent(Int.self, forKey: .starterFundMonths) ?? starterFundMonths
        highInterestAPRBasisPoints = try c.decodeIfPresent(Int.self, forKey: .highInterestAPRBasisPoints) ?? highInterestAPRBasisPoints
        emergencyFundMonths = try c.decodeIfPresent(Int.self, forKey: .emergencyFundMonths) ?? emergencyFundMonths
        iraAnnualLimit = try c.decodeIfPresent(Milliunits.self, forKey: .iraAnnualLimit) ?? iraAnnualLimit
        hsaAnnualLimit = try c.decodeIfPresent(Milliunits.self, forKey: .hsaAnnualLimit) ?? hsaAnnualLimit
        retirementPlanAnnualLimit = try c.decodeIfPresent(Milliunits.self, forKey: .retirementPlanAnnualLimit) ?? retirementPlanAnnualLimit
        retirementSavingsRateBasisPoints = try c.decodeIfPresent(Int.self, forKey: .retirementSavingsRateBasisPoints) ?? retirementSavingsRateBasisPoints
        reservedCash = try c.decodeIfPresent(Milliunits.self, forKey: .reservedCash) ?? reservedCash
        emergencyAccountID = try c.decodeIfPresent(String.self, forKey: .emergencyAccountID)
        iraAccountID = try c.decodeIfPresent(String.self, forKey: .iraAccountID)
        hsaAccountID = try c.decodeIfPresent(String.self, forKey: .hsaAccountID)
    }
}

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
    /// Living costs a month: the monthly need of every target, without card payments and card interest.
    public var monthlyCost: Milliunits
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
        for id in [s.emergencyAccountID, s.iraAccountID, s.hsaAccountID].compactMap({ $0 }) where try account(id, db) == nil { throw CoinboxError.notFound("account \(id)") }
    }
}

extension Coinbox {
    public func forecastSettings() throws -> ForecastSettings { try db.read { try Store.forecastValue("settings", $0) } ?? ForecastSettings() }
    public func forecastBaseline() throws -> ForecastBaseline? { try db.read { try Store.forecastValue("baseline", $0) } }

    /// Every account projected paycheck by paycheck from `today` for `months` months, under the steps in docs/forecast-rules.md.
    public func forecast(from today: String, months: Int = 12) throws -> Forecast {
        guard MonthKey.isValidDate(today), let month = MonthKey.containing(date: today) else { throw CoinboxError.invalid("the start date must look like 2026-01-31") }
        guard (1...600).contains(months) else { throw CoinboxError.invalid("the horizon is 1 to 600 months") }
        let end = month.adding(months: months)
        let through = end.string + String(format: "-%02d", min(Int(today.suffix(2)) ?? 1, end.dayCount))
        let hiddenGroups = Set(try categoryGroups().filter(\.hidden).map(\.id))
        let living = Set(try categories().filter { $0.kind == .normal && !$0.hidden && !hiddenGroups.contains($0.groupID) }.map(\.id))
        let livingTargets = try targets().filter { living.contains($0.categoryID) }
        var engine = ForecastEngine(settings: try forecastSettings(), today: today, through: through, monthlyCost: TargetMath.costToBeMe(livingTargets, asOf: month),
                                    incomes: try incomes(), accounts: try accounts().filter { !$0.closed }, balances: try accountBalances(), terms: try cardTerms())
        return engine.run()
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

/// Runs the projection. A value type with the running balances; `run()` consumes it.
struct ForecastEngine {
    private struct Card { var id: String; var name: String; var owed: Milliunits; var apr: Int?; var minimum: Milliunits; var highInterest: Bool; var isEstimate: Bool }
    private struct Allocation { var moves: [ForecastMove] = []; var fundBefore: Milliunits = 0 }

    let s: ForecastSettings
    let today: String
    let through: String
    let monthlyCost: Milliunits
    let incomes: [Income]
    private var cash: Milliunits
    private var cards: [Card]
    /// Tracking accounts and placeholders: balance by line id.
    private var tracked: [String: Milliunits]
    private var lines: [ForecastAccountLine]
    private let cashAccounts: [Account]
    private let emergencyID: String?
    private let depositID: String?
    /// Cash accounts other than the emergency and deposit ones keep today's balance.
    private let otherBalances: [String: Milliunits]
    private var otherCash: Milliunits { otherBalances.values.reduce(0, +) }
    private let iraLineID: String
    private var iraYear: Milliunits = 0
    private var hsaYear: Milliunits = 0
    private var doneOn: [Int: String] = [:]
    private var doneToday: Set<Int> = []
    private var warnings: [String] = []
    private var hadHighInterestDebt = false
    private var paychecks: [ForecastPaycheck] = []
    private var lastEventDay: Int
    private let paydays: [String]
    /// Paydays a little past the horizon too, so the last event still knows when the next pay comes.
    private let holdPaydays: [String]

    private var estimates: [String] {
        incomes.filter(\.isEstimate).map { "\($0.name): the pay is an estimate until a real pay stub replaces it." }
            + cards.filter { $0.isEstimate }.map { "\($0.name): the rate and minimum are a stand-in until the real ones are entered." }
    }

    private var starterTarget: Milliunits { max(s.starterFundFloor, Int64(s.starterFundMonths) * monthlyCost) }
    private var emergencyTarget: Milliunits { max(starterTarget, Int64(s.emergencyFundMonths) * monthlyCost) }

    init(settings: ForecastSettings, today: String, through: String, monthlyCost: Milliunits, incomes: [Income], accounts: [Account], balances: [String: AccountBalance], terms: [CardTerms]) {
        s = settings; self.today = today; self.through = through; self.monthlyCost = monthlyCost; self.incomes = incomes
        let balance = { (id: String) in balances[id]?.total ?? 0 }
        let cashKinds: Set<AccountKind> = [.checking, .savings, .cash]
        let cashAccounts = accounts.filter { $0.onBudget && cashKinds.contains($0.kind) }
        self.cashAccounts = cashAccounts
        cash = cashAccounts.reduce(0) { $0 + balance($1.id) }
        let emergency = settings.emergencyAccountID.flatMap { id in cashAccounts.first { $0.id == id } } ?? cashAccounts.first { $0.kind == .savings }
        let deposit = incomes.lazy.compactMap(\.depositAccountID).compactMap { id in cashAccounts.first { $0.id == id } }.first ?? cashAccounts.first { $0.kind == .checking }
        let emergencyID = (emergency ?? deposit)?.id, depositID = (deposit ?? emergency)?.id
        self.emergencyID = emergencyID; self.depositID = depositID
        otherBalances = Dictionary(cashAccounts.filter { $0.id != emergencyID && $0.id != depositID }.map { ($0.id, balance($0.id)) }, uniquingKeysWith: { a, _ in a })

        let termsByID = Dictionary(terms.map { ($0.accountID, $0) }, uniquingKeysWith: { a, _ in a })
        let cards = accounts.filter { $0.onBudget && $0.kind == .creditCard }.map { a in
            let t = termsByID[a.id]
            return Card(id: a.id, name: a.name, owed: max(0, -balance(a.id)), apr: t?.aprBasisPoints, minimum: t?.minimumPayment ?? 0,
                        highInterest: t.map { $0.aprBasisPoints >= settings.highInterestAPRBasisPoints } ?? true, isEstimate: t?.isEstimate ?? false)
        }
        self.cards = cards
        var tracked: [String: Milliunits] = [:]
        var lines = cashAccounts.filter { [emergencyID, depositID].contains($0.id) || balance($0.id) != 0 }.map { ForecastAccountLine(accountID: $0.id, name: $0.name, role: "cash", points: []) }
        lines += cards.map { ForecastAccountLine(accountID: $0.id, name: $0.name, role: "card", points: []) }
        for a in accounts where !a.onBudget {
            tracked[a.id] = balance(a.id)
            lines.append(ForecastAccountLine(accountID: a.id, name: a.name, role: "tracking", points: []))
        }
        for i in incomes {
            for (n, d) in i.deductions.enumerated() where d.accountID.flatMap({ tracked[$0] }) == nil {
                let id = "forecast:deduction:\(i.id):\(n)"
                tracked[id] = 0
                lines.append(ForecastAccountLine(accountID: id, name: "\(d.name) (\(i.name))", role: "placeholder", points: []))
            }
        }
        let iraLineID = settings.iraAccountID.flatMap { tracked[$0] != nil ? $0 : nil } ?? "forecast:ira"
        self.iraLineID = iraLineID
        if tracked[iraLineID] == nil {
            tracked[iraLineID] = 0
            lines.append(ForecastAccountLine(accountID: iraLineID, name: "IRA (no account chosen)", role: "placeholder", points: []))
        }
        self.tracked = tracked
        self.lines = lines
        lastEventDay = MonthKey.dayNumber(today) ?? 0
        let beyond = MonthKey.date(dayNumber: (MonthKey.dayNumber(through) ?? 0) + 62)
        holdPaydays = Array(Set(incomes.flatMap { $0.payDates(from: today, through: beyond) }.filter { $0 > today })).sorted()
        paydays = holdPaydays.filter { $0 <= through }
    }

    mutating func run() -> Forecast {
        hadHighInterestDebt = cards.contains { $0.highInterest && $0.owed > 0 }
        if incomes.isEmpty { warnings.append("No income is entered, so the forecast only spends.") }
        if monthlyCost == 0 { warnings.append("No targets give a monthly cost, so emergency fund sizes use the floor alone.") }
        for c in cards where c.owed > 0 {
            if c.apr == nil { warnings.append("\(c.name) has a balance but no APR or minimum payment yet; it counts as high-interest, with no interest charged.") }
            if let apr = c.apr, c.minimum > 0, c.minimum <= PayoffPlanner.interest(c.owed, apr: apr) { warnings.append("\(c.name): the minimum payment doesn't cover a month's interest.") }
        }

        _ = allocate(on: today)
        record(today)
        doneToday = Set(doneOn.keys)

        guard let todayMonth = MonthKey.containing(date: today), let lastMonth = MonthKey.containing(date: through) else { return finish() }
        let firsts = todayMonth.next.monthsThrough(lastMonth).map(\.firstDay).filter { $0 <= through }
        var shortWarned = false
        for date in Array(Set(firsts + paydays)).sorted() {
            spendLivingCosts(until: date)
            if date.hasSuffix("-01") { startMonth(date) }
            var checks = paydays.contains(date) ? payday(date) : []
            let moves = allocate(on: date).moves
            if !checks.isEmpty { checks[0].moves += moves }
            paychecks += checks
            if cash < 0, !shortWarned { warnings.append("Cash falls below zero on \(date): costs are more than pay."); shortWarned = true }
            record(date)
        }
        return finish()
    }

    // MARK: Events

    private mutating func spendLivingCosts(until date: String) {
        guard let day = MonthKey.dayNumber(date) else { return }
        cash -= Money.divideRounded(monthlyCost * 12 * Int64(day - lastEventDay), 365)
        lastEventDay = day
    }

    private mutating func startMonth(_ date: String) {
        if date.hasSuffix("-01-01") { iraYear = 0; hsaYear = 0 }
        for i in cards.indices where cards[i].owed > 0 {
            if let apr = cards[i].apr { cards[i].owed += PayoffPlanner.interest(cards[i].owed, apr: apr) }
            let pay = min(cards[i].minimum, cards[i].owed)
            cards[i].owed -= pay
            cash -= pay
        }
    }

    private mutating func payday(_ date: String) -> [ForecastPaycheck] {
        let paid = incomes.filter { $0.payDates(from: date, through: date) == [date] }
        var checks: [ForecastPaycheck] = []
        for i in paid {
            cash += i.netPay
            var moves: [ForecastMove] = []
            for (n, d) in i.deductions.enumerated() {
                let line = d.accountID.flatMap { tracked[$0] != nil ? $0 : nil } ?? "forecast:deduction:\(i.id):\(n)"
                tracked[line, default: 0] += d.amount + d.employerAmount
                if d.kind == .hsa { hsaYear += d.amount + d.employerAmount }
                moves.append(ForecastMove(step: nil, label: d.name, accountID: line, amount: d.amount + d.employerAmount))
            }
            checks.append(ForecastPaycheck(date: date, incomeID: i.id, incomeName: i.name, netPay: i.netPay, isEstimate: i.isEstimate, moves: moves))
        }
        return checks
    }

    // MARK: The steps

    /// What cash keeps back: living costs until the next payday, card minimums due before then, and reserved cash.
    private func hold(on date: String) -> Milliunits {
        guard let day = MonthKey.dayNumber(date) else { return s.reservedCash }
        let next = holdPaydays.first { $0 > date }.flatMap(MonthKey.dayNumber) ?? day + 30
        let living = Money.divideRounded(monthlyCost * 12 * Int64(next - day), 365)
        let firstsBefore = (day + 1...max(day + 1, next)).filter { MonthKey.date(dayNumber: $0).hasSuffix("-01") }.count
        let minimums = cards.reduce(Milliunits(0)) { $0 + min($1.minimum, $1.owed) } * Int64(firstsBefore)
        return living + minimums + s.reservedCash
    }

    private func fund(on date: String) -> Milliunits { max(0, cash - hold(on: date)) }

    /// Sends spare cash down the steps and returns what moved.
    private mutating func allocate(on date: String) -> Allocation {
        var out = Allocation(fundBefore: fund(on: date))
        var spare = out.fundBefore - starterTarget
        if spare > 0 {
            for i in cards.indices.filter({ cards[$0].highInterest && cards[$0].owed > 0 }).sorted(by: { (cards[$0].apr ?? -1, cards[$1].name) > (cards[$1].apr ?? -1, cards[$0].name) }) {
                let pay = min(spare, cards[i].owed)
                guard pay > 0 else { break }
                cards[i].owed -= pay; cash -= pay; spare -= pay
                out.moves.append(ForecastMove(step: 3, label: "Pay down \(cards[i].name)", accountID: cards[i].id, amount: pay))
            }
        }
        spare -= emergencyTarget - starterTarget
        if spare > 0, s.iraAnnualLimit > iraYear {
            let give = min(spare, s.iraAnnualLimit - iraYear)
            move(give, to: iraLineID, step: 5, label: "IRA", into: &out); iraYear += give; spare -= give
        }
        if spare > 0, let hsa = s.hsaAccountID, tracked[hsa] != nil, s.hsaAnnualLimit > hsaYear {
            let give = min(spare, s.hsaAnnualLimit - hsaYear)
            move(give, to: hsa, step: 6, label: "HSA", into: &out); hsaYear += give
        }
        let fundAfter = fund(on: date)
        if date != today, fundAfter > out.fundBefore {
            out.moves.append(ForecastMove(step: fundAfter <= starterTarget ? 1 : fundAfter <= emergencyTarget ? 4 : 8,
                                          label: fundAfter <= emergencyTarget ? "Emergency fund" : "Free for your goals", accountID: emergencyID, amount: fundAfter - out.fundBefore))
        }
        markDone(on: date)
        return out
    }

    private mutating func move(_ amount: Milliunits, to line: String, step: Int, label: String, into out: inout Allocation) {
        cash -= amount
        tracked[line, default: 0] += amount
        out.moves.append(ForecastMove(step: step, label: label, accountID: line, amount: amount))
    }

    private mutating func markDone(on date: String) {
        let fund = fund(on: date)
        var done: [Int] = []
        if fund >= starterTarget { done.append(1) }
        if !cards.contains(where: { $0.highInterest && $0.owed > 0 }) { done.append(3) }
        if fund >= emergencyTarget { done.append(4) }
        if iraYear >= s.iraAnnualLimit { done.append(5) }
        if s.hsaAccountID != nil, hsaYear >= s.hsaAnnualLimit { done.append(6) }
        for n in done where doneOn[n] == nil { doneOn[n] = date }
    }

    // MARK: Output

    private mutating func record(_ date: String) {
        let pool = cash - otherCash
        let emergencyShare = emergencyID == depositID ? pool : min(max(0, pool), fund(on: date))
        for i in lines.indices {
            let id = lines[i].accountID
            let balance: Milliunits
            switch lines[i].role {
            case "cash": balance = id == emergencyID ? emergencyShare : id == depositID ? pool - emergencyShare : otherBalances[id] ?? 0
            case "card": balance = -(cards.first { $0.id == id }?.owed ?? 0)
            default: balance = tracked[id] ?? 0
            }
            lines[i].points.append(ForecastPoint(date: date, balance: balance))
        }
    }

    private func finish() -> Forecast {
        let retirement = incomes.flatMap { i in i.deductions.filter { $0.kind == .retirement }.map { (i, $0) } }
        let gross = incomes.reduce(Milliunits(0)) { $0 + ($1.grossPay ?? 0) * Int64($1.cadence.paychecksPerYear) }
        let saved = retirement.reduce(Milliunits(0)) { $0 + ($1.1.amount + $1.1.employerAmount) * Int64($1.0.cadence.paychecksPerYear) }
        let deferred = retirement.reduce(Milliunits(0)) { $0 + $1.1.amount * Int64($1.0.cadence.paychecksPerYear) }
        let rate = incomes.allSatisfy { $0.grossPay != nil } && gross > 0 ? Int(Money.divideRounded(saved * 10000, gross)) : nil

        let matched = retirement.filter { $0.1.fullMatchAmount != nil }
        let shortOfMatch = matched.filter { $0.1.amount < $0.1.fullMatchAmount! }
        let hsaChosen = s.hsaAccountID != nil
        let fmt = Money.format

        var steps: [(Int, String, String, String, Bool?)] = [   // number, title, goal, detail, done (nil = skipped)
            (0, "Budget and essentials", "Income entered and targets that give a monthly cost",
             incomes.isEmpty || monthlyCost == 0 ? "Enter \(incomes.isEmpty ? "your income" : "targets for your spending") first." : "Living costs are \(fmt(monthlyCost)) a month.",
             !incomes.isEmpty && monthlyCost > 0),
            (1, "Starter emergency fund", "\(fmt(starterTarget)) of spare cash", "Spare cash is what is left after costs until payday\(s.reservedCash > 0 ? " and \(fmt(s.reservedCash)) set aside" : "").", doneToday.contains(1)),
            (2, "Get the whole employer match", "Contribute at least what earns the full match",
             matched.isEmpty ? "No employer match is entered. If your employer matches, add the match to the retirement deduction."
                 : shortOfMatch.isEmpty ? "Your contributions earn the whole match."
                 : shortOfMatch.map { "Raise \($0.1.name) from \(fmt($0.1.amount)) to \(fmt($0.1.fullMatchAmount!)) a paycheck." }.joined(separator: " "),
             matched.isEmpty ? nil : shortOfMatch.isEmpty),
            (3, "Pay off high-interest debt", "Every card at \(Money.percent(s.highInterestAPRBasisPoints)) APR or more paid off, highest rate first",
             hadHighInterestDebt ? "Minimums are paid on every card; spare money goes to the highest rate." : "No card balance at or above the cutoff.", doneToday.contains(3)),
            (4, "Full emergency fund", "\(fmt(emergencyTarget)) (\(s.emergencyFundMonths) months of costs)", "Kept as cash in your emergency account.", doneToday.contains(4)),
            (5, "IRA", "\(fmt(s.iraAnnualLimit)) this year", "Counts what the forecast puts in from today; contributions made earlier this year aren't known.", doneToday.contains(5)),
            (6, "HSA", "\(fmt(s.hsaAnnualLimit)) this year, payroll and employer included",
             hsaChosen ? "Payroll HSA deductions count toward the limit." : "Skipped: choose an HSA account if your health plan is HSA-eligible.", hsaChosen ? doneToday.contains(6) : nil),
            (7, "Employer plan to the limit", "\(fmt(s.retirementPlanAnnualLimit)) a year from your pay",
             retirement.isEmpty ? "No retirement deduction is entered." : deferred >= s.retirementPlanAnnualLimit ? "Payroll reaches the limit."
                 : "Payroll puts in \(fmt(deferred)) a year. Once the steps above are done, raise it toward the limit.",
             retirement.isEmpty ? false : deferred >= s.retirementPlanAnnualLimit),
            (8, "Other goals", "Everything after the steps above", "What is left stays as cash, free for your goals.", false),
        ]
        if retirement.isEmpty && incomes.isEmpty { steps[7].4 = nil }

        var current: Int?
        let out = steps.map { n, title, goal, detail, done -> ForecastStep in
            let status: ForecastStepStatus
            switch done {
            case nil: status = .skipped
            case true?: status = .done
            case false?: status = current == nil ? .current : .upcoming
            }
            if status == .current { current = n }
            return ForecastStep(number: n, title: title, status: status, goal: goal, detail: detail, completesOn: status == .done ? nil : doneOn[n], atPayroll: n == 2 || n == 7)
        }
        return Forecast(from: today, through: through, monthlyCost: monthlyCost, currentStep: current, steps: out, accounts: lines, paychecks: paychecks,
                        savingsRateBasisPoints: rate, savingsRateTargetBasisPoints: s.retirementSavingsRateBasisPoints, warnings: warnings, estimates: estimates, settings: s, disclaimer: Forecast.disclaimer)
    }
}
