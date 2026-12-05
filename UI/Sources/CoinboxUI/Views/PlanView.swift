#if os(macOS)
import CoinboxCore
import SharedUI
import SwiftUI

struct PlanView: View {
    @Environment(AppModel.self) private var model
    @State private var showHistory = false
    @State private var editing: CoinboxCore.Category?
    @State private var addingTo: CategoryGroup?
    @State private var addingGroup = false
    @State private var note = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(ThemeColor.line)
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(model.planGroups, id: \.group.id) { entry in
                        Section {
                            ForEach(entry.categories, id: \.id) { cat in
                                CategoryRow(category: cat, edit: { editing = cat })
                            }
                            if entry.group.id != CategoryGroup.cardPaymentsID {
                                Button { addingTo = entry.group } label: { Label("Add category", systemImage: "plus") }.buttonStyle(.plain).textRole(.secondary).foregroundStyle(ThemeColor.dim)
                                    .padding(.horizontal, Space.l).padding(.vertical, Space.s).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        } header: { groupHeader(entry.group, entry.categories) }
                    }
                    Button { addingGroup = true } label: { Label("Add category group", systemImage: "plus.rectangle.on.rectangle") }.buttonStyle(.plain).foregroundStyle(ThemeColor.accent).padding(Space.l)
                }
            }
        }
        .screenSurface()
        .sheet(item: $editing) { CategorySheet(category: $0).sharedTheme(.coinbox) }
        .sheet(item: $addingTo) { g in NameSheet(title: "New category in \(g.name)") { model.addCategory($0, in: g.id) }.sharedTheme(.coinbox) }
        .sheet(isPresented: $addingGroup) { NameSheet(title: "New category group") { model.addGroup($0) }.sharedTheme(.coinbox) }
        .sheet(isPresented: $showHistory) { MoneyMovesSheet().sharedTheme(.coinbox) }
        .onAppear { note = model.monthNote }
        .onChange(of: model.month) { _, _ in note = model.monthNote }
        .onChange(of: model.monthNote) { _, new in if new != note { note = new } }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.l) {
                HStack(spacing: Space.xs) {
                    Button { model.month = model.month.previous } label: { Image(systemName: "chevron.left") }.buttonStyle(.borderless)
                    Text(model.month.title).textRole(.title).frame(minWidth: 170)
                    Button { model.month = model.month.next } label: { Image(systemName: "chevron.right") }.buttonStyle(.borderless)
                    if model.month != MonthKey.current() { Button("Today") { model.month = MonthKey.current() }.buttonStyle(.borderless).foregroundStyle(ThemeColor.accent) }
                }
                Spacer()
                runwayView
                rtaView
            }.padding(.horizontal, Space.l)
            HStack(spacing: Space.m) {
                TextField("Note for \(model.month.title)", text: $note).textFieldStyle(.plain).padding(Space.s).background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(ThemeColor.field))
                    .onSubmit { model.setMonthNote(month: model.month.string, text: note) }
                Button("Auto-assign underfunded") { model.autoAssign() }.buttonStyle(.bordered)
                Button("Money moves") { showHistory = true }.buttonStyle(.bordered)
            }.padding(.horizontal, Space.l)
            HStack {
                Text("").frame(maxWidth: .infinity, alignment: .leading)
                Text("Assigned").frame(width: 110, alignment: .trailing)
                Text("Activity").frame(width: 110, alignment: .trailing)
                Text("Available").frame(width: 120, alignment: .trailing)
            }.textRole(.columnHeader).foregroundStyle(ThemeColor.dim).padding(.horizontal, Space.l)
        }
        .padding(.top, Space.l).background(ThemeColor.bar)
    }

    private var rtaView: some View {
        let rta = model.summary.readyToAssign
        return VStack(alignment: .trailing, spacing: Space.xxs) {
            AmountPill(text: Money.format(rta), fill: rta < 0 ? ThemeColor.danger : rta == 0 ? ThemeColor.raised : ThemeColor.done, foreground: rta == 0 ? ThemeColor.dim : ThemeColor.onAccent)
            Text(rta < 0 ? "Overassigned" : "Ready to Assign").textRole(.caption).foregroundStyle(rta < 0 ? ThemeColor.danger : ThemeColor.dim)
        }
    }

    private var runwayView: some View {
        VStack(alignment: .trailing, spacing: Space.xxs) {
            Text(model.runway.months.map { String(format: "%.1f months", $0) } ?? "No targets yet").textRole(.figure).fontWeight(.semibold)
            Text("Runway · \(Money.format(model.runway.costToBeMe)) a month to be me").textRole(.caption).foregroundStyle(ThemeColor.dim)
        }
        .help("Cash in your on-budget cash accounts divided by what your targets say a month costs.")
    }

    private func groupHeader(_ g: CategoryGroup, _ cats: [CoinboxCore.Category]) -> some View {
        let sums = cats.compactMap { model.summary.categories[$0.id] }
        return HStack {
            Text(g.name).textRole(.headline).frame(maxWidth: .infinity, alignment: .leading)
            Text(Money.format(sums.reduce(0) { $0 + $1.assigned })).frame(width: 110, alignment: .trailing)
            Text(Money.format(sums.reduce(0) { $0 + $1.activity })).frame(width: 110, alignment: .trailing)
            Text(Money.format(sums.reduce(0) { $0 + $1.available })).frame(width: 120, alignment: .trailing)
        }
        .font(.subheadline).monospacedDigit().foregroundStyle(ThemeColor.dim).padding(.horizontal, Space.l).padding(.vertical, Space.s).background(ThemeColor.card)
    }
}

struct CategoryRow: View {
    @Environment(AppModel.self) private var model
    let category: CoinboxCore.Category
    let edit: () -> Void
    @State private var assignedText = ""
    @State private var showMove = false
    @State private var showActivity = false
    @FocusState private var focused: Bool

    private var m: CategoryMonth { model.summary.categories[category.id] ?? CategoryMonth() }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.s) {
                    Text(category.name).lineLimit(1)
                    if category.note?.isEmpty == false { Image(systemName: "note.text").textRole(.caption).foregroundStyle(ThemeColor.dim).help(category.note ?? "") }
                    if case .cardPayment = category.kind, m.underfunded > 0 { Text("underfunded \(Money.format(m.underfunded))").textRole(.caption).foregroundStyle(ThemeColor.warning) }
                    else if m.underfunded > 0 { Text("needs \(Money.format(m.underfunded))").textRole(.caption).foregroundStyle(ThemeColor.warning) }
                }
                if let p = progress { ProgressView(value: p).tint(p >= 1 ? ThemeColor.done : ThemeColor.accent).frame(maxWidth: 220) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            TextField("0.00", text: $assignedText).textFieldStyle(.plain).multilineTextAlignment(.trailing).textRole(.figure).padding(.vertical, Space.xs).padding(.horizontal, Space.s)
                .background(RoundedRectangle(cornerRadius: Radius.small, style: .continuous).fill(ThemeColor.field.opacity(focused ? 1 : 0))).frame(width: 110).focused($focused)
                .onSubmit { commit() }
                .onChange(of: focused) { _, now in if !now { commit() } }
                .disabled(category.kind == .cardInterest)
            Button { showActivity = true } label: { Text(Money.format(m.activity)).textRole(.figure).foregroundStyle(m.activity == 0 ? ThemeColor.faint : ThemeColor.text) }
                .buttonStyle(.plain).frame(width: 110, alignment: .trailing)
                .popover(isPresented: $showActivity) { ActivityList(category: category).sharedTheme(.coinbox) }
            Button { if category.kind != .cardInterest { showMove = true } } label: { availablePill }
                .buttonStyle(.plain).frame(width: 120, alignment: .trailing)
                .popover(isPresented: $showMove) { MoveMoneySheet(from: category).sharedTheme(.coinbox) }
        }
        .padding(.horizontal, Space.l).padding(.vertical, Space.s)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Edit…", action: edit)
            Button("Move up") { model.move(category, by: -1) }
            Button("Move down") { model.move(category, by: 1) }
            Button(category.hidden ? "Show" : "Hide") { var c = category; c.hidden.toggle(); model.update(c) }
        }
        .onAppear { sync() }
        .onChange(of: m.assigned) { _, _ in if !focused { sync() } }
        .onChange(of: model.month) { _, _ in sync() }
    }

    private func sync() { assignedText = m.assigned == 0 ? "" : Fmt.edit(m.assigned) }

    private func commit() {
        let value = Fmt.parse(assignedText) ?? m.assigned
        if value != m.assigned { model.setAssigned(category.id, value) }
        sync()
    }

    @ViewBuilder private var availablePill: some View {
        if category.kind == .cardInterest { Text("").frame(width: 1) }
        else if m.cashOverspent > 0 { AmountPill(text: Money.format(m.available), fill: ThemeColor.danger) }
        else if m.creditOverspent > 0 { AmountPill(text: Money.format(m.available), fill: ThemeColor.warning) }
        else if m.available > 0 { AmountPill(text: Money.format(m.available), fill: ThemeColor.done) }
        else { AmountPill(text: Money.format(m.available), fill: ThemeColor.raised, foreground: ThemeColor.dim) }
    }

    private var progress: Double? {
        if case .cardPayment = category.kind {
            let total = m.available + m.underfunded
            return total > 0 ? Double(m.available) / Double(total) : nil
        }
        guard let t = model.targets[category.id] else { return nil }
        let needed = TargetMath.needed(t, in: model.month, carryover: m.carryover)
        guard needed > 0 else { return 1 }
        return min(1, max(0, Double(m.assigned) / Double(needed)))
    }
}

struct ActivityList: View {
    @Environment(AppModel.self) private var model
    let category: CoinboxCore.Category
    var body: some View {
        let txs = model.transactions(TransactionFilter(categoryID: category.id, from: model.month.firstDay, to: model.month.lastDay))
        VStack(alignment: .leading, spacing: Space.s) {
            Text("\(category.name) in \(model.month.title)").textRole(.headline)
            if txs.isEmpty { Text("No transactions.").foregroundStyle(ThemeColor.dim) }
            ForEach(txs.prefix(40)) { t in
                HStack { Text(Fmt.shortDate(t.date)).frame(width: 52, alignment: .leading); Text(model.payeeName(t.payeeID).isEmpty ? (t.rawPayee ?? "") : model.payeeName(t.payeeID)).lineLimit(1)
                    Spacer(minLength: 20); Text(Money.format(t.splits.first { $0.categoryID == category.id }?.amount ?? t.amount)).textRole(.figure)
                }.textRole(.secondary)
            }
            if category.kind != .normal, case .cardPayment = category.kind { Text("Card spending moves here as it's covered; payments come out.").textRole(.caption).foregroundStyle(ThemeColor.dim) }
        }.padding(Space.l).frame(width: 380)
    }
}

struct MoveMoneySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let from: CoinboxCore.Category
    @State private var to: String?
    @State private var amount = ""

    var body: some View {
        let available = model.summary.categories[from.id]?.available ?? 0
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Move money from \(from.name)").textRole(.headline)
            Text("\(Money.format(available)) available").foregroundStyle(ThemeColor.dim).textRole(.secondary)
            CategoryPicker(title: "To", selection: $to, allowNone: false)
            TextField("Amount", text: $amount, prompt: Text(Fmt.edit(max(0, available)))).multilineTextAlignment(.trailing)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Move") {
                    if let to, let v = Fmt.parse(amount.isEmpty ? Fmt.edit(max(0, available)) : amount) { model.moveMoney(from: from.id, to: to, amount: v) }
                    dismiss()
                }.disabled(to == nil).keyboardShortcut(.defaultAction)
            }
        }.padding(Space.l).frame(width: 340)
    }
}

struct NameSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let save: (String) -> Void
    @State private var name = ""
    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text(title).textRole(.headline)
            TextField("Name", text: $name).onSubmit(done)
            HStack { Spacer(); Button("Cancel") { dismiss() }; Button("Add", action: done).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty).keyboardShortcut(.defaultAction) }
        }.padding(Space.l).frame(width: 340)
    }
    private func done() { let n = name.trimmingCharacters(in: .whitespaces); if !n.isEmpty { save(n); dismiss() } }
}

struct MoneyMovesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack { Text("Money moves in \(model.month.title)").textRole(.title); Spacer(); Button("Done") { dismiss() } }
            if model.moves.isEmpty { Text("Nothing has been assigned or moved this month.").foregroundStyle(ThemeColor.dim) }
            List(model.moves, id: \.changeID) { mv in
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack {
                        Text(Date(timeIntervalSince1970: TimeInterval(mv.createdAt) / 1000).formatted(date: .abbreviated, time: .shortened)).foregroundStyle(ThemeColor.dim)
                        Text("by \(mv.author.rawValue)").foregroundStyle(ThemeColor.dim)
                        if mv.undone { Text("undone").foregroundStyle(ThemeColor.warning) }
                    }.textRole(.caption)
                    ForEach(mv.lines, id: \.self) { l in
                        HStack { Text(model.categoryName(l.categoryID)); Spacer(); Text((l.delta > 0 ? "+" : "") + Money.format(l.delta)).textRole(.figure).foregroundStyle(l.delta < 0 ? ThemeColor.danger : ThemeColor.done) }.textRole(.secondary)
                    }
                }.padding(.vertical, Space.xs).opacity(mv.undone ? 0.5 : 1)
            }.listSurface()
        }.padding(Space.l).frame(width: 520, height: 460)
    }
}

struct CategorySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var category: CoinboxCore.Category
    @State private var note = ""
    @State private var kind = "none"
    @State private var amount = ""
    @State private var weekday = 1
    @State private var day = 1
    @State private var month = 1
    @State private var date = Date()
    @State private var every = 3

    init(category: CoinboxCore.Category) { _category = State(initialValue: category) }

    var body: some View {
        Form {
            TextField("Name", text: $category.name)
            Toggle("Hidden", isOn: $category.hidden)
            TextField("Note", text: $note, axis: .vertical).lineLimit(2...4)
            if category.kind == .normal {
                Section("Target") {
                    Picker("Needs", selection: $kind) {
                        Text("No target").tag("none"); Text("A set amount every month").tag("monthly"); Text("A set amount every week").tag("weekly")
                        Text("Once a year").tag("yearly"); Text("By a date").tag("byDate"); Text("Every few months").tag("every")
                    }
                    if kind != "none" { TextField("Amount", text: $amount).multilineTextAlignment(.trailing) }
                    switch kind {
                    case "monthly": Stepper("On day \(day)", value: $day, in: 1...31)
                    case "weekly": Picker("Weekday", selection: $weekday) { ForEach(1...7, id: \.self) { Text(["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"][$0 - 1]).tag($0) } }
                    case "yearly": Picker("Month", selection: $month) { ForEach(1...12, id: \.self) { Text(MonthKey(year: 2026, month: $0).title.split(separator: " ")[0]).tag($0) } }; Stepper("On day \(day)", value: $day, in: 1...31)
                    case "byDate": DatePicker("Due", selection: $date, displayedComponents: .date)
                    case "every": Stepper("Every \(every) months", value: $every, in: 2...36); DatePicker("Next due", selection: $date, displayedComponents: .date)
                    default: EmptyView()
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") { save(); dismiss() }.keyboardShortcut(.defaultAction).disabled(category.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .formStyle(.grouped).frame(width: 440).padding(Space.l)
        .onAppear { load() }
    }

    private func load() {
        note = category.note ?? ""
        guard let t = model.targets[category.id] else { return }
        amount = Fmt.edit(t.amount)
        switch t.cadence {
        case let .monthly(d): kind = "monthly"; day = d
        case let .weekly(w): kind = "weekly"; weekday = w
        case let .yearly(m, d): kind = "yearly"; month = m; day = d
        case let .byDate(d): kind = "byDate"; date = Fmt.date(d)
        case let .everyMonths(n, d): kind = "every"; every = n; date = Fmt.date(d)
        }
    }

    private func save() {
        category.note = note.isEmpty ? nil : note
        model.update(category)
        guard category.kind == .normal else { return }
        let cadence: Cadence? = {
            switch kind {
            case "monthly": return .monthly(day: day)
            case "weekly": return .weekly(isoWeekday: weekday)
            case "yearly": return .yearly(month: month, day: day)
            case "byDate": return .byDate(Fmt.iso(date))
            case "every": return .everyMonths(n: every, firstDue: Fmt.iso(date))
            default: return nil
            }
        }()
        if let cadence, let v = Fmt.parse(amount), v > 0 { model.setTarget(Target(categoryID: category.id, cadence: cadence, amount: v), for: category.id) }
        else { model.setTarget(nil, for: category.id) }
    }
}
#endif
