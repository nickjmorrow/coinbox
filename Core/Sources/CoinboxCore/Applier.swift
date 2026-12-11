import Foundation
import GRDB

enum Applier {
    /// Applies one op and returns the op that undoes it.
    static func apply(_ op: Op, in db: Database) throws -> Op {
        switch op {
        case .putMonthNote, .deleteMonthNote, .putAccount, .deleteAccount, .putPayee, .deletePayee, .putRule, .deleteRule, .putTransaction, .deleteTransaction:
            return try applyRecord(op, db)
        case .putCategoryGroup, .deleteCategoryGroup, .putCategory, .deleteCategory, .putAssignment, .deleteAssignment, .putTarget, .deleteTarget:
            return try applyBudget(op, db)
        case .putCardTerms, .deleteCardTerms, .putAmazonLink, .deleteAmazonLink, .putSubscriptionMark, .deleteSubscriptionMark, .putCardUpdate, .deleteCardUpdate:
            return try applyCard(op, db)
        case .putIncome, .deleteIncome, .putForecastSettings, .deleteForecastSettings, .putForecastBaseline, .deleteForecastBaseline:
            return try applyPlan(op, db)
        case let .batch(ops):
            var inverses: [Op] = []
            for o in ops { inverses.append(try apply(o, in: db)) }
            return .batch(inverses.reversed())
        }
    }

    /// Month notes, accounts, payees, rules and transactions.
    private static func applyRecord(_ op: Op, _ db: Database) throws -> Op {
        switch op {
        case let .putMonthNote(n):
            let previous = try Store.monthNote(n.month, db)
            try Store.writeMonthNote(n, db)
            return previous.map(Op.putMonthNote) ?? .deleteMonthNote(month: n.month)
        case let .deleteMonthNote(month):
            guard let previous = try Store.monthNote(month, db) else { throw CoinboxError.notFound("monthNote \(month)") }
            try db.execute(sql: "DELETE FROM month_notes WHERE month = ?", arguments: [month])
            return .putMonthNote(previous)
        case let .putAccount(a):
            let previous = try Store.account(a.id, db)
            try Store.writeAccount(a, db)
            return previous.map(Op.putAccount) ?? .deleteAccount(id: a.id)
        case let .deleteAccount(id):
            guard let previous = try Store.account(id, db) else { throw CoinboxError.notFound("account \(id)") }
            let n = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM transactions WHERE account_id = ?", arguments: [id]) ?? 0
            if n > 0 { throw CoinboxError.hasHistory("account \(id) has \(n) transactions; delete them first, or close the account instead") }
            try db.execute(sql: "DELETE FROM accounts WHERE id = ?", arguments: [id])
            return .putAccount(previous)
        case let .putPayee(p):
            let previous = try Store.payee(p.id, db)
            try Store.writePayee(p, db)
            return previous.map(Op.putPayee) ?? .deletePayee(id: p.id)
        case let .deletePayee(id):
            guard let previous = try Store.payee(id, db) else { throw CoinboxError.notFound("payee \(id)") }
            try db.execute(sql: "DELETE FROM payees WHERE id = ?", arguments: [id])
            return .putPayee(previous)
        case let .putRule(r):
            let previous = try Store.rule(r.id, db)
            try Store.writeRule(r, db)
            return previous.map(Op.putRule) ?? .deleteRule(id: r.id)
        case let .deleteRule(id):
            guard let previous = try Store.rule(id, db) else { throw CoinboxError.notFound("rule \(id)") }
            try db.execute(sql: "DELETE FROM rules WHERE id = ?", arguments: [id])
            return .putRule(previous)
        case let .putTransaction(t):
            try validate(t, in: db)
            let previous = try Store.transaction(t.id, db)
            try Store.writeTransaction(t, db)
            return previous.map(Op.putTransaction) ?? .deleteTransaction(id: t.id)
        case let .deleteTransaction(id):
            guard let previous = try Store.transaction(id, db) else { throw CoinboxError.notFound("transaction \(id)") }
            try db.execute(sql: "DELETE FROM transactions WHERE id = ?", arguments: [id])
            return .putTransaction(previous)
        default:
            preconditionFailure("\(op) is not handled by applyRecord")
        }
    }

    /// Category groups, categories, assignments and targets.
    private static func applyBudget(_ op: Op, _ db: Database) throws -> Op {
        switch op {
        case let .putCategoryGroup(g):
            let previous = try Store.group(g.id, db)
            try Store.writeGroup(g, db)
            return previous.map(Op.putCategoryGroup) ?? .deleteCategoryGroup(id: g.id)
        case let .deleteCategoryGroup(id):
            guard let previous = try Store.group(id, db) else { throw CoinboxError.notFound("category group \(id)") }
            let n = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM categories WHERE group_id = ?", arguments: [id]) ?? 0
            if n > 0 { throw CoinboxError.hasHistory("category group \(id) still has \(n) categories; move or delete them first") }
            try db.execute(sql: "DELETE FROM category_groups WHERE id = ?", arguments: [id])
            return .putCategoryGroup(previous)
        case let .putCategory(c):
            let previous = try Store.category(c.id, db)
            try Store.writeCategory(c, db)
            return previous.map(Op.putCategory) ?? .deleteCategory(id: c.id)
        case let .deleteCategory(id):
            guard let previous = try Store.category(id, db) else { throw CoinboxError.notFound("category \(id)") }
            let uses = try Int.fetchOne(db, sql: """
                SELECT (SELECT COUNT(*) FROM assignments WHERE category_id = ?) + (SELECT COUNT(*) FROM targets WHERE category_id = ?)
                     + (SELECT COUNT(*) FROM transactions WHERE category_id = ?) + (SELECT COUNT(*) FROM split_lines WHERE category_id = ?)
                """, arguments: [id, id, id, id]) ?? 0
            if uses > 0 { throw CoinboxError.hasHistory("category \(id) is used by assignments, a target or transactions; remove those first") }
            try db.execute(sql: "DELETE FROM categories WHERE id = ?", arguments: [id])
            return .putCategory(previous)
        case let .putAssignment(a):
            guard MonthKey(a.month) != nil else { throw CoinboxError.invalid("month must look like 2026-01") }
            guard let c = try Store.category(a.categoryID, db) else { throw CoinboxError.notFound("category \(a.categoryID)") }
            switch c.kind {
            case .normal, .cardPayment: break
            case .readyToAssign, .cardInterest: throw CoinboxError.invalid("\(c.name) can't be assigned money")
            }
            let previous = try Store.assignment(a.categoryID, a.month, db)
            try Store.writeAssignment(a, db)
            return previous.map(Op.putAssignment) ?? .deleteAssignment(categoryID: a.categoryID, month: a.month)
        case let .deleteAssignment(categoryID, month):
            guard let previous = try Store.assignment(categoryID, month, db) else { throw CoinboxError.notFound("assignment \(categoryID) \(month)") }
            try db.execute(sql: "DELETE FROM assignments WHERE category_id = ? AND month = ?", arguments: [categoryID, month])
            return .putAssignment(previous)
        case let .putTarget(t):
            guard try Store.category(t.categoryID, db) != nil else { throw CoinboxError.notFound("category \(t.categoryID)") }
            let previous = try Store.target(t.categoryID, db)
            try Store.writeTarget(t, db)
            return previous.map(Op.putTarget) ?? .deleteTarget(categoryID: t.categoryID)
        case let .deleteTarget(categoryID):
            guard let previous = try Store.target(categoryID, db) else { throw CoinboxError.notFound("target \(categoryID)") }
            try db.execute(sql: "DELETE FROM targets WHERE category_id = ?", arguments: [categoryID])
            return .putTarget(previous)
        default:
            preconditionFailure("\(op) is not handled by applyBudget")
        }
    }

    /// Card terms, Amazon links, subscription decisions and new-card updates.
    private static func applyCard(_ op: Op, _ db: Database) throws -> Op {
        switch op {
        case let .putCardTerms(t):
            guard let a = try Store.account(t.accountID, db), a.kind == .creditCard else { throw CoinboxError.invalid("card terms belong to a credit card account") }
            guard t.aprBasisPoints >= 0, t.minimumPayment >= 0 else { throw CoinboxError.invalid("the rate and minimum can't be negative") }
            let previous = try Store.cardTerms(t.accountID, db)
            try db.execute(sql: "INSERT OR REPLACE INTO card_terms (account_id, apr_basis_points, minimum_payment, is_estimate) VALUES (?, ?, ?, ?)",
                           arguments: [t.accountID, t.aprBasisPoints, t.minimumPayment, t.isEstimate])
            return previous.map(Op.putCardTerms) ?? .deleteCardTerms(accountID: t.accountID)
        case let .deleteCardTerms(id):
            guard let previous = try Store.cardTerms(id, db) else { throw CoinboxError.notFound("card terms \(id)") }
            try db.execute(sql: "DELETE FROM card_terms WHERE account_id = ?", arguments: [id])
            return .putCardTerms(previous)
        case let .putAmazonLink(l):
            guard try Store.transaction(l.transactionID, db) != nil else { throw CoinboxError.notFound("transaction \(l.transactionID)") }
            let previous = try Store.amazonLink(l.transactionID, db)
            try db.execute(sql: "INSERT OR REPLACE INTO amazon_links (transaction_id, body) VALUES (?, ?)", arguments: [l.transactionID, try json(l)])
            return previous.map(Op.putAmazonLink) ?? .deleteAmazonLink(transactionID: l.transactionID)
        case let .deleteAmazonLink(id):
            guard let previous = try Store.amazonLink(id, db) else { throw CoinboxError.notFound("amazon link \(id)") }
            try db.execute(sql: "DELETE FROM amazon_links WHERE transaction_id = ?", arguments: [id])
            return .putAmazonLink(previous)
        case let .putSubscriptionMark(m):
            if m.key.hasPrefix(SubscriptionMark.rawPrefix) {
                guard m.key.count > SubscriptionMark.rawPrefix.count else { throw CoinboxError.invalid("a raw subscription key needs the bank's payee text after raw:") }
            } else if try Store.payee(m.key, db) == nil { throw CoinboxError.notFound("payee \(m.key)") }
            let previous = try Store.subscriptionMark(m.key, db)
            try db.execute(sql: "INSERT OR REPLACE INTO subscription_marks (key, decision) VALUES (?, ?)", arguments: [m.key, m.decision.rawValue])
            return previous.map(Op.putSubscriptionMark) ?? .deleteSubscriptionMark(key: m.key)
        case let .deleteSubscriptionMark(key):
            guard let previous = try Store.subscriptionMark(key, db) else { throw CoinboxError.notFound("subscription decision for \(key)") }
            try db.execute(sql: "DELETE FROM subscription_marks WHERE key = ?", arguments: [key])
            return .putSubscriptionMark(previous)
        case let .putCardUpdate(u):
            guard try Store.account(u.accountID, db) != nil else { throw CoinboxError.notFound("account \(u.accountID)") }
            guard MonthKey.isValidDate(u.updatedOn) else { throw CoinboxError.invalid("the date must look like 2026-01-31") }
            guard !u.key.isEmpty, u.key != SubscriptionMark.rawPrefix else { throw CoinboxError.invalid("a new-card update needs the subscription's key") }
            let previous = try Store.cardUpdate(accountID: u.accountID, key: u.key, db)
            try db.execute(sql: "INSERT OR REPLACE INTO card_updates (account_id, key, updated_on) VALUES (?, ?, ?)", arguments: [u.accountID, u.key, u.updatedOn])
            return previous.map(Op.putCardUpdate) ?? .deleteCardUpdate(accountID: u.accountID, key: u.key)
        case let .deleteCardUpdate(accountID, key):
            guard let previous = try Store.cardUpdate(accountID: accountID, key: key, db) else { throw CoinboxError.notFound("new-card update for \(key)") }
            try db.execute(sql: "DELETE FROM card_updates WHERE account_id = ? AND key = ?", arguments: [accountID, key])
            return .putCardUpdate(previous)
        default:
            preconditionFailure("\(op) is not handled by applyCard")
        }
    }

    /// Incomes and the forecast.
    private static func applyPlan(_ op: Op, _ db: Database) throws -> Op {
        switch op {
        case let .putIncome(i):
            try Store.validate(i, db)
            let previous = try Store.income(i.id, db)
            try db.execute(sql: "INSERT OR REPLACE INTO incomes (id, body) VALUES (?, ?)", arguments: [i.id, try json(i)])
            return previous.map(Op.putIncome) ?? .deleteIncome(id: i.id)
        case let .deleteIncome(id):
            guard let previous = try Store.income(id, db) else { throw CoinboxError.notFound("income \(id)") }
            try db.execute(sql: "DELETE FROM incomes WHERE id = ?", arguments: [id])
            return .putIncome(previous)
        case let .putForecastSettings(s):
            try Store.validate(s, db)
            return try putForecast("settings", s, db).map(Op.putForecastSettings) ?? .deleteForecastSettings
        case .deleteForecastSettings:
            let previous: ForecastSettings? = try Store.forecastValue("settings", db)
            try db.execute(sql: "DELETE FROM forecast WHERE key = 'settings'")
            return previous.map(Op.putForecastSettings) ?? .deleteForecastSettings
        case let .putForecastBaseline(b):
            guard MonthKey.isValidDate(b.setOn) else { throw CoinboxError.invalid("the plan's date must look like 2026-01-31") }
            return try putForecast("baseline", b, db).map(Op.putForecastBaseline) ?? .deleteForecastBaseline
        case .deleteForecastBaseline:
            guard let previous: ForecastBaseline = try Store.forecastValue("baseline", db) else { throw CoinboxError.notFound("forecast plan") }
            try db.execute(sql: "DELETE FROM forecast WHERE key = 'baseline'")
            return .putForecastBaseline(previous)
        default:
            preconditionFailure("\(op) is not handled by applyPlan")
        }
    }

    /// Refuses a transaction the budget math can't make sense of.
    static func validate(_ t: Transaction, in db: Database) throws {
        guard MonthKey.isValidDate(t.date) else { throw CoinboxError.invalid("date must look like 2026-01-31") }
        guard try Store.account(t.accountID, db) != nil else { throw CoinboxError.notFound("account \(t.accountID)") }
        if let p = t.payeeID, try Store.payee(p, db) == nil { throw CoinboxError.notFound("payee \(p)") }
        func check(categoryID: String, amount: Milliunits) throws {
            guard let c = try Store.category(categoryID, db) else { throw CoinboxError.notFound("category \(categoryID)") }
            if c.kind == .readyToAssign && amount < 0 { throw CoinboxError.invalid("an outflow can't be categorized to Ready to Assign") }
        }
        if t.splits.isEmpty {
            if let c = t.categoryID { try check(categoryID: c, amount: t.amount) }
        } else {
            guard t.splits.count >= 2 else { throw CoinboxError.invalid("a split needs at least two lines") }
            guard t.categoryID == nil else { throw CoinboxError.invalid("a split transaction has no category of its own") }
            guard t.splits.reduce(0, { $0 + $1.amount }) == t.amount else { throw CoinboxError.invalid("split lines must add up to the transaction amount") }
            for s in t.splits { try check(categoryID: s.categoryID, amount: s.amount) }
        }
    }

    /// Writes one forecast value and returns the one it replaced.
    private static func putForecast<T: Codable>(_ key: String, _ value: T, _ db: Database) throws -> T? {
        let previous: T? = try Store.forecastValue(key, db)
        try db.execute(sql: "INSERT OR REPLACE INTO forecast (key, body) VALUES (?, ?)", arguments: [key, try json(value)])
        return previous
    }
}
