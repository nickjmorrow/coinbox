import Foundation
import Testing
@testable import CoinboxCore

/// Invented households for the money plan: history-based costs, progress and pace, the year summary, your own goals and each setting.
@Suite struct SpendingEstimateTests {
    /// Six months (Jul–Dec 2026) of $1,000 rent and $400 of groceries, with a $1,400-a-month target on rent alone.
    private func household() throws -> Fixture {
        let f = try Fixture()
        try f.account("chk"); try f.account("sav", .savings)
        try f.category("rent"); try f.category("food")
        try f.c.perform([.putTarget(Target(categoryID: "rent", cadence: .monthly(day: 1), amount: usd(1000)))], author: .mac)
        try f.tx("chk", "2026-07-01", 30000, Category.readyToAssignID)
        for m in ["07", "08", "09", "10", "11", "12"] {
            try f.tx("chk", "2026-\(m)-02", -1000, "rent")
            try f.tx("chk", "2026-\(m)-10", -400, "food")
        }
        return f
    }

    private func spending(_ f: Fixture) throws -> SpendingEstimate { try f.c.forecast(from: "2027-01-05", months: 1).spending }

    @Test func historyIsTheDefaultOnceThereIsEnough() throws {
        let s = try spending(household())
        #expect(s.basis == .history && s.choice == .automatic)
        #expect(s.monthlyFromHistory == usd(1400) && s.monthlyFromTargets == usd(1000) && s.monthly == usd(1400))
        #expect(s.months == ["2026-07", "2026-08", "2026-09", "2026-10", "2026-11", "2026-12"])
    }

    @Test func aOneOffLargePurchaseIsLeftOutAndNamed() throws {
        let f = try household()
        try f.tx("chk", "2026-09-20", -3000, "food")
        let s = try spending(f)
        #expect(s.monthlyFromHistory == usd(1400))
        #expect(s.oneOffs.map(\.amount) == [usd(3000)])
    }

    @Test func aLargeBillWithATargetStaysIn() throws {
        let f = try household()
        try f.category("insurance")
        try f.c.perform([.putTarget(Target(categoryID: "insurance", cadence: .yearly(month: 3, day: 1), amount: usd(1200)))], author: .mac)
        try f.tx("chk", "2026-09-20", -1200, "insurance")
        let s = try spending(f)
        #expect(s.oneOffs.isEmpty && s.monthlyFromHistory == usd(1600))   // 1400 + 1200 / 6
    }

    @Test func aMonthWithNoDataIsNotCountedAsFree() throws {
        let f = try Fixture()
        try f.account("chk"); try f.category("food")
        for m in ["08", "09", "11", "12"] { try f.tx("chk", "2026-\(m)-03", -300, "food") }
        let s = try spending(f)
        #expect(s.emptyMonths == ["2026-10"] && s.months.count == 4 && s.monthlyFromHistory == usd(300))
    }

    @Test func underThreeMonthsUsesTargetsAndTheChoiceIsRespected() throws {
        let f = try Fixture()
        try f.account("chk"); try f.category("food")
        try f.c.perform([.putTarget(Target(categoryID: "food", cadence: .monthly(day: 1), amount: usd(900)))], author: .mac)
        try f.tx("chk", "2026-11-03", -300, "food"); try f.tx("chk", "2026-12-03", -300, "food")
        var s = try spending(f)
        #expect(s.basis == .targets && s.monthlyFromHistory == nil && s.monthly == usd(900))

        var settings = ForecastSettings(); settings.spendingBasis = .targets
        let g = try household()
        try g.c.perform([.putForecastSettings(settings)], author: .mac)
        s = try spending(g)
        #expect(s.basis == .targets && s.monthly == usd(1000) && s.monthlyFromHistory == usd(1400))
    }

    @Test func savingCardPaymentsAndRefundsAreNotExtraSpending() throws {
        let f = try household()
        try f.account("k", .asset); try f.account("card", .creditCard)
        try f.transfer("chk", "k", "2026-10-15", 5000, category: "food")
        try f.transfer("chk", "card", "2026-10-16", 200)
        try f.tx("chk", "2026-11-20", 60, "food")
        try f.tx("chk", "2026-11-21", -25)
        let s = try spending(f)
        #expect(s.monthlyFromHistory == usd(1390) && s.uncategorized == 1)
    }
}

@Suite struct ForecastPlanTests {
    /// $2,000 of spare cash, $1,000 a month of costs by target, $2,000 take-home every two weeks.
    private func household(_ change: (inout ForecastSettings) -> Void = { _ in }) throws -> Fixture {
        let f = try Fixture()
        try f.account("chk"); try f.account("sav", .savings); try f.account("brokerage", .asset); try f.category("rent")
        try f.c.perform([.putTarget(Target(categoryID: "rent", cadence: .monthly(day: 1), amount: usd(1000)))], author: .mac)
        try f.tx("chk", "2026-12-30", 2000, Category.readyToAssignID)
        try f.c.perform([.putIncome(Income(id: "job", name: "Job", netPay: usd(2000), grossPay: usd(3000), cadence: .biweekly, nextPayDate: "2027-01-08", depositAccountID: "chk",
                                           deductions: [PayDeduction(kind: .retirement, name: "401(k)", amount: usd(150))]))], author: .mac)
        var s = ForecastSettings(); change(&s)
        try f.c.perform([.putForecastSettings(s)], author: .mac)
        return f
    }

    private func forecast(_ f: Fixture) throws -> Forecast { try f.c.forecast(from: "2027-01-01") }
    private func step(_ fc: Forecast, _ title: String) -> ForecastStep { fc.steps.first { $0.title == title }! }

    @Test func eachStepSaysHowFarHowFastAndWhen() throws {
        let fc = try forecast(household())
        let full = step(fc, "Full emergency fund")
        #expect(full.needed == usd(3000) && full.saved! > 0 && full.saved! < usd(3000))
        #expect(full.monthlyPace! > 0 && full.completesOn != nil && !full.why.isEmpty)
        let starter = step(fc, "Starter emergency fund")
        #expect(starter.status == .done && starter.saved == usd(1000) && starter.completesOn == nil && starter.monthlyPace == nil)
        let plan = step(fc, "Employer plan to the limit")
        #expect(plan.monthlyPace == usd(325) && plan.saved == usd(3900))   // 150 × 26
    }

    @Test func aYearFromNowNamesWhatFinishesAndWhereTheMoneyIs() throws {
        let fc = try forecast(household())
        #expect(fc.year.through == "2028-01-01")
        #expect(fc.year.finished.contains(4) && fc.year.finished.contains(5))
        let cash = try #require(fc.year.groups.first { $0.name == "Cash" })
        #expect(cash.now == usd(2000) && cash.then > cash.now)
        let invested = try #require(fc.year.groups.first { $0.name == "Retirement and savings accounts" })
        #expect(invested.then >= usd(7500) + usd(150) * 26)
    }

    @Test func aShortHorizonStillLooksAYearAhead() throws {
        let f = try household()
        let short = try f.c.forecast(from: "2027-01-01", months: 2)
        #expect(short.year == (try forecast(f)).year)
    }

    @Test func yourOwnGoalsComeAfterTheStandardStepsInYourOrder() throws {
        let trip = ForecastGoal(id: "trip", name: "Trip", amount: usd(2000), due: "2027-03-01")
        let car = ForecastGoal(id: "car", name: "Car", amount: usd(4000), accountID: "brokerage")
        var fc = try forecast(household { $0.goals = [trip, car] })
        #expect(fc.steps.map(\.title).suffix(3) == ["Trip", "Car", "Everything else"])
        let first = step(fc, "Trip"), second = step(fc, "Car"), ira = step(fc, "IRA")
        #expect(first.goalID == "trip" && first.needed == usd(2000) && first.due == "2027-03-01")
        #expect(ira.completesOn! <= first.completesOn! && first.completesOn! <= second.completesOn!)
        #expect(fc.accounts.first { $0.accountID == "brokerage" }!.points.last!.balance == usd(4000))
        #expect(fc.paychecks.flatMap(\.moves).contains { $0.label == "Set aside for Trip" })
        #expect(fc.paychecks.flatMap(\.moves).contains { $0.label == "Emergency fund" })

        fc = try forecast(household { $0.goals = [car, trip] })
        #expect(step(fc, "Car").completesOn! <= step(fc, "Trip").completesOn!)
    }

    @Test func everySettingChangesThePlan() throws {
        let base = try forecast(household())
        func changed(_ change: (inout ForecastSettings) -> Void) throws -> Forecast { try forecast(household(change)) }

        #expect(step(try changed { $0.emergencyFundMonths = 6 }, "Full emergency fund").needed == usd(6000))
        #expect(step(try changed { $0.emergencyFundAmount = usd(4500) }, "Full emergency fund").needed == usd(4500))
        #expect(step(try changed { $0.starterFundFloor = usd(2500) }, "Starter emergency fund").needed == usd(2500))
        #expect(step(try changed { $0.starterFundMonths = 2 }, "Starter emergency fund").needed == usd(2000))
        #expect(step(try changed { $0.iraAnnualLimit = usd(3000) }, "IRA").needed == usd(3000))
        #expect(step(try changed { $0.retirementPlanAnnualLimit = usd(3000) }, "Employer plan to the limit").status == .done)
        #expect(try changed { $0.retirementSavingsRateBasisPoints = 2000 }.savingsRateTargetBasisPoints == 2000)
        #expect(step(try changed { $0.reservedCash = usd(1500) }, "Starter emergency fund").status != .done)
        #expect(step(try changed { $0.hsaAccountID = "brokerage"; $0.hsaAnnualLimit = usd(1000) }, "HSA").needed == usd(1000))
        #expect(try changed { $0.iraAccountID = "brokerage" }.accounts.first { $0.accountID == "brokerage" }!.points.last!.balance > 0)
        let emergency = try changed { $0.emergencyAccountID = "chk" }
        #expect(emergency.accounts.first { $0.accountID == "sav" }?.points.last?.balance ?? 0 == 0)
        #expect(base.accounts.first { $0.accountID == "sav" }!.points.last!.balance > 0)

        let f = try Fixture()
        try f.account("chk"); try f.account("card", .creditCard)
        try f.tx("card", "2026-12-20", -500)
        try f.c.perform([.putCardTerms(CardTerms(accountID: "card", aprBasisPoints: 1200, minimumPayment: usd(25)))], author: .mac)
        #expect(step(try f.c.forecast(from: "2027-01-01"), "Pay off high-interest debt").needed == usd(500))
        var s = ForecastSettings(); s.highInterestAPRBasisPoints = 1500
        try f.c.perform([.putForecastSettings(s)], author: .mac)
        #expect(step(try f.c.forecast(from: "2027-01-01"), "Pay off high-interest debt").status == .done)
    }

    @Test func iraTransfersThisYearCountAsSaved() throws {
        let f = try household { $0.iraAccountID = "brokerage" }
        try f.transfer("chk", "brokerage", "2027-01-01", 500, category: "rent")
        #expect(step(try forecast(f), "IRA").saved == usd(500))
    }

    @Test func resettingKeepsYourGoalsAndAccounts() {
        var s = ForecastSettings()
        s.emergencyFundMonths = 6; s.goals = [ForecastGoal(name: "Trip", amount: usd(1))]; s.iraAccountID = "k"
        let reset = s.resettingThresholds()
        #expect(reset.emergencyFundMonths == 3 && reset.goals == s.goals && reset.iraAccountID == "k")
    }

    @Test func refusesABadGoal() throws {
        let f = try Fixture()
        var s = ForecastSettings(); s.goals = [ForecastGoal(name: " ", amount: usd(1))]
        #expect(throws: CoinboxError.invalid("a goal needs a name")) { try f.c.perform([.putForecastSettings(s)], author: .mac) }
        s.goals = [ForecastGoal(name: "Trip", amount: 0)]
        #expect(throws: CoinboxError.invalid("a goal's amount must be more than zero")) { try f.c.perform([.putForecastSettings(s)], author: .mac) }
    }

    @Test func everySuggestionIsTheDefault() throws {
        let defaults = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(ForecastSettings())) as? [String: Any])
        for suggestion in ForecastSuggestion.all { #expect((defaults[suggestion.key] as? Int).map(Int64.init) == suggestion.value) }
    }
}

@Suite struct ForecastGoalProgressTests {
    @Test func aGoalHasOnlyWhatTheStepsAheadOfItLeave() throws {
        let f = try Fixture()
        try f.account("chk"); try f.category("rent")
        try f.c.perform([.putTarget(Target(categoryID: "rent", cadence: .monthly(day: 1), amount: usd(1000)))], author: .mac)
        try f.tx("chk", "2026-12-30", 10000, Category.readyToAssignID)
        var s = ForecastSettings(); s.goals = [ForecastGoal(id: "trip", name: "Trip", amount: usd(4000))]
        try f.c.perform([.putForecastSettings(s)], author: .mac)
        let fc = try f.c.forecast(from: "2027-01-01")
        let trip = try #require(fc.steps.first { $0.goalID == "trip" })
        #expect(trip.saved == 0 && trip.status != .done)   // the emergency fund and the IRA come first
    }
}
