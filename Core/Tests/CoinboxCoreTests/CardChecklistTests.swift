import Testing
@testable import CoinboxCore

@Suite struct CardChecklistTests {
    private func setUp() throws -> Fixture {
        let f = try Fixture()
        try f.account("chk")
        try f.account("card", .creditCard)
        try f.category("streaming")
        return f
    }

    private func charge(_ f: Fixture, _ payee: String, _ dates: [String], _ dollars: Double, account: String = "chk") throws {
        if try f.c.payee(id: payee) == nil { try f.c.perform([.putPayee(Payee(id: payee, name: payee.capitalized))], author: .mac) }
        for d in dates {
            try f.c.perform([.putTransaction(Transaction(id: "\(payee)-\(d)", accountID: account, date: d, payeeID: payee, categoryID: "streaming", amount: usd(-dollars)))], author: .mac)
        }
    }

    private let monthly = ["2026-07-10", "2026-08-10", "2026-09-10", "2026-10-10", "2026-11-10"]
    private let early = ["2026-07-02", "2026-08-02", "2026-09-02", "2026-10-02", "2026-11-02"]

    @Test func listsWhatChargesEachAccountSoonestFirst() throws {
        let f = try setUp()
        try charge(f, "stream", monthly, 15.49)
        try charge(f, "locker", early, 2.99)
        try charge(f, "gym", monthly, 45, account: "card")
        let list = try f.c.cardChecklist(accountID: "chk", asOf: "2026-11-20")
        #expect(list.active.map(\.subscription.key) == ["locker", "stream"])
        #expect(list.active.allSatisfy { $0.updatedOn == nil } && list.updatedCount == 0)
        #expect(list.monthlyTotal == usd(15.49) + usd(2.99))
        #expect(try f.c.cardChecklist(accountID: "card", asOf: "2026-11-20").active.map(\.subscription.key) == ["gym"])
        let summaries = try f.c.cardSummaries(asOf: "2026-11-20")
        #expect(summaries.map(\.accountID) == ["chk", "card"] && summaries[0].active == 2)
    }

    @Test func updatedOnesSortLastAndAChargeAfterwardConfirmsIt() throws {
        let f = try setUp()
        try charge(f, "stream", monthly, 15.49)
        try charge(f, "locker", early, 2.99)
        try f.c.perform([.putCardUpdate(CardUpdate(accountID: "chk", key: "locker", updatedOn: "2026-11-21"))], author: .mac)
        var list = try f.c.cardChecklist(accountID: "chk", asOf: "2026-11-21")
        #expect(list.active.map(\.subscription.key) == ["stream", "locker"] && list.updatedCount == 1)
        #expect(list.active[1].updatedOn == "2026-11-21" && !list.active[1].chargedSinceUpdate)
        try charge(f, "locker", ["2026-12-02"], 2.99)
        list = try f.c.cardChecklist(accountID: "chk", asOf: "2026-12-03")
        #expect(list.active.first { $0.subscription.key == "locker" }?.chargedSinceUpdate == true)
    }

    @Test func updatesAreUndoableAndCanBeClearedForTheNextCard() throws {
        let f = try setUp()
        try charge(f, "stream", monthly, 15.49)
        try f.c.perform([.putCardUpdate(CardUpdate(accountID: "chk", key: "stream", updatedOn: "2026-11-21"))], author: .mac)
        _ = try f.c.undo(author: .mac)
        #expect(try f.c.cardUpdates().isEmpty)
        try f.c.perform([.putCardUpdate(CardUpdate(accountID: "chk", key: "stream", updatedOn: "2026-11-21"))], author: .mac)
        try f.c.perform(try f.c.clearCardUpdatesOps(accountID: "chk"), author: .mac)
        #expect(try f.c.cardUpdates().isEmpty)
        #expect(throws: CoinboxError.notFound("account nope")) {
            try f.c.perform([.putCardUpdate(CardUpdate(accountID: "nope", key: "stream", updatedOn: "2026-11-21"))], author: .mac)
        }
    }

    @Test func chargesThatMovedShowOnTheOldAccount() throws {
        let f = try setUp()
        try charge(f, "photo", ["2026-07-05", "2026-08-05", "2026-09-05"], 9.99)
        try charge(f, "photo", ["2026-10-05", "2026-11-05"], 9.99, account: "card")
        let old = try f.c.cardChecklist(accountID: "chk", asOf: "2026-11-20")
        #expect(old.active.isEmpty)
        let moved = try #require(old.movedAway.first)
        #expect(moved.accountID == "card" && moved.movedFromAccountID == "chk" && moved.movedOn == "2026-10-05")
        #expect(try f.c.cardChecklist(accountID: "card", asOf: "2026-11-20").active.map(\.subscription.key) == ["photo"])
        // Long after the move, it is no longer news.
        try charge(f, "photo", ["2026-12-05", "2027-01-05", "2027-02-05", "2027-03-05", "2027-04-05"], 9.99, account: "card")
        #expect(try f.c.cardChecklist(accountID: "chk", asOf: "2027-04-10").movedAway.isEmpty)
    }

    @Test func endedSubscriptionsAreKeptApart() throws {
        let f = try setUp()
        try charge(f, "kit", ["2026-06-01", "2026-06-15", "2026-06-29", "2026-07-13", "2026-07-27"], 64)
        try charge(f, "stream", monthly, 15.49)
        try f.c.perform([.putSubscriptionMark(SubscriptionMark(key: "stream", decision: .cancel))], author: .mac)
        let list = try f.c.cardChecklist(accountID: "chk", asOf: "2026-11-20")
        #expect(list.active.isEmpty)
        #expect(list.ended.map(\.key) == ["stream", "kit"])
        #expect(try f.c.cardSummaries(asOf: "2026-11-20").isEmpty)
    }
}
