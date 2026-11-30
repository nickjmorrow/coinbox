import Testing
@testable import CoinboxCore

@Suite struct SubscriptionTests {
    private func setUp() throws -> Fixture {
        let f = try Fixture()
        try f.account("chk")
        try f.category("streaming")
        try f.c.perform([.putCategory(Category(id: "subs", groupID: "g", name: "Subscriptions (Monthly)"))], author: .mac)
        return f
    }

    private func charge(_ f: Fixture, _ payee: String, _ dates: [String], _ dollars: [Double], category: String = "streaming") throws {
        if try f.c.payee(id: payee) == nil { try f.c.perform([.putPayee(Payee(id: payee, name: payee.capitalized))], author: .mac) }
        for (i, d) in dates.enumerated() {
            let amount = dollars.count == 1 ? dollars[0] : dollars[i]
            try f.c.perform([.putTransaction(Transaction(id: "\(payee)-\(d)", accountID: "chk", date: d, payeeID: payee, categoryID: category, amount: usd(-amount)))], author: .mac)
        }
    }

    private let monthly = ["2026-06-15", "2026-07-15", "2026-08-14", "2026-09-15", "2026-10-15"]

    @Test func findsAMonthlyChargeAndItsCost() throws {
        let f = try setUp()
        try charge(f, "stream", monthly, [15.99])
        let r = try f.c.subscriptions(asOf: "2026-10-20")
        let s = try #require(r.subscriptions.first)
        #expect(s.cadence == .monthly && s.state == .active && s.amount == usd(15.99) && s.charges == 5)
        #expect(s.yearlyCost == usd(191.88) && s.monthlyCost == usd(15.99) && s.nextExpected == "2026-11-14")
        #expect(r.monthlyTotal == usd(15.99) && r.yearlyTotal == usd(191.88))
    }

    @Test func irregularSpendingIsNotASubscription() throws {
        let f = try setUp()
        try charge(f, "bar", ["2026-03-07", "2026-04-20", "2026-06-02", "2026-06-09", "2026-09-12"], [38.59])
        #expect(try f.c.subscriptions(asOf: "2026-10-01").subscriptions.isEmpty)
    }

    @Test func aVaryingBillIsNotASubscription() throws {
        let f = try setUp()
        try charge(f, "power", monthly, [60, 95, 140, 80, 110])
        #expect(try f.c.subscriptions(asOf: "2026-10-20").subscriptions.isEmpty)
    }

    @Test func aPriceRiseStillCountsAndIsReported() throws {
        let f = try setUp()
        try charge(f, "gym", monthly, [79, 79, 79, 89, 89])
        let s = try #require(try f.c.subscriptions(asOf: "2026-10-20").subscriptions.first)
        #expect(s.amount == usd(89) && s.previousAmount == nil)
        try charge(f, "gym", ["2026-11-15"], [99])
        let raised = try #require(try f.c.subscriptions(asOf: "2026-11-20").subscriptions.first)
        #expect(raised.amount == usd(99) && raised.previousAmount == usd(89))
    }

    @Test func twoChargesAreEnoughInASubscriptionsCategory() throws {
        let f = try setUp()
        try charge(f, "app", ["2026-09-21", "2026-10-21"], [23])
        #expect(try f.c.subscriptions(asOf: "2026-10-25").subscriptions.isEmpty)
        try charge(f, "tool", ["2026-09-21", "2026-10-21"], [23], category: "subs")
        #expect(try f.c.subscriptions(asOf: "2026-10-25").subscriptions.map(\.key) == ["tool"])
    }

    @Test func weeklyAndYearlyCadences() throws {
        let f = try setUp()
        try charge(f, "box", ["2026-09-01", "2026-09-08", "2026-09-15", "2026-09-22"], [10])
        try charge(f, "domain", ["2024-03-01", "2025-03-01", "2026-03-01"], [20])
        try charge(f, "club", ["2026-08-04", "2026-08-18", "2026-09-01", "2026-09-15"], [34.95])
        let r = try f.c.subscriptions(asOf: "2026-09-25")
        let box = try #require(r.subscriptions.first { $0.key == "box" })
        let domain = try #require(r.subscriptions.first { $0.key == "domain" })
        #expect(r.subscriptions.first { $0.key == "club" }?.cadence == .biweekly)
        #expect(box.cadence == .weekly && box.yearlyCost == usd(520) && domain.cadence == .yearly && domain.state == .active && domain.monthlyCost == 1667)
    }

    @Test func aChargeThatStoppedIsNotCountedInTheTotal() throws {
        let f = try setUp()
        try charge(f, "stream", monthly, [15.99])
        let r = try f.c.subscriptions(asOf: "2026-12-20")
        #expect(r.subscriptions.first?.state == .stopped && r.monthlyTotal == 0)
    }

    @Test func cancelStaysPendingUntilTheChargeStops() throws {
        let f = try setUp()
        try charge(f, "stream", monthly, [15.99])
        try f.c.perform([.putSubscriptionMark(SubscriptionMark(key: "stream", decision: .cancel))], author: .mac)
        let now = try f.c.subscriptions(asOf: "2026-10-20")
        #expect(now.subscriptions.first?.state == .cancelling && now.monthlySavings == usd(15.99) && now.monthlyTotal == usd(15.99))
        let later = try f.c.subscriptions(asOf: "2026-12-20")
        #expect(later.subscriptions.first?.state == .cancelled && later.monthlyTotal == 0 && later.monthlySavings == 0)
    }

    @Test func ignoredPayeesLeaveTheTotalAndSortLast() throws {
        let f = try setUp()
        try charge(f, "rent", monthly, [1500])
        try charge(f, "stream", monthly, [15.99])
        try f.c.perform([.putSubscriptionMark(SubscriptionMark(key: "rent", decision: .ignore))], author: .mac)
        let r = try f.c.subscriptions(asOf: "2026-10-20")
        #expect(r.subscriptions.map(\.key) == ["stream", "rent"] && r.subscriptions.last?.state == .ignored && r.monthlyTotal == usd(15.99))
    }

    @Test func marksAreUndoableOpsAndNeedAPayee() throws {
        let f = try setUp()
        try charge(f, "stream", monthly, [15.99])
        try f.c.perform([.putSubscriptionMark(SubscriptionMark(key: "stream", decision: .keep))], author: .mac)
        try f.c.perform([.putSubscriptionMark(SubscriptionMark(key: "stream", decision: .cancel))], author: .mac)
        #expect(try f.c.subscriptionMarks() == [SubscriptionMark(key: "stream", decision: .cancel)])
        _ = try f.c.undo(author: .mac)
        #expect(try f.c.subscriptionMarks() == [SubscriptionMark(key: "stream", decision: .keep)])
        _ = try f.c.undo(author: .mac)
        #expect(try f.c.subscriptionMarks().isEmpty)
        #expect(throws: CoinboxError.self) { try f.c.perform([.putSubscriptionMark(SubscriptionMark(key: "nobody", decision: .keep))], author: .mac) }
    }

    @Test func transfersAndInflowsAreLeftOut() throws {
        let f = try setUp()
        try f.account("sav", .savings)
        for d in monthly { try f.transfer("chk", "sav", d, 100) }
        try f.c.perform([.putPayee(Payee(id: "employer", name: "Employer"))], author: .mac)
        for d in monthly { try f.c.perform([.putTransaction(Transaction(id: "pay-\(d)", accountID: "chk", date: d, payeeID: "employer", categoryID: Category.readyToAssignID, amount: usd(2000)))], author: .mac) }
        #expect(try f.c.subscriptions(asOf: "2026-10-20").subscriptions.isEmpty)
    }

    private func rawCharge(_ f: Fixture, _ raw: String, _ dates: [String], _ dollars: Double) throws {
        for d in dates { try f.c.perform([.putTransaction(Transaction(id: "\(raw)-\(d)", accountID: "chk", date: d, amount: usd(-dollars), rawPayee: raw))], author: .bank) }
    }

    @Test func importsWithNoPayeeJoinThePayeeTheirBankTextNames() throws {
        let f = try setUp()
        try f.c.perform([.putPayee(Payee(id: "hbo", name: "HBO Max")), .putPayee(Payee(id: "unused", name: "Help.hbomax.com"))], author: .mac)
        try charge(f, "hbo", ["2026-07-23", "2026-08-23"], [20.39])
        try rawCharge(f, "HELP.HBOMAX.COM", ["2026-09-24", "2026-10-24"], 20.39)
        let s = try #require(try f.c.subscriptions(asOf: "2026-11-01").subscriptions.first)
        #expect(s.key == "hbo" && s.charges == 4 && s.state == .active)
    }

    @Test func bankTextLearnedFromAnEarlierPayeeWins() throws {
        let f = try setUp()
        try f.c.perform([.putPayee(Payee(id: "plus", name: "Streamer")), .putPayee(Payee(id: "other", name: "Plus"))], author: .mac)
        try f.c.perform([.putTransaction(Transaction(id: "old", accountID: "chk", date: "2026-07-20", payeeID: "plus", amount: usd(-9), rawPayee: "STREAMERPLUS 123"))], author: .mac)
        try rawCharge(f, "STREAMERPLUS 456", ["2026-08-20", "2026-09-20"], 9)
        #expect(try f.c.subscriptions(asOf: "2026-10-01").subscriptions.map(\.key) == ["plus"])
    }

    @Test func unknownBankTextIsItsOwnSubscriptionAndCanBeMarked() throws {
        let f = try setUp()
        try rawCharge(f, "ACME*CLOUD 800-555", ["2026-07-02", "2026-08-02", "2026-09-02"], 4.99)
        let s = try #require(try f.c.subscriptions(asOf: "2026-09-10").subscriptions.first)
        #expect(s.key == "raw:acmecloud" && s.payee == "ACME*CLOUD 800-555")
        try f.c.perform([.putSubscriptionMark(SubscriptionMark(key: s.key, decision: .cancel))], author: .mac)
        #expect(try f.c.subscriptions(asOf: "2026-09-10").subscriptions.first?.state == .cancelling)
        #expect(throws: CoinboxError.self) { try f.c.perform([.putSubscriptionMark(SubscriptionMark(key: "raw:", decision: .keep))], author: .mac) }
    }

    @Test func dateFromDayNumberRoundTrips() {
        for d in ["1970-01-01", "2024-02-29", "2026-12-31", "2027-03-01"] { #expect(MonthKey.date(dayNumber: MonthKey.dayNumber(d)!) == d) }
    }
}
