import Testing
@testable import CoinboxCore

@Suite struct PayDateTests {
    private func income(_ cadence: PayCadence, next: String) -> Income { Income(id: "job", name: "Job", netPay: usd(2000), cadence: cadence, nextPayDate: next) }

    @Test func biweeklyCountsFourteenDaysFromTheNextPayDate() {
        let dates = income(.biweekly, next: "2026-01-09").payDates(from: "2026-01-01", through: "2026-02-28")
        #expect(dates == ["2026-01-09", "2026-01-23", "2026-02-06", "2026-02-20"])
    }

    @Test func weeklyStartingAfterTheAnchorStaysOnItsWeekday() {
        let dates = income(.weekly, next: "2026-01-02").payDates(from: "2026-01-20", through: "2026-02-06")
        #expect(dates == ["2026-01-23", "2026-01-30", "2026-02-06"])
    }

    @Test func aBiweeklyYearHasTwentySixPaydays() {
        #expect(income(.biweekly, next: "2026-01-02").payDates(from: "2026-01-01", through: "2026-12-31").count == 26)
    }

    @Test func semiMonthlyClampsToTheLastDayOfShortMonths() {
        let dates = income(.semiMonthly(day1: 15, day2: 31), next: "2026-01-15").payDates(from: "2026-01-01", through: "2026-03-31")
        #expect(dates == ["2026-01-15", "2026-01-31", "2026-02-15", "2026-02-28", "2026-03-15", "2026-03-31"])
    }

    @Test func monthlyPaysOncePerMonthAndNeverBeforeTheNextPayDate() {
        let dates = income(.monthly(day: 1), next: "2026-03-01").payDates(from: "2026-01-01", through: "2026-05-15")
        #expect(dates == ["2026-03-01", "2026-04-01", "2026-05-01"])
    }

    @Test func anEmptyRangeHasNoPaydays() {
        #expect(income(.weekly, next: "2026-06-05").payDates(from: "2026-01-01", through: "2026-05-31").isEmpty)
    }
}

@Suite struct IncomeOpsTests {
    private func job(_: Fixture) -> Income {
        Income(id: "job", name: "Job", netPay: usd(2000), grossPay: usd(3000), cadence: .biweekly, nextPayDate: "2026-01-09", depositAccountID: "chk",
               deductions: [PayDeduction(kind: .retirement, name: "401(k)", amount: usd(150), employerAmount: usd(90), accountID: "k", fullMatchAmount: usd(120))])
    }

    private func setup() throws -> Fixture {
        let f = try Fixture()
        try f.account("chk"); try f.account("k", .asset)
        return f
    }

    @Test func putReadDeleteAndUndo() throws {
        let f = try setup()
        try f.c.perform([.putIncome(job(f))], author: .mac)
        #expect(try f.c.incomes() == [job(f)] && f.c.income(id: "job") == job(f))
        try f.c.perform([.deleteIncome(id: "job")], author: .mac)
        #expect(try f.c.incomes().isEmpty)
        try f.c.undo(author: .mac)
        #expect(try f.c.incomes() == [job(f)])
    }

    @Test func jsonNeedsOnlyNamePayCadenceAndDate() throws {
        let i: Income = try unjson(#"{"name":"Job","netPay":2000000,"cadence":{"type":"semiMonthly","day1":15,"day2":31},"nextPayDate":"2026-01-15"}"#)
        #expect(i.cadence == .semiMonthly(day1: 15, day2: 31) && i.deductions.isEmpty && i.grossPay == nil)
        #expect(try unjson(try json(i)) == i)
    }

    @Test func refusesPayThatMakesNoSense() throws {
        let f = try setup()
        func refused(_ change: (inout Income) -> Void) -> Bool {
            var i = job(f); change(&i)
            do { try f.c.perform([.putIncome(i)], author: .mac); return false } catch { return true }
        }
        #expect(refused { $0.netPay = 0 })
        #expect(refused { $0.grossPay = usd(1000) })
        #expect(refused { $0.nextPayDate = "2026-02-30" })
        #expect(refused { $0.cadence = .monthly(day: 32) })
        #expect(refused { $0.cadence = .semiMonthly(day1: 15, day2: 15) })
        #expect(refused { $0.depositAccountID = "nope" })
        #expect(refused { $0.deductions[0].amount = -1 })
        #expect(refused { $0.deductions[0].accountID = "nope" })
        #expect(refused { $0.name = " " })
    }

    @Test func syncsBetweenDevices() throws {
        let a = try Coinbox.inMemory(device: "a"), b = try Coinbox.inMemory(device: "b")
        let i = Income(id: "job", name: "Job", netPay: usd(2000), cadence: .weekly, nextPayDate: "2026-01-02")
        try a.perform([.putIncome(i)], author: .mac)
        let out = try #require(try a.outgoingOps().first)
        _ = try b.db.write { try Coinbox.applyRemote(RemoteOp(seq: 1, originDevice: "a", originID: out.localID, author: out.author, payload: out.payload, createdAt: out.createdAt, ts: out.ts), in: $0) }
        #expect(try b.incomes() == [i])
    }
}
