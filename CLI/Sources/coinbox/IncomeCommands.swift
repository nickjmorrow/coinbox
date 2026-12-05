import ArgumentParser
import CoinboxCore
import Foundation

struct IncomeGroup: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "income", abstract: "Regular pay: take-home per paycheck, how often, the next payday and what comes out before it lands.",
                                                    subcommands: [List.self, Get.self, Put.self, Delete.self, Paydays.self])

    struct List: ParsableCommand {
        @OptionGroup var global: GlobalOptions
        func run() throws { try Output.json(try global.open().incomes()) }
    }
    struct Get: ParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Argument var id: String
        func run() throws {
            guard let i = try global.open().income(id: id) else { throw CoinboxError.notFound("income \(id)") }
            try Output.json(i)
        }
    }
    struct Put: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Create or replace one income from JSON: name, netPay, cadence, nextPayDate, id?, grossPay?, depositAccountID?, deductions?. Amounts are milliunits per paycheck.")
        @OptionGroup var global: GlobalOptions
        @Option var json: String
        func run() throws {
            let i = try decodeJSON(Income.self, json)
            try global.open().perform([.putIncome(i)], author: global.author)
            try Output.json(i)
        }
    }
    struct Delete: ParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Argument var id: String
        func run() throws { try global.open().perform([.deleteIncome(id: id)], author: global.author); try Output.json(["deleted": id]) }
    }
    struct Paydays: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "The paydays of one income between two dates (default: today through a year from today).")
        @OptionGroup var global: GlobalOptions
        @Argument var id: String
        @Option(help: "First day, YYYY-MM-DD.") var from: String?
        @Option(help: "Last day, YYYY-MM-DD.") var through: String?
        func run() throws {
            guard let i = try global.open().income(id: id) else { throw CoinboxError.notFound("income \(id)") }
            let today = ISO8601DateFormatter().string(from: Date()).prefix(10).description
            let start = from ?? today
            guard MonthKey.isValidDate(start), let n = MonthKey.dayNumber(start) else { throw CoinboxError.invalid("dates must look like 2026-01-31") }
            let end = through ?? MonthKey.date(dayNumber: n + 365)
            guard MonthKey.isValidDate(end) else { throw CoinboxError.invalid("dates must look like 2026-01-31") }
            try Output.json(i.payDates(from: start, through: end))
        }
    }
}
