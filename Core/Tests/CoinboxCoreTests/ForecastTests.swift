import Testing
@testable import CoinboxCore

@Suite struct ForecastTests {
    /// Checking with $500, an empty savings account, a $3,000 card at 24%, $3,000 a month of costs, and biweekly pay with a 401(k) short of the match.
    private func household() throws -> Fixture {
        let f = try Fixture()
        try f.account("chk"); try f.account("sav", .savings); try f.account("card", .creditCard); try f.account("k", .asset)
        try f.category("rent")
        try f.c.perform([.putTarget(Target(categoryID: "rent", cadence: .monthly(day: 1), amount: usd(3000))),
                         .putTarget(Target(categoryID: "card-payment-card", cadence: .monthly(day: 1), amount: usd(500)))], author: .mac)
        try f.tx("chk", "2026-12-20", 500, Category.readyToAssignID)
        try f.tx("card", "2026-12-20", -3000, "rent")
        try f.c.perform([.putCardTerms(CardTerms(accountID: "card", aprBasisPoints: 2400, minimumPayment: usd(90)))], author: .mac)
        try f.c.perform([.putIncome(Income(id: "job", name: "Job", netPay: usd(2500), grossPay: usd(4000), cadence: .biweekly, nextPayDate: "2027-01-08", depositAccountID: "chk",
                                           deductions: [PayDeduction(kind: .retirement, name: "401(k)", amount: usd(100), employerAmount: usd(100), accountID: "k", fullMatchAmount: usd(150))]))],
                        author: .mac)
        return f
    }

    private func line(_ fc: Forecast, _ id: String) -> ForecastAccountLine { fc.accounts.first { $0.accountID == id }! }
    private func step(_ fc: Forecast, _ n: Int) -> ForecastStep { fc.steps.first { $0.number == n }! }

    @Test func livingCostsLeaveOutCardPaymentsAndHiddenCategories() throws {
        let f = try household()
        try f.category("old goal", hidden: true)
        try f.c.perform([.putTarget(Target(categoryID: "old goal", cadence: .monthly(day: 1), amount: usd(650)))], author: .mac)
        let fc = try f.c.forecast(from: "2027-01-01")
        #expect(fc.monthlyCost == usd(3000))
        #expect(fc.through == "2028-01-01" && fc.disclaimer == Forecast.disclaimer)
    }

    @Test func stepsCompleteInOrderAndTheCardIsPaidOff() throws {
        let fc = try household().c.forecast(from: "2027-01-01")
        #expect(fc.currentStep == 1)
        #expect(step(fc, 0).status == .done && step(fc, 1).status == .current && step(fc, 2).status == .upcoming)
        let starter = try #require(step(fc, 1).completesOn), payoff = try #require(step(fc, 3).completesOn), full = try #require(step(fc, 4).completesOn)
        #expect(starter <= payoff && payoff <= full)
        #expect(line(fc, "card").points.last?.balance == 0)
        #expect(step(fc, 6).status == .skipped)
    }

    @Test func theMatchStepSaysWhatToChange() throws {
        let fc = try household().c.forecast(from: "2027-01-01")
        #expect(step(fc, 2).detail == "Raise 401(k) from $100.00 to $150.00 a paycheck.")
        #expect(fc.savingsRateBasisPoints == 500)   // (100 + 100) / 4000
    }

    @Test func paydaysFillTheDeductionAccount() throws {
        let fc = try household().c.forecast(from: "2027-01-01")
        #expect(fc.paychecks.count == 26)
        #expect(line(fc, "k").points.last?.balance == usd(200) * 26)
        #expect(fc.paychecks[0].moves.first == ForecastMove(step: nil, label: "401(k)", accountID: "k", amount: usd(200)))
    }

    @Test func cardsAccrueInterestAndPayTheirMinimumOnTheFirst() throws {
        let f = try Fixture()
        try f.account("chk"); try f.account("card", .creditCard)
        try f.tx("chk", "2026-12-20", 100, Category.readyToAssignID)
        try f.tx("card", "2026-12-20", -1000)
        try f.c.perform([.putCardTerms(CardTerms(accountID: "card", aprBasisPoints: 1200, minimumPayment: usd(50)))], author: .mac)
        let fc = try f.c.forecast(from: "2027-01-15", months: 1)
        #expect(line(fc, "card").points.map(\.balance) == [usd(-1000), usd(-960)])   // + $10 interest, - $50 minimum
        #expect(line(fc, "chk").points.last?.balance == usd(50))
    }

    @Test func spareCashFillsTheIRAEachYearAndTheHSAWhenOneIsChosen() throws {
        let f = try Fixture()
        try f.account("chk"); try f.account("h", .asset); try f.category("food")
        try f.c.perform([.putTarget(Target(categoryID: "food", cadence: .monthly(day: 1), amount: usd(1000)))], author: .mac)
        try f.tx("chk", "2026-12-20", 50000, Category.readyToAssignID)
        var fc = try f.c.forecast(from: "2027-01-01", months: 13)
        #expect(line(fc, "forecast:ira").points.first?.balance == usd(7500) && line(fc, "forecast:ira").points.last?.balance == usd(15000))
        // The cash is there, but money that has to move isn't done until it has moved.
        #expect(step(fc, 5).status != .done && step(fc, 5).completesOn == "2027-01-01" && step(fc, 6).status == .skipped)

        var s = ForecastSettings(); s.hsaAccountID = "h"
        try f.c.perform([.putForecastSettings(s)], author: .mac)
        fc = try f.c.forecast(from: "2027-01-01", months: 1)
        #expect(line(fc, "h").points.first?.balance == usd(4500) && step(fc, 6).completesOn == "2027-01-01")
    }

    @Test func noIncomeAndAMissingRateAreWarnings() throws {
        let f = try Fixture()
        try f.account("chk"); try f.account("card", .creditCard)
        try f.tx("card", "2026-12-20", -200)
        let fc = try f.c.forecast(from: "2027-01-01", months: 2)
        #expect(fc.warnings.contains("No income is entered, so the forecast only spends."))
        #expect(fc.warnings.contains { $0.hasPrefix("card has a balance but no APR") })
        #expect(fc.currentStep == 0)
    }

    @Test func estimatedPayAndStandInRatesAreNamedUntilReplaced() throws {
        let f = try household()
        #expect(try f.c.forecast(from: "2027-01-01").estimates.isEmpty)
        var job = try #require(try f.c.incomes().first); job.isEstimate = true
        try f.c.perform([.putIncome(job), .putCardTerms(CardTerms(accountID: "card", aprBasisPoints: 2400, minimumPayment: usd(90), isEstimate: true))], author: .mac)
        var fc = try f.c.forecast(from: "2027-01-01")
        #expect(fc.estimates == ["Job: the pay is an estimate until a real pay stub replaces it.", "card: the rate and minimum are a stand-in until the real ones are entered."])
        #expect(!fc.paychecks.isEmpty && !fc.paychecks.contains { !$0.isEstimate })
        let saved = try f.c.cardTerms()
        #expect(saved.first?.isEstimate == true)

        job.isEstimate = false
        try f.c.perform([.putIncome(job), .putCardTerms(CardTerms(accountID: "card", aprBasisPoints: 2299, minimumPayment: usd(95)))], author: .mac)
        fc = try f.c.forecast(from: "2027-01-01")
        #expect(fc.estimates.isEmpty && !fc.paychecks.contains { $0.isEstimate })
        try f.c.undo(author: .mac)
        let undone = try f.c.forecast(from: "2027-01-01")
        #expect(undone.estimates.count == 2)
    }

    @Test func termsAndIncomeSavedBeforeTheFlagDecodeAsReal() throws {
        let terms: CardTerms = try unjson(#"{"accountID":"card","aprBasisPoints":2400,"minimumPayment":90000}"#)
        let job: Income = try unjson(#"{"name":"Job","netPay":1000000,"cadence":{"type":"weekly"},"nextPayDate":"2027-01-01"}"#)
        #expect(!terms.isEstimate && !job.isEstimate)
    }

    @Test func refusesABadHorizonOrDate() throws {
        let f = try Fixture()
        #expect(throws: CoinboxError.invalid("the horizon is 1 to 600 months")) { try f.c.forecast(from: "2027-01-01", months: 0) }
        #expect(throws: CoinboxError.invalid("the start date must look like 2026-01-31")) { try f.c.forecast(from: "Jan 1") }
    }
}

@Suite struct ForecastSettingsAndPlanTests {
    @Test func settingsDefaultSaveUndoAndDecodeLeniently() throws {
        let f = try Fixture()
        #expect(try f.c.forecastSettings() == ForecastSettings())
        var s = ForecastSettings(); s.emergencyFundMonths = 6; s.reservedCash = usd(2500)
        try f.c.perform([.putForecastSettings(s)], author: .mac)
        #expect(try f.c.forecastSettings() == s)
        try f.c.undo(author: .mac)
        #expect(try f.c.forecastSettings() == ForecastSettings())
        let decoded: ForecastSettings = try unjson(#"{"emergencyFundMonths":6}"#)
        #expect(decoded.emergencyFundMonths == 6 && decoded.starterFundFloor == usd(1000))
    }

    @Test func refusesNegativeAmountsAndUnknownAccounts() throws {
        let f = try Fixture()
        var s = ForecastSettings(); s.reservedCash = -1
        #expect(throws: CoinboxError.invalid("forecast amounts can't be negative")) { try f.c.perform([.putForecastSettings(s)], author: .mac) }
        s = ForecastSettings(); s.iraAccountID = "nope"
        #expect(throws: CoinboxError.notFound("account nope")) { try f.c.perform([.putForecastSettings(s)], author: .mac) }
    }

    @Test func driftComparesThePlanWithActualBalances() throws {
        let f = try Fixture()
        try f.account("chk")
        try f.tx("chk", "2027-01-01", 1000, Category.readyToAssignID)
        let plan = ForecastBaseline(setOn: "2027-01-01", accounts: [
            ForecastAccountLine(accountID: "chk", name: "chk", role: "cash", points: [ForecastPoint(date: "2027-01-01", balance: usd(1000)), ForecastPoint(date: "2027-01-15", balance: usd(1500)),
                                                                                     ForecastPoint(date: "2027-02-01", balance: usd(1800))]),
            ForecastAccountLine(accountID: "forecast:ira", name: "IRA", role: "placeholder", points: [ForecastPoint(date: "2027-01-01", balance: 0)]),
        ])
        #expect(try f.c.forecastDrift(asOf: "2027-01-20") == nil)
        try f.c.perform([.putForecastBaseline(plan)], author: .mac)
        try f.tx("chk", "2027-01-10", 300, Category.readyToAssignID)
        let drift = try #require(try f.c.forecastDrift(asOf: "2027-01-20"))
        #expect(drift.accounts.map(\.accountID) == ["chk"])
        #expect(drift.accounts[0].points.map(\.difference) == [0, usd(-200)])
        try f.c.perform([.deleteForecastBaseline], author: .mac)
        #expect(try f.c.forecastBaseline() == nil)
    }
}
