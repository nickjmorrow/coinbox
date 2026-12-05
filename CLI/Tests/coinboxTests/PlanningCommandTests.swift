import CoinboxCore
import Foundation
import Testing
@testable import coinbox

@Suite struct PlanningCommandTests {
    private func run(_ args: [String], _ db: String) async -> RunResult { await Runner.run(args + ["--db", db]) }

    private func seed(_ db: String) async {
        _ = await run(["account", "put", "--json", #"{"id":"chk","name":"Checking"}"#], db)
        _ = await run(["category-group", "put", "--json", #"{"id":"g","name":"G"}"#], db)
        _ = await run(["category", "put", "--json", #"{"id":"rent","groupID":"g","name":"Rent"}"#], db)
        _ = await run(["target", "put", "--json", #"{"categoryID":"rent","amount":600000,"cadence":{"type":"monthly","day":1}}"#], db)
        _ = await run(["transaction", "put", "--json", #"{"id":"in","accountID":"chk","date":"2026-01-01","amount":1000000,"categoryID":"ready-to-assign","cleared":"cleared"}"#], db)
    }

    @Test func autoAssignPreviewThenApply() async throws {
        let db = tempDB()
        await seed(db)
        let preview = try #require(try parse(await run(["auto-assign", "--preview", "2026-01"], db).out) as? [String: Any])
        #expect(preview["assigned"] as? Int == 600_000 && preview["preview"] as? Bool == true)
        #expect(try Coinbox.open(path: db, device: "t").assignments().isEmpty)
        #expect(await run(["auto-assign", "2026-01"], db).code == 0)
        #expect(try Coinbox.open(path: db, device: "t").assignment(categoryID: "rent", month: "2026-01")?.amount == 600_000)
    }

    @Test func runwayAndMoneyMoves() async throws {
        let db = tempDB()
        await seed(db)
        _ = await run(["assign", "rent", "2026-01", "600"], db)
        let runway = try #require(try parse(await run(["runway", "--month", "2026-01"], db).out) as? [String: Any])
        #expect(runway["cash"] as? Int == 1_000_000 && runway["months"] as? Double == 1.7)
        let moves = try #require(try parse(await run(["money-moves", "2026-01"], db).out) as? [[String: Any]])
        #expect(moves.count == 1 && moves[0]["author"] as? String == "claude")
    }

    @Test func subscriptionsAndMarks() async throws {
        let db = tempDB()
        await seed(db)
        _ = await run(["payee", "put", "--json", #"{"id":"stream","name":"Stream"}"#], db)
        for (i, d) in ["2026-01-10", "2026-02-10", "2026-03-10"].enumerated() {
            _ = await run(["transaction", "put", "--json", #"{"id":"s\#(i)","accountID":"chk","date":"\#(d)","amount":-12000,"payeeID":"stream"}"#], db)
        }
        let report = try #require(try parse(await run(["subscriptions", "--as-of", "2026-03-20"], db).out) as? [String: Any])
        let subs = try #require(report["subscriptions"] as? [[String: Any]])
        #expect(subs.map { $0["key"] as? String } == ["stream"] && report["monthlyTotal"] as? Int == 12_000)
        #expect(await run(["subscription-mark", "stream", "cancel"], db).code == 0)
        #expect(try Coinbox.open(path: db, device: "t").subscriptionMarks() == [SubscriptionMark(key: "stream", decision: .cancel)])
        #expect(await run(["subscription-mark", "stream", "maybe"], db).code == 1)
        #expect(await run(["subscription-mark", "stream", "clear"], db).code == 0)
        #expect(try Coinbox.open(path: db, device: "t").subscriptionMarks().isEmpty)
    }

    @Test func reconcileNeedsAdjustForADifference() async throws {
        let db = tempDB()
        await seed(db)
        #expect(await run(["reconcile", "chk", "--date", "2026-01-31", "--balance", "999.00"], db).code == 1)
        #expect(await run(["reconcile", "chk", "--date", "2026-01-31", "--balance", "999.00", "--adjust"], db).code == 0)
        #expect(try Coinbox.open(path: db, device: "t").account(id: "chk")?.lastReconciledBalance == 999_000)
    }

    @Test func searchFindsByText() async throws {
        let db = tempDB()
        await seed(db)
        _ = await run(["transaction", "put", "--json", #"{"id":"x","accountID":"chk","date":"2026-01-03","amount":-5000,"rawPayee":"CORNER BAKERY"}"#], db)
        let r = try #require(try parse(await run(["transaction", "search", "--text", "bakery"], db).out) as? [[String: Any]])
        #expect(r.map { $0["id"] as? String } == ["x"])
    }
}

@Suite struct IncomeCommandTests {
    private func run(_ args: [String], _ db: String) async -> RunResult { await Runner.run(args + ["--db", db]) }

    @Test func putListPaydaysDelete() async throws {
        let db = tempDB()
        let job = #"{"id":"job","name":"Job","netPay":2000000,"grossPay":3000000,"cadence":{"type":"semiMonthly","day1":15,"day2":31},"nextPayDate":"2026-01-15"}"#
        #expect(await run(["income", "put", "--json", job], db).code == 0)
        let list = try #require(try parse(await run(["income", "list"], db).out) as? [[String: Any]])
        #expect(list.count == 1 && list[0]["netPay"] as? Int == 2_000_000)
        let days = try #require(try parse(await run(["income", "paydays", "job", "--from", "2026-02-01", "--through", "2026-02-28"], db).out) as? [String])
        #expect(days == ["2026-02-15", "2026-02-28"])
        let bad = await run(["income", "put", "--json", #"{"name":"Job","netPay":-5,"cadence":{"type":"weekly"},"nextPayDate":"2026-01-02"}"#], db)
        #expect(bad.code == 1 && bad.err.contains("more than zero"))
        #expect(await run(["income", "paydays", "job", "--from", "soon"], db).code == 1)
        #expect(await run(["income", "delete", "job"], db).code == 0)
        #expect(await run(["income", "get", "job"], db).code == 1)
    }
}

@Suite struct ForecastCommandTests {
    private func run(_ args: [String], _ db: String) async -> RunResult { await Runner.run(args + ["--db", db]) }

    @Test func showSettingsPlanAndDrift() async throws {
        let db = tempDB()
        #expect(await run(["account", "put", "--json", #"{"id":"chk","name":"Checking"}"#], db).code == 0)
        let job = #"{"id":"job","name":"Job","netPay":2000000,"cadence":{"type":"biweekly"},"nextPayDate":"2027-01-08","depositAccountID":"chk"}"#
        #expect(await run(["income", "put", "--json", job], db).code == 0)

        let fc = try #require(try parse(await run(["forecast", "--from", "2027-01-01", "--months", "2"], db).out) as? [String: Any])
        #expect(fc["through"] as? String == "2027-03-01" && (fc["paychecks"] as? [Any])?.count == 4)
        #expect((fc["disclaimer"] as? String)?.contains("not individual financial advice") == true)

        let s = try #require(try parse(await run(["forecast", "settings", "--json", #"{"emergencyFundMonths":6}"#], db).out) as? [String: Any])
        #expect(s["emergencyFundMonths"] as? Int == 6 && s["starterFundFloor"] as? Int == 1_000_000)
        let bad = await run(["forecast", "settings", "--json", #"{"reservedCash":-1}"#], db)
        #expect(bad.code == 1 && bad.err.contains("negative"))
        let reset = try #require(try parse(await run(["forecast", "reset-settings"], db).out) as? [String: Any])
        #expect(reset["emergencyFundMonths"] as? Int == 3)

        #expect(await run(["forecast", "drift", "--as-of", "2027-01-15"], db).code == 1)
        #expect(await run(["forecast", "set-plan", "--from", "2027-01-01", "--months", "2"], db).code == 0)
        let drift = try #require(try parse(await run(["forecast", "drift", "--as-of", "2027-01-15"], db).out) as? [String: Any])
        #expect((drift["accounts"] as? [[String: Any]])?.first?["accountID"] as? String == "chk")
        #expect(await run(["forecast", "clear-plan"], db).code == 0)
        #expect(await run(["forecast", "--from", "someday"], db).code == 1)
    }

    @Test func estimatesAreMarkedUntilTheRealNumbersArePut() async throws {
        let db = tempDB()
        #expect(await run(["account", "put", "--json", #"{"id":"chk","name":"Checking"}"#], db).code == 0)
        #expect(await run(["account", "put", "--json", #"{"id":"card","name":"Card","kind":"creditCard"}"#], db).code == 0)
        let job = #"{"id":"job","name":"Job","netPay":2000000,"cadence":{"type":"biweekly"},"nextPayDate":"2027-01-08","isEstimate":true}"#
        #expect(await run(["income", "put", "--json", job], db).code == 0)
        let terms = try #require(try parse(await run(["card-terms", "put", "--account", "card", "--apr", "20", "--minimum", "35", "--estimate"], db).out) as? [String: Any])
        #expect(terms["isEstimate"] as? Bool == true)
        var fc = try #require(try parse(await run(["forecast", "--from", "2027-01-01", "--months", "2"], db).out) as? [String: Any])
        #expect((fc["estimates"] as? [String])?.count == 2)

        #expect(await run(["card-terms", "put", "--account", "card", "--apr", "19.99", "--minimum", "40"], db).code == 0)
        #expect(await run(["income", "put", "--json", job.replacingOccurrences(of: #","isEstimate":true"#, with: "")], db).code == 0)
        fc = try #require(try parse(await run(["forecast", "--from", "2027-01-01", "--months", "2"], db).out) as? [String: Any])
        #expect((fc["estimates"] as? [String])?.isEmpty == true)
    }
}
