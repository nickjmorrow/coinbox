import Foundation
import GRDB

/// A note that a subscription now has an account's new card details (after the card was replaced).
/// Coinbox only knows accounts, not which physical card paid, so this is recorded per account.
public struct CardUpdate: Codable, Sendable, Equatable {
    public var accountID: String
    /// The subscription's key: a payee id, or `raw:…` for bank text with no payee.
    public var key: String
    /// "YYYY-MM-DD".
    public var updatedOn: String

    public init(accountID: String, key: String, updatedOn: String) { self.accountID = accountID; self.key = key; self.updatedOn = updatedOn }
}

public struct CardChecklistItem: Codable, Sendable, Equatable {
    public var subscription: Subscription
    /// When it was marked as having the new card, if it was.
    public var updatedOn: String?
    /// It charged this account after being marked updated, so the new card works there.
    public var chargedSinceUpdate: Bool
}

/// What to work through when an account's card is replaced: the subscriptions still charging it, the ones whose charges
/// moved to another account recently, and the ones that ended.
public struct CardChecklist: Codable, Sendable, Equatable {
    public var accountID: String
    public var accountName: String
    public var asOf: String
    /// Still charging this account: not yet updated first (soonest charge first), then the updated ones.
    public var active: [CardChecklistItem]
    public var updatedCount: Int
    /// What the active ones cost a month.
    public var monthlyTotal: Milliunits
    /// Used to charge this account and recently moved to another (`accountID` is where they charge now).
    public var movedAway: [Subscription]
    /// Charged this account in the last year and stopped, or marked to cancel.
    public var ended: [Subscription]
}

/// An account with subscriptions on it, for choosing which card to check.
public struct CardSummary: Codable, Sendable, Equatable {
    public var accountID: String
    public var accountName: String
    public var kind: AccountKind
    public var active: Int
    public var updated: Int
}

enum CardChecklistBuilder {
    /// Ended subscriptions older than this are left off.
    static let endedWithinDays = 365

    static func summaries(report: SubscriptionReport, accounts: [Account], updates: [CardUpdate]) -> [CardSummary] {
        accounts.filter { !$0.closed }.compactMap { a in
            let list = checklist(account: a, report: report, updates: updates)
            guard !list.active.isEmpty else { return nil }
            return CardSummary(accountID: a.id, accountName: a.name, kind: a.kind, active: list.active.count, updated: list.updatedCount)
        }
        .sorted { ($0.active, $1.accountName) > ($1.active, $0.accountName) }
    }

    static func checklist(account: Account, report: SubscriptionReport, updates: [CardUpdate]) -> CardChecklist {
        let updated = Dictionary(updates.filter { $0.accountID == account.id }.map { ($0.key, $0.updatedOn) }, uniquingKeysWith: max)
        let today = MonthKey.dayNumber(report.asOf) ?? 0
        let here = report.subscriptions.filter { $0.accountID == account.id }
        let active = here.filter { $0.state == .active }.map { s in
            let on = updated[s.key]
            return CardChecklistItem(subscription: s, updatedOn: on, chargedSinceUpdate: on.map { s.lastDate > $0 } ?? false)
        }
        .sorted { ($0.updatedOn != nil ? 1 : 0, $0.subscription.nextExpected, $0.subscription.payee) < ($1.updatedOn != nil ? 1 : 0, $1.subscription.nextExpected, $1.subscription.payee) }
        let ended = here.filter { s in
            [.stopped, .cancelled, .cancelling].contains(s.state) && today - (MonthKey.dayNumber(s.lastDate) ?? 0) <= endedWithinDays
        }
        .sorted { $0.lastDate > $1.lastDate }
        let movedAway = report.subscriptions.filter { $0.movedFromAccountID == account.id && $0.state == .active }
        return CardChecklist(accountID: account.id, accountName: account.name, asOf: report.asOf, active: active,
                             updatedCount: active.filter { $0.updatedOn != nil }.count,
                             monthlyTotal: active.reduce(0) { $0 + $1.subscription.monthlyCost }, movedAway: movedAway, ended: ended)
    }
}

extension Store {
    static func cardUpdate(accountID: String, key: String, _ db: Database) throws -> CardUpdate? {
        try Row.fetchOne(db, sql: "SELECT * FROM card_updates WHERE account_id = ? AND key = ?", arguments: [accountID, key]).map(decodeCardUpdate)
    }
    static func decodeCardUpdate(_ row: Row) -> CardUpdate {
        CardUpdate(accountID: row["account_id"], key: row["key"], updatedOn: row["updated_on"])
    }
}

extension Coinbox {
    public func cardUpdates() throws -> [CardUpdate] {
        try db.read { try Row.fetchAll($0, sql: "SELECT * FROM card_updates ORDER BY account_id, key").map(Store.decodeCardUpdate) }
    }

    /// Open accounts with subscriptions still charging them, most first.
    public func cardSummaries(asOf: String) throws -> [CardSummary] {
        CardChecklistBuilder.summaries(report: try subscriptions(asOf: asOf), accounts: try accounts(), updates: try cardUpdates())
    }

    /// The subscriptions on one account, as a checklist for replacing its card.
    public func cardChecklist(accountID: String, asOf: String) throws -> CardChecklist {
        guard let account = try accounts().first(where: { $0.id == accountID }) else { throw CoinboxError.notFound("account \(accountID)") }
        return CardChecklistBuilder.checklist(account: account, report: try subscriptions(asOf: asOf), updates: try cardUpdates())
    }

    /// The ops that clear every "updated" mark on an account, to start over after the next card replacement.
    public func clearCardUpdatesOps(accountID: String) throws -> [Op] {
        try cardUpdates().filter { $0.accountID == accountID }.map { .deleteCardUpdate(accountID: $0.accountID, key: $0.key) }
    }
}
