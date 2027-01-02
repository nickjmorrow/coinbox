import ArgumentParser
import CoinboxCore
import Foundation

struct ForecastGroup: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "forecast", abstract: "Every account projected paycheck by paycheck under the steps in docs/forecast-rules.md.",
                                                    subcommands: [Show.self, Settings.self, ResetSettings.self, SetPlan.self, ClearPlan.self, Drift.self], defaultSubcommand: Show.self)

    static func date(_ s: String?) throws -> String {
        let d = s ?? MonthKey.today()
        guard MonthKey.isValidDate(d) else { throw CoinboxError.invalid("dates must look like 2026-01-31") }
        return d
    }

    struct Show: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "The projection: steps, account lines, paychecks and warnings.")
        @OptionGroup var global: GlobalOptions
        @Option(help: "Start day, YYYY-MM-DD (default today).") var from: String?
        @Option(help: "Months to project (default 12).") var months = 12
        func run() throws { try Output.json(try global.open().forecast(from: try ForecastGroup.date(from), months: months)) }
    }

    struct Settings: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Show the forecast's thresholds, or change some with --json (keys given replace those settings; null clears an account).")
        @OptionGroup var global: GlobalOptions
        @Option var json: String?
        func run() throws {
            let c = try global.open()
            guard let json else { return try Output.json(try c.forecastSettings()) }
            guard let changes = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { throw CoinboxError.invalid("--json must be a JSON object") }
            var merged = try JSONSerialization.jsonObject(with: JSONEncoder().encode(try c.forecastSettings())) as? [String: Any] ?? [:]
            for (k, v) in changes { merged[k] = v is NSNull ? nil : v }
            let settings = try decodeJSON(ForecastSettings.self, String(decoding: try JSONSerialization.data(withJSONObject: merged), as: UTF8.self))
            try c.perform([.putForecastSettings(settings)], author: global.author)
            try Output.json(settings)
        }
    }

    struct ResetSettings: ParsableCommand {
        static let configuration = CommandConfiguration(commandName: "reset-settings", abstract: "Put every threshold back to the sources' defaults. Your goals and account choices stay.")
        @OptionGroup var global: GlobalOptions
        func run() throws {
            let c = try global.open()
            try c.perform([.putForecastSettings(try c.forecastSettings().resettingThresholds())], author: global.author)
            try Output.json(try c.forecastSettings())
        }
    }

    struct SetPlan: ParsableCommand {
        static let configuration = CommandConfiguration(commandName: "set-plan", abstract: "Save the projection as it stands as the plan to compare actual balances against.")
        @OptionGroup var global: GlobalOptions
        @Option(help: "Start day, YYYY-MM-DD (default today).") var from: String?
        @Option(help: "Months to project (default 12).") var months = 12
        func run() throws {
            let c = try global.open()
            let start = try ForecastGroup.date(from)
            let plan = ForecastBaseline(setOn: start, accounts: try c.forecast(from: start, months: months).accounts)
            try c.perform([.putForecastBaseline(plan)], author: global.author)
            try Output.json(["setOn": plan.setOn, "through": plan.accounts.first?.points.last?.date ?? plan.setOn])
        }
    }

    struct ClearPlan: ParsableCommand {
        static let configuration = CommandConfiguration(commandName: "clear-plan", abstract: "Forget the saved plan.")
        @OptionGroup var global: GlobalOptions
        func run() throws { try global.open().perform([.deleteForecastBaseline], author: global.author); try Output.json(["cleared": true]) }
    }

    struct Drift: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "The saved plan against actual balances at each plan date up to --as-of (default today).")
        @OptionGroup var global: GlobalOptions
        @Option(name: .customLong("as-of"), help: "YYYY-MM-DD.") var asOf: String?
        func run() throws {
            guard let drift = try global.open().forecastDrift(asOf: try ForecastGroup.date(asOf)) else { throw CoinboxError.notFound("forecast plan (save one with forecast set-plan)") }
            try Output.json(drift)
        }
    }
}
