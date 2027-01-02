import Foundation

/// A goal of your own, funded after the standard steps in the order the goals are listed.
public struct ForecastGoal: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var amount: Milliunits
    /// When you'd like it by, "YYYY-MM-DD". It doesn't change the order; the plan says whether it makes it.
    public var due: String?
    /// A tracking account the money moves into; nil keeps it as cash with the emergency fund.
    public var accountID: String?

    public init(id: String = UUID().uuidString.lowercased(), name: String, amount: Milliunits, due: String? = nil, accountID: String? = nil) {
        self.id = id; self.name = name; self.amount = amount; self.due = due; self.accountID = accountID
    }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString.lowercased(), name: try c.decode(String.self, forKey: .name),
                  amount: try c.decode(Milliunits.self, forKey: .amount), due: try c.decodeIfPresent(String.self, forKey: .due),
                  accountID: try c.decodeIfPresent(String.self, forKey: .accountID))
    }
}

/// The thresholds the forecast's steps use. Each default is the published value docs/forecast-rules.md cites.
public struct ForecastSettings: Codable, Sendable, Equatable {
    public var starterFundFloor: Milliunits = 1_000_000
    public var starterFundMonths: Int = 1
    public var highInterestAPRBasisPoints: Int = 1000
    public var emergencyFundMonths: Int = 3
    /// A set size for the full emergency fund; nil sizes it in months of costs.
    public var emergencyFundAmount: Milliunits?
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
    public var spendingBasis: SpendingBasis = .automatic
    public var goals: [ForecastGoal] = []

    public init() {}

    /// Lenient: every field is optional and falls back to its default.
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init()
        starterFundFloor = try c.decodeIfPresent(Milliunits.self, forKey: .starterFundFloor) ?? starterFundFloor
        starterFundMonths = try c.decodeIfPresent(Int.self, forKey: .starterFundMonths) ?? starterFundMonths
        highInterestAPRBasisPoints = try c.decodeIfPresent(Int.self, forKey: .highInterestAPRBasisPoints) ?? highInterestAPRBasisPoints
        emergencyFundMonths = try c.decodeIfPresent(Int.self, forKey: .emergencyFundMonths) ?? emergencyFundMonths
        emergencyFundAmount = try c.decodeIfPresent(Milliunits.self, forKey: .emergencyFundAmount)
        iraAnnualLimit = try c.decodeIfPresent(Milliunits.self, forKey: .iraAnnualLimit) ?? iraAnnualLimit
        hsaAnnualLimit = try c.decodeIfPresent(Milliunits.self, forKey: .hsaAnnualLimit) ?? hsaAnnualLimit
        retirementPlanAnnualLimit = try c.decodeIfPresent(Milliunits.self, forKey: .retirementPlanAnnualLimit) ?? retirementPlanAnnualLimit
        retirementSavingsRateBasisPoints = try c.decodeIfPresent(Int.self, forKey: .retirementSavingsRateBasisPoints) ?? retirementSavingsRateBasisPoints
        reservedCash = try c.decodeIfPresent(Milliunits.self, forKey: .reservedCash) ?? reservedCash
        emergencyAccountID = try c.decodeIfPresent(String.self, forKey: .emergencyAccountID)
        iraAccountID = try c.decodeIfPresent(String.self, forKey: .iraAccountID)
        hsaAccountID = try c.decodeIfPresent(String.self, forKey: .hsaAccountID)
        spendingBasis = try c.decodeIfPresent(SpendingBasis.self, forKey: .spendingBasis) ?? spendingBasis
        goals = try c.decodeIfPresent([ForecastGoal].self, forKey: .goals) ?? goals
    }

    /// The sources' values again. Goals and the account and spending choices are yours, not thresholds, so they stay.
    public func resettingThresholds() -> ForecastSettings {
        var s = ForecastSettings()
        s.emergencyAccountID = emergencyAccountID; s.iraAccountID = iraAccountID; s.hsaAccountID = hsaAccountID
        s.spendingBasis = spendingBasis; s.goals = goals
        return s
    }
}

/// The published value for one setting, what the sources' range is, and where it comes from. Rules of thumb, not advice.
public struct ForecastSuggestion: Codable, Sendable, Equatable {
    /// The `ForecastSettings` property it suggests.
    public var key: String
    /// Milliunits, months or basis points, like the setting.
    public var value: Int64
    /// The range the sources give and what pushes toward each end, in one line.
    public var note: String
    public var source: String

    public static let all: [ForecastSuggestion] = {
        let s = ForecastSettings()
        return [
            ForecastSuggestion(key: "starterFundFloor", value: s.starterFundFloor, note: "$1,000 or one month of costs, whichever is more.", source: "r/personalfinance flowchart"),
            ForecastSuggestion(key: "starterFundMonths", value: Int64(s.starterFundMonths), note: "One month of costs; some orders only ask for next month's bills.",
                               source: "r/personalfinance flowchart, Bogleheads"),
            ForecastSuggestion(key: "emergencyFundMonths", value: Int64(s.emergencyFundMonths),
                               note: "3 to 6 months. Toward 3 with stable job prospects; 6 to 12 without.",
                               source: "r/personalfinance and r/financialindependence flowcharts, Money Guy"),
            ForecastSuggestion(key: "highInterestAPRBasisPoints", value: Int64(s.highInterestAPRBasisPoints),
                               note: "10% to 15%. A lower cutoff pays off more debt before saving.", source: "r/personalfinance and r/financialindependence flowcharts"),
            ForecastSuggestion(key: "iraAnnualLimit", value: s.iraAnnualLimit, note: "The IRS limit for 2027. Any smaller amount is yours to choose.", source: "IRS"),
            ForecastSuggestion(key: "hsaAnnualLimit", value: s.hsaAnnualLimit, note: "The 2027 self-only limit; $9,000 for family coverage.", source: "IRS Rev. Proc. 2026-24"),
            ForecastSuggestion(key: "retirementPlanAnnualLimit", value: s.retirementPlanAnnualLimit, note: "The most you can put in from pay in 2027.", source: "IRS"),
            ForecastSuggestion(key: "retirementSavingsRateBasisPoints", value: Int64(s.retirementSavingsRateBasisPoints),
                               note: "At least 15% of pay before tax, counting the employer's share; some guides say 25%.", source: "Fidelity, Money Guy"),
        ]
    }()

    public static func forKey(_ key: String) -> ForecastSuggestion? { all.first { $0.key == key } }
}
