import Foundation

/// Runs the projection. A value type with the running balances; `run()` consumes it.
struct ForecastEngine {
    private struct Card { var id: String; var name: String; var owed: Milliunits; var apr: Int?; var minimum: Milliunits; var highInterest: Bool; var isEstimate: Bool }

    /// What one step has had put into it, to work out its pace.
    private struct Flow { var total: Milliunits = 0; var first: String?; var last: String? }

    /// Step numbers of the first goal; the eight standard steps come before it.
    private static let firstGoal = 8

    let s: ForecastSettings
    let today: String
    let through: String
    let yearThrough: String
    let spending: SpendingEstimate
    let incomes: [Income]
    private var monthlyCost: Milliunits { spending.monthly }
    private var cash: Milliunits
    private var cards: [Card]
    /// Tracking accounts and placeholders: balance by line id.
    private var tracked: [String: Milliunits]
    private var lines: [ForecastAccountLine]
    private let investmentLines: Set<String>
    private let emergencyID: String?
    private let depositID: String?
    /// Cash accounts other than the emergency and deposit ones keep today's balance.
    private let otherBalances: [String: Milliunits]
    private var otherCash: Milliunits { otherBalances.values.reduce(0, +) }
    private let iraLineID: String
    private var iraYear: Milliunits
    private var hsaYear: Milliunits
    /// Cash set aside for each goal that stays as cash.
    private var goalCash: [String: Milliunits] = [:]
    /// What was set aside for each today, once the steps ahead of it had taken theirs.
    private var startGoalCash: [String: Milliunits] = [:]
    private var doneOn: [Int: String] = [:]
    private var flows: [Int: Flow] = [:]
    /// The most each cash level has held, so a level only counts money it hasn't counted before.
    private var highWater: [Int: Milliunits] = [:]
    /// Spare cash after the last event, to say what each payday added.
    private var lastFund: Milliunits = 0
    private var warnings: [String] = []
    private var paychecks: [ForecastPaycheck] = []
    private var lastEventDay: Int
    private let paydays: [String]
    /// Paydays a little past the horizon too, so the last event still knows when the next pay comes.
    private let holdPaydays: [String]

    /// Today, before the plan moves anything.
    private var startSpare: Milliunits = 0
    private var startCash: Milliunits = 0
    private var startDebt: Milliunits = 0
    private var startHighInterest: Milliunits = 0
    private var startTracked: [String: Milliunits] = [:]
    private let startIRA: Milliunits
    private let startHSA: Milliunits
    private var doneToday: Set<Int> = []

    private var estimates: [String] {
        incomes.filter(\.isEstimate).map { "\($0.name): the pay is an estimate until a real pay stub replaces it." }
            + cards.filter { $0.isEstimate }.map { "\($0.name): the rate and minimum are a stand-in until the real ones are entered." }
    }

    private var starterTarget: Milliunits { max(s.starterFundFloor, Int64(s.starterFundMonths) * monthlyCost) }
    private var emergencyTarget: Milliunits { max(starterTarget, s.emergencyFundAmount ?? Int64(s.emergencyFundMonths) * monthlyCost) }

    init(settings: ForecastSettings, today: String, through: String, yearThrough: String, spending: SpendingEstimate, incomes: [Income], accounts: [Account],
         balances: [String: AccountBalance], terms: [CardTerms], contributed: [String: Milliunits]) {
        s = settings; self.today = today; self.through = through; self.yearThrough = yearThrough; self.spending = spending; self.incomes = incomes
        let balance = { (id: String) in balances[id]?.total ?? 0 }
        let cashKinds: Set<AccountKind> = [.checking, .savings, .cash]
        let cashAccounts = accounts.filter { $0.onBudget && cashKinds.contains($0.kind) }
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
        var investments = Set<String>()
        for a in accounts where !a.onBudget {
            tracked[a.id] = balance(a.id)
            if a.kind == .asset { investments.insert(a.id) }
            lines.append(ForecastAccountLine(accountID: a.id, name: a.name, role: "tracking", points: []))
        }
        func placeholder(_ id: String, _ name: String) {
            tracked[id] = 0
            investments.insert(id)
            lines.append(ForecastAccountLine(accountID: id, name: name, role: "placeholder", points: []))
        }
        for i in incomes {
            for (n, d) in i.deductions.enumerated() where d.accountID.flatMap({ tracked[$0] }) == nil {
                placeholder("forecast:deduction:\(i.id):\(n)", "\(d.name) (\(i.name))")
            }
        }
        let iraLineID = settings.iraAccountID.flatMap { tracked[$0] != nil ? $0 : nil } ?? "forecast:ira"
        self.iraLineID = iraLineID
        if tracked[iraLineID] == nil { placeholder(iraLineID, "IRA (no account chosen)") }
        self.tracked = tracked
        self.lines = lines
        investmentLines = investments
        startIRA = settings.iraAccountID.flatMap { contributed[$0] } ?? 0
        startHSA = settings.hsaAccountID.flatMap { contributed[$0] } ?? 0
        iraYear = startIRA; hsaYear = startHSA
        lastEventDay = MonthKey.dayNumber(today) ?? 0
        let beyond = MonthKey.date(dayNumber: (MonthKey.dayNumber(through) ?? 0) + 62)
        holdPaydays = Array(Set(incomes.flatMap { $0.payDates(from: today, through: beyond) }.filter { $0 > today })).sorted()
        paydays = holdPaydays.filter { $0 <= through }
    }

    mutating func run() -> Forecast {
        if incomes.isEmpty { warnings.append("No income is entered, so the forecast only spends.") }
        if monthlyCost == 0 { warnings.append("No spending history or targets give a monthly cost, so emergency fund sizes use the floor alone.") }
        for c in cards where c.owed > 0 {
            if c.apr == nil { warnings.append("\(c.name) has a balance but no APR or minimum payment yet; it counts as high-interest, with no interest charged.") }
            if let apr = c.apr, c.minimum > 0, c.minimum <= PayoffPlanner.interest(c.owed, apr: apr) { warnings.append("\(c.name): the minimum payment doesn't cover a month's interest.") }
        }

        startSpare = fund(on: today)
        startCash = cash
        startDebt = cards.reduce(0) { $0 + $1.owed }
        startHighInterest = cards.filter(\.highInterest).reduce(0) { $0 + $1.owed }
        startTracked = tracked
        lastFund = startSpare
        if startHighInterest == 0 { doneToday.insert(3) }
        if iraYear >= s.iraAnnualLimit { doneToday.insert(5) }
        if s.hsaAccountID != nil, hsaYear >= s.hsaAnnualLimit { doneToday.insert(6) }
        for (n, level) in levels(s.goals) where n < Self.firstGoal { highWater[n] = min(level.target, startSpare) }
        for (n, g) in s.goals.enumerated() where g.accountID.flatMap({ tracked[$0] }).map({ $0 >= g.amount }) == true { doneToday.insert(Self.firstGoal + n) }

        _ = allocate(on: today)
        startGoalCash = goalCash
        record(today)
        // Cash that stays put is done as soon as it is there; money that has to move isn't done until it has.
        let spare = fund(on: today)
        if spare >= starterTarget { doneToday.insert(1) }
        if spare >= emergencyTarget { doneToday.insert(4) }
        for (n, g) in s.goals.enumerated() where g.accountID == nil && goalCash[g.id, default: 0] >= g.amount { doneToday.insert(Self.firstGoal + n) }

        guard let todayMonth = MonthKey.containing(date: today), let lastMonth = MonthKey.containing(date: through) else { return finish() }
        let firsts = todayMonth.next.monthsThrough(lastMonth).map(\.firstDay).filter { $0 <= through }
        var shortWarned = false
        for date in Array(Set(firsts + paydays)).sorted() {
            spendLivingCosts(until: date)
            if date.hasSuffix("-01") { startMonth(date) }
            var checks = paydays.contains(date) ? payday(date) : []
            let moves = allocate(on: date)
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
            if cards[i].highInterest { flow(3, pay, date) }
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
                if d.kind == .hsa { hsaYear += d.amount + d.employerAmount; flow(6, d.amount + d.employerAmount, date) }
                moves.append(ForecastMove(step: nil, label: d.name, accountID: line, amount: d.amount + d.employerAmount))
            }
            checks.append(ForecastPaycheck(date: date, incomeID: i.id, incomeName: i.name, netPay: i.netPay, isEstimate: i.isEstimate, moves: moves))
        }
        return checks
    }

    // MARK: The steps

    /// The cash steps as levels of spare cash: where each starts and how big it is. Goals kept as cash stack above the full fund.
    private func levels(_ goals: [ForecastGoal]) -> [(Int, (base: Milliunits, target: Milliunits))] {
        var out: [(Int, (base: Milliunits, target: Milliunits))] = [(1, (0, starterTarget)), (4, (0, emergencyTarget))]
        var base = emergencyTarget
        for (n, g) in goals.enumerated() where g.accountID == nil {
            out.append((Self.firstGoal + n, (base, g.amount)))
            base += g.amount
        }
        return out
    }

    /// What cash keeps back: living costs until the next payday, card minimums due before then, and reserved cash.
    private func hold(on date: String) -> Milliunits {
        guard let day = MonthKey.dayNumber(date) else { return s.reservedCash }
        let next = holdPaydays.first { $0 > date }.flatMap(MonthKey.dayNumber) ?? day + 30
        let living = Money.divideRounded(monthlyCost * 12 * Int64(next - day), 365)
        let firstsBefore = (day + 1...max(day + 1, next)).filter { MonthKey.date(dayNumber: $0).hasSuffix("-01") }.count
        let minimums = cards.reduce(Milliunits(0)) { $0 + min($1.minimum, $1.owed) } * Int64(firstsBefore)
        return living + minimums + s.reservedCash
    }

    /// Spare cash not already set aside for a goal.
    private func fund(on date: String) -> Milliunits { max(0, cash - hold(on: date) - goalCash.values.reduce(0, +)) }

    /// A goal's set-aside cash goes back when the emergency fund needs it, the last goal first.
    private mutating func release(on date: String) {
        var excess = goalCash.values.reduce(0, +) - max(0, cash - hold(on: date) - emergencyTarget)
        for g in s.goals.reversed() where excess > 0 {
            let back = min(excess, goalCash[g.id, default: 0])
            goalCash[g.id, default: 0] -= back
            excess -= back
        }
    }

    /// Sends spare cash down the steps and returns what moved.
    private mutating func allocate(on date: String) -> [ForecastMove] {
        var moves: [ForecastMove] = []
        release(on: date)
        var spare = fund(on: date) - starterTarget
        if spare > 0 {
            for i in cards.indices.filter({ cards[$0].highInterest && cards[$0].owed > 0 }).sorted(by: { (cards[$0].apr ?? -1, cards[$1].name) > (cards[$1].apr ?? -1, cards[$0].name) }) {
                let pay = min(spare, cards[i].owed)
                guard pay > 0 else { break }
                cards[i].owed -= pay; cash -= pay; spare -= pay
                flow(3, pay, date)
                moves.append(ForecastMove(step: 3, label: "Pay down \(cards[i].name)", accountID: cards[i].id, amount: pay))
            }
        }
        spare -= emergencyTarget - starterTarget
        if spare > 0, s.iraAnnualLimit > iraYear {
            let give = min(spare, s.iraAnnualLimit - iraYear)
            move(give, to: iraLineID, step: 5, label: "IRA", date: date, into: &moves); iraYear += give; spare -= give
        }
        if spare > 0, let hsa = s.hsaAccountID, tracked[hsa] != nil, s.hsaAnnualLimit > hsaYear {
            let give = min(spare, s.hsaAnnualLimit - hsaYear)
            move(give, to: hsa, step: 6, label: "HSA", date: date, into: &moves); hsaYear += give; spare -= give
        }
        var free = max(0, fund(on: date) - emergencyTarget)
        for (n, g) in s.goals.enumerated() where free > 0 {
            if let account = g.accountID {
                let give = min(free, g.amount - (tracked[account] ?? 0))
                guard give > 0, tracked[account] != nil else { continue }
                move(give, to: account, step: Self.firstGoal + n, label: g.name, date: date, into: &moves); free -= give
            } else {
                let give = min(free, g.amount - goalCash[g.id, default: 0])
                guard give > 0 else { continue }
                goalCash[g.id, default: 0] += give; free -= give
                moves.append(ForecastMove(step: Self.firstGoal + n, label: "Set aside for \(g.name)", accountID: emergencyID, amount: give))
            }
        }
        let after = fund(on: date)
        if date != today, after > lastFund {
            let step = after <= starterTarget ? 1 : after <= emergencyTarget ? 4 : Self.firstGoal + s.goals.count
            moves.append(ForecastMove(step: step, label: after <= emergencyTarget ? "Emergency fund" : "Free for anything", accountID: emergencyID, amount: after - lastFund))
        }
        lastFund = after
        markDone(on: date)
        return moves
    }

    private mutating func move(_ amount: Milliunits, to line: String, step: Int, label: String, date: String, into moves: inout [ForecastMove]) {
        cash -= amount
        tracked[line, default: 0] += amount
        flow(step, amount, date)
        moves.append(ForecastMove(step: step, label: label, accountID: line, amount: amount))
    }

    private mutating func flow(_ step: Int, _ amount: Milliunits, _ date: String) {
        guard amount > 0 else { return }
        var f = flows[step, default: Flow()]
        f.total += amount
        f.first = f.first ?? date
        f.last = date
        flows[step] = f
    }

    private mutating func markDone(on date: String) {
        var done: [Int] = []
        let spare = fund(on: date)
        for (n, level) in levels(s.goals) {
            // The full fund and its starter share the pool from zero; a cash goal holds its own set-aside.
            let held = n >= Self.firstGoal ? goalCash[s.goals[n - Self.firstGoal].id, default: 0] : min(spare, level.target)
            if held > highWater[n, default: 0] { flow(n, held - highWater[n, default: 0], date); highWater[n] = held }
            if held >= level.target { done.append(n) }
        }
        if !cards.contains(where: { $0.highInterest && $0.owed > 0 }) { done.append(3) }
        if iraYear >= s.iraAnnualLimit { done.append(5) }
        if s.hsaAccountID != nil, hsaYear >= s.hsaAnnualLimit { done.append(6) }
        for (n, g) in s.goals.enumerated() where g.accountID.flatMap({ tracked[$0] }).map({ $0 >= g.amount }) == true { done.append(Self.firstGoal + n) }
        for n in done where doneOn[n] == nil { doneOn[n] = date }
    }

    // MARK: Output

    private mutating func record(_ date: String) {
        let pool = cash - otherCash
        let emergencyShare = emergencyID == depositID ? pool : min(max(0, pool), fund(on: date) + goalCash.values.reduce(0, +))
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

    // MARK: Steps and summary

    private struct Draft {
        var number: Int
        var title: String
        var goal: String
        var detail: String
        var why: String
        /// Nil skips the step.
        var done: Bool?
        var saved: Milliunits?
        var needed: Milliunits?
        var atPayroll = false
        var goalID: String?
        var due: String?
    }

    private func drafts() -> [Draft] {
        let retirement = incomes.flatMap { i in i.deductions.filter { $0.kind == .retirement }.map { (i, $0) } }
        let deferred = retirement.reduce(Milliunits(0)) { $0 + $1.1.amount * Int64($1.0.cadence.paychecksPerYear) }
        let matched = retirement.filter { $0.1.fullMatchAmount != nil }
        let shortOfMatch = matched.filter { $0.1.amount < $0.1.fullMatchAmount! }
        let fmt = Money.format
        let source = spending.basis == .history ? "from what you spend" : "from your targets"

        var out = [
            Draft(number: 0, title: "Budget and essentials", goal: "Income entered and a monthly cost",
                  detail: incomes.isEmpty || monthlyCost == 0 ? "Enter \(incomes.isEmpty ? "your income" : "targets for your spending") first." : "Living costs are \(fmt(monthlyCost)) a month, \(source).",
                  why: "The plan needs your pay and costs before it can split anything.", done: !incomes.isEmpty && monthlyCost > 0),
            Draft(number: 1, title: "Starter emergency fund", goal: "\(fmt(starterTarget)) of spare cash",
                  detail: "Spare cash is what is left after costs until payday\(s.reservedCash > 0 ? " and \(fmt(s.reservedCash)) set aside" : "").",
                  why: "A small cushion first, so a surprise bill doesn't land on a card.", done: doneToday.contains(1),
                  saved: min(startSpare, starterTarget), needed: starterTarget),
            Draft(number: 2, title: "Get the whole employer match", goal: "Contribute at least what earns the full match",
                  detail: matched.isEmpty ? "No employer match is entered. If your employer matches, add the match to the retirement deduction."
                      : shortOfMatch.isEmpty ? "Your contributions earn the whole match."
                      : shortOfMatch.map { "Raise \($0.1.name) from \(fmt($0.1.amount)) to \(fmt($0.1.fullMatchAmount!)) a paycheck." }.joined(separator: " "),
                  why: "The employer's money is the best return there is, so it comes before paying anything off.",
                  done: matched.isEmpty ? nil : shortOfMatch.isEmpty,
                  saved: matched.isEmpty ? nil : matched.reduce(0) { $0 + min($1.1.amount, $1.1.fullMatchAmount!) },
                  needed: matched.isEmpty ? nil : matched.reduce(0) { $0 + $1.1.fullMatchAmount! }, atPayroll: true),
            Draft(number: 3, title: "Pay off high-interest debt", goal: "Every card at \(Money.percent(s.highInterestAPRBasisPoints)) APR or more paid off, highest rate first",
                  detail: startHighInterest > 0 ? "Minimums are paid on every card; spare money goes to the highest rate." : "No card balance at or above the cutoff.",
                  why: "Costly debt grows faster than savings, so it goes before saving more.", done: doneToday.contains(3),
                  saved: startHighInterest > 0 ? 0 : nil, needed: startHighInterest > 0 ? startHighInterest : nil),
            Draft(number: 4, title: "Full emergency fund", goal: s.emergencyFundAmount == nil ? "\(fmt(emergencyTarget)) (\(s.emergencyFundMonths) months of costs)" : "\(fmt(emergencyTarget)), your amount",
                  detail: "Kept as cash in your emergency account.", why: "Enough cash to get through months without pay.", done: doneToday.contains(4),
                  saved: min(startSpare, emergencyTarget), needed: emergencyTarget),
            Draft(number: 5, title: "IRA", goal: "\(fmt(s.iraAnnualLimit)) this year",
                  detail: "Counts transfers into your IRA account since 1 January, then what the plan adds.",
                  why: "Tax-advantaged retirement saving you control, before adding more at work.", done: doneToday.contains(5),
                  saved: min(startIRA, s.iraAnnualLimit), needed: s.iraAnnualLimit),
            Draft(number: 6, title: "HSA", goal: "\(fmt(s.hsaAnnualLimit)) this year, payroll and employer included",
                  detail: s.hsaAccountID != nil ? "Payroll HSA deductions count toward the limit." : "Skipped: choose an HSA account if your health plan is HSA-eligible.",
                  why: "Tax-free medical savings, only with a high-deductible health plan.", done: s.hsaAccountID != nil ? doneToday.contains(6) : nil,
                  saved: s.hsaAccountID != nil ? min(startHSA, s.hsaAnnualLimit) : nil, needed: s.hsaAccountID != nil ? s.hsaAnnualLimit : nil),
            Draft(number: 7, title: "Employer plan to the limit", goal: "\(fmt(s.retirementPlanAnnualLimit)) a year from your pay",
                  detail: retirement.isEmpty ? "No retirement deduction is entered." : deferred >= s.retirementPlanAnnualLimit ? "Payroll reaches the limit."
                      : "Payroll puts in \(fmt(deferred)) a year. Once the steps above are done, raise it toward the limit.\(rateAdvice(retirement))",
                  why: "The rest of the year's tax-advantaged room at work.",
                  done: retirement.isEmpty ? (incomes.isEmpty ? nil : false) : deferred >= s.retirementPlanAnnualLimit,
                  saved: retirement.isEmpty ? nil : min(deferred, s.retirementPlanAnnualLimit), needed: retirement.isEmpty ? nil : s.retirementPlanAnnualLimit, atPayroll: true),
        ]
        for (n, g) in s.goals.enumerated() {
            let number = Self.firstGoal + n
            let saved = g.accountID.map { min(g.amount, max(0, startTracked[$0] ?? 0)) } ?? startGoalCash[g.id, default: 0]
            out.append(Draft(number: number, title: g.name, goal: "\(fmt(g.amount))\(g.accountID == nil ? " set aside in cash" : "")",
                             detail: "", why: "Your goal: after the standard steps, in the order you give them.", done: doneToday.contains(number),
                             saved: saved, needed: g.amount, goalID: g.id, due: g.due))
        }
        out.append(Draft(number: Self.firstGoal + s.goals.count, title: s.goals.isEmpty ? "Other goals" : "Everything else", goal: "Everything after the steps above",
                         detail: "What is left stays as cash, free for anything.", why: "Nothing is left waiting: add a goal to give it a job.", done: false))
        return out
    }

    /// What reaching the savings-rate target would take out of each paycheck, with the employer's share counted.
    private func rateAdvice(_ retirement: [(Income, PayDeduction)]) -> String {
        guard let (income, deduction) = retirement.first, let gross = income.grossPay else { return "" }
        let want = Money.divideRounded(gross * Int64(s.retirementSavingsRateBasisPoints), 10000) - deduction.employerAmount
        guard want > deduction.amount else { return " You are at or above your \(Money.percent(s.retirementSavingsRateBasisPoints)) target." }
        return " For your \(Money.percent(s.retirementSavingsRateBasisPoints)) target, put in \(Money.format(want)) a paycheck."
    }

    /// Money a month while a step is being filled: what went in, over the calendar months from its first payment to its last.
    private func pace(_ step: Int) -> Milliunits? {
        if step == 7 {
            let deferred = incomes.reduce(Milliunits(0)) { total, i in
                total + i.deductions.filter { $0.kind == .retirement }.reduce(0) { $0 + $1.amount } * Int64(i.cadence.paychecksPerYear)
            }
            return deferred > 0 ? Money.divideRounded(deferred, 12) : nil
        }
        guard let f = flows[step], let first = f.first, let last = f.last, let a = MonthKey.containing(date: first), let b = MonthKey.containing(date: last) else { return nil }
        return Money.divideRounded(f.total, Int64(a.monthsThrough(b).count))
    }

    private func year(_ steps: [ForecastStep]) -> ForecastYear {
        let within = steps.filter { $0.status != .done && $0.status != .skipped && ($0.completesOn.map { $0 <= yearThrough } ?? false) }.map(\.number)
        let current = steps.dropLast().first { $0.number > 0 && !$0.atPayroll && $0.status != .done && $0.status != .skipped && !within.contains($0.number) }?.number
        func then(_ ids: (ForecastAccountLine) -> Bool) -> Milliunits {
            lines.filter(ids).reduce(0) { total, line in total + (line.points.last { $0.date <= yearThrough }?.balance ?? 0) }
        }
        let groups = [
            ForecastYear.Group(name: "Cash", now: startCash, then: then { $0.role == "cash" }),
            ForecastYear.Group(name: "Card debt", now: startDebt, then: -then { $0.role == "card" }),
            ForecastYear.Group(name: "Retirement and savings accounts", now: investmentLines.reduce(0) { $0 + (startTracked[$1] ?? 0) },
                               then: then { investmentLines.contains($0.accountID) }),
        ]
        return ForecastYear(through: yearThrough, finished: within, current: current, groups: groups.filter { $0.now != 0 || $0.then != 0 })
    }

    private func finish() -> Forecast {
        let retirement = incomes.flatMap { i in i.deductions.filter { $0.kind == .retirement }.map { (i, $0) } }
        let gross = incomes.reduce(Milliunits(0)) { $0 + ($1.grossPay ?? 0) * Int64($1.cadence.paychecksPerYear) }
        let saved = retirement.reduce(Milliunits(0)) { $0 + ($1.1.amount + $1.1.employerAmount) * Int64($1.0.cadence.paychecksPerYear) }
        let rate = incomes.allSatisfy { $0.grossPay != nil } && gross > 0 ? Int(Money.divideRounded(saved * 10000, gross)) : nil

        var current: Int?
        let steps = drafts().map { d -> ForecastStep in
            let status: ForecastStepStatus
            switch d.done {
            case nil: status = .skipped
            case true?: status = .done
            case false?: status = current == nil ? .current : .upcoming
            }
            if status == .current { current = d.number }
            let starts = flows[d.number]?.first.flatMap { $0 > today ? $0 : nil }
            return ForecastStep(number: d.number, title: d.title, status: status, goal: d.goal, detail: d.detail,
                                completesOn: status == .done || status == .skipped ? nil : doneOn[d.number], atPayroll: d.atPayroll, why: d.why,
                                saved: status == .done ? d.needed : d.saved, needed: d.needed, monthlyPace: status == .done || status == .skipped || doneOn[d.number] == today ? nil : pace(d.number),
                                startsOn: status == .done ? nil : starts, goalID: d.goalID, due: d.due)
        }
        return Forecast(from: today, through: through, monthlyCost: monthlyCost, spending: spending, year: year(steps), currentStep: current, steps: steps, accounts: lines,
                        paychecks: paychecks, savingsRateBasisPoints: rate, savingsRateTargetBasisPoints: s.retirementSavingsRateBasisPoints, warnings: warnings,
                        estimates: estimates, settings: s, suggestions: ForecastSuggestion.all, disclaimer: Forecast.disclaimer)
    }
}
