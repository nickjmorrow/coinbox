#if os(iOS)
import CoinboxCore
import SharedUI
import SwiftUI

/// The iPhone app: check a category before spending, add a cash spend, approve imports, see balances.
public struct PhoneRootView: View {
    @Environment(AppModel.self) private var model
    @State private var tab = 0
    @State private var adding = false

    public init() {}

    public var body: some View {
        TabView(selection: $tab) {
            Tab("Plan", systemImage: "chart.pie", value: 0) { NavigationStack { PhonePlanView(add: { adding = true }) } }
            Tab("Approve", systemImage: "checkmark.circle", value: 1) { NavigationStack { PhoneApproveView(add: { adding = true }) } }.badge(model.unapprovedCount)
            Tab("Forecast", systemImage: "chart.line.uptrend.xyaxis", value: 3) { NavigationStack { ForecastView().navigationTitle("Forecast") } }
            Tab("Accounts", systemImage: "building.columns", value: 2) { NavigationStack { PhoneAccountsView(add: { adding = true }) } }
        }
        .sheet(isPresented: $adding) { AddTransactionView() }
        .sharedTheme(.coinbox)
        .alert("Something didn't work", isPresented: Binding(get: { model.lastError != nil }, set: { if !$0 { model.lastError = nil } })) {
            Button("OK") { model.lastError = nil }
        } message: { Text(model.lastError ?? "") }
        .refreshable { await model.syncNow() }
    }
}

/// The nav-bar button that opens the add-transaction sheet.
struct AddButton: View {
    let action: () -> Void
    var body: some View { Button(action: action) { Image(systemName: "plus.circle.fill").font(.title2) }.accessibilityLabel("Add transaction") }
}

struct PhonePlanView: View {
    let add: () -> Void
    @Environment(AppModel.self) private var model
    @State private var moving: CoinboxCore.Category?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                readyToAssign
                ForEach(model.planGroups, id: \.group.id) { entry in
                    VStack(alignment: .leading, spacing: Space.s) {
                        SectionLabel(entry.group.name, count: entry.categories.count)
                        RowGroup {
                            ForEach(entry.categories, id: \.id) { c in
                                Button { if c.kind != .cardInterest { moving = c } } label: { PlanRow(category: c) }.buttonStyle(.pressable)
                            }
                        }
                    }
                }
            }.padding(Space.l)
        }
        .screenSurface()
        .navigationTitle(model.month.title)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { Button { model.month = model.month.previous } label: { Image(systemName: "chevron.left") }.accessibilityLabel("Previous month") }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { model.month = model.month.next } label: { Image(systemName: "chevron.right") }.accessibilityLabel("Next month")
                AddButton(action: add)
            }
        }
        .sheet(item: $moving) { PhoneMoveMoneyView(from: $0) }
    }

    private var readyToAssign: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("Ready to Assign").textRole(.label).foregroundStyle(ThemeColor.dim)
                Text(Money.format(model.summary.readyToAssign)).textRole(.figureLarge)
                    .foregroundStyle(model.summary.readyToAssign < 0 ? ThemeColor.danger : ThemeColor.done).lineLimit(1).minimumScaleFactor(0.5)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: Space.xxs) {
                Text("Runway").textRole(.label).foregroundStyle(ThemeColor.dim)
                Text(model.runway.months.map { String(format: "%.1f mo", $0) } ?? "–").textRole(.figureMedium).foregroundStyle(ThemeColor.accent).lineLimit(1).minimumScaleFactor(0.5)
            }
        }.cardSurface().accessibilityElement(children: .combine)
    }
}

/// One category on the iPhone plan: its name, what's assigned against its target, what's available, and a line
/// for how much of this month's target is funded.
private struct PlanRow: View {
    @Environment(AppModel.self) private var model
    let category: CoinboxCore.Category

    var body: some View {
        let m = model.summary.categories[category.id] ?? CategoryMonth()
        let goal = model.targets[category.id].map { TargetMath.needed($0, in: model.month, carryover: m.carryover) }
        VStack(alignment: .leading, spacing: 0) {
            ListRow(category.name, subtitle: caption(m, goal: goal), trailing: {
                if category.kind != .cardInterest {
                    Text(Money.format(m.available)).textRole(.figure).foregroundStyle(tone(m)).lineLimit(1).minimumScaleFactor(0.6)
                }
            })
            if let goal, goal > 0 {
                ProgressLine(min(1, Double(max(0, m.assigned)) / Double(goal)), tone: lineTone(m), thickness: Space.xs)
                    .padding(.horizontal, Space.l).padding(.bottom, Space.m)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private func caption(_ m: CategoryMonth, goal: Milliunits?) -> String {
        var parts = ["Assigned \(Money.format(m.assigned))"]
        if m.cashOverspent > 0 || m.creditOverspent > 0 {
            parts.append("Overspent")
        } else if m.underfunded > 0 {
            parts.append("Needs \(Money.format(m.underfunded))")
        } else if let goal, goal > 0 {
            parts.append("Target \(Money.format(goal))")
        }
        return parts.joined(separator: " · ")
    }

    private func lineTone(_ m: CategoryMonth) -> Chip.Tone {
        if m.cashOverspent > 0 { return .danger }
        if m.creditOverspent > 0 || m.underfunded > 0 { return .warning }
        return .done
    }

    private func tone(_ m: CategoryMonth) -> ThemeColor {
        if m.cashOverspent > 0 { return .danger }
        if m.creditOverspent > 0 || m.underfunded > 0 { return .warning }
        return m.available > 0 ? .done : .dim
    }
}

struct PhoneMoveMoneyView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let from: CoinboxCore.Category
    @State private var to: String?
    @State private var amount = ""

    var body: some View {
        NavigationStack {
            let m = model.summary.categories[from.id] ?? CategoryMonth()
            Form {
                Section {
                    LabeledContent("Available", value: Money.format(m.available))
                    LabeledContent("Assigned this month", value: Money.format(m.assigned))
                    LabeledContent("Spent", value: Money.format(m.activity))
                }
                Section("Move money") {
                    CategoryPicker(title: "To", selection: $to, allowNone: false)
                    TextField("Amount", text: $amount, prompt: Text(Fmt.edit(max(0, m.available)))).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    Button("Move") {
                        if let to, let v = Fmt.parse(amount.isEmpty ? Fmt.edit(max(0, m.available)) : amount) { model.moveMoney(from: from.id, to: to, amount: v) }
                        dismiss()
                    }.disabled(to == nil)
                }
                Section("Widget") {
                    ToggleRow("Pin to the home-screen widget", isOn: Binding(get: { model.pinned.contains(from.id) }, set: { model.setPinned(from.id, $0) }))
                }
            }.rowsInList().navigationTitle(from.name).navigationBarTitleDisplayMode(.inline).scrollContentBackground(.hidden).screenSurface()
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.fontWeight(.semibold).tint(ThemeColor.accent) } }
        }.themedSheet()
    }
}

struct PhoneAccountsView: View {
    let add: () -> Void
    @Environment(AppModel.self) private var model
    var body: some View {
        List {
            accountSection("Cash", model.cashAccounts)
            accountSection("Credit", model.creditAccounts)
            accountSection("Tracking", model.trackingAccounts)
            subscriptionsSection
            Section("Sync") {
                Text(model.syncStatus).foregroundStyle(ThemeColor.dim)
                if model.syncConfigured {
                    Button(model.syncing ? "Syncing…" : "Sync now") { Task { await model.syncNow() } }.disabled(model.syncing)
                    Button(model.refreshingBank ? "Asking the bank…" : "Refresh bank") { Task { await model.refreshBank() } }.disabled(model.refreshingBank)
                } else { NavigationLink("Set up sync") { PhoneSyncSetupView() } }
            }.listRowBackground(ThemeColor.card.view)
        }.rowsInList().listSurface().navigationTitle("Accounts").toolbar { ToolbarItem(placement: .topBarTrailing) { AddButton(action: add) } }
    }

    /// Each account with subscriptions on it, opening the checklist for replacing its card.
    @ViewBuilder private var subscriptionsSection: some View {
        let cards = model.cardSummaries()
        if !cards.isEmpty {
            Section("Subscriptions by card") {
                ForEach(cards, id: \.accountID) { c in
                    NavigationLink {
                        PhoneRecurringChargesView(accountID: c.accountID)
                    } label: {
                        ListRow(c.accountName, subtitle: c.updated == 0 ? nil : "\(c.updated) updated to a new card", value: "\(c.active)")
                    }
                }
                .listRowBackground(ThemeColor.card.view)
            }
        }
    }

    @ViewBuilder private func accountSection(_ title: String, _ accounts: [Account]) -> some View {
        if !accounts.isEmpty {
            Section(title) {
                ForEach(accounts, id: \.id) { a in
                    HStack { Text(a.name); Spacer(); Text(Money.format(model.balance(a))).textRole(.figure).foregroundStyle(model.balance(a) < 0 ? ThemeColor.danger : ThemeColor.dim) }
                }.listRowBackground(ThemeColor.card.view)
            }
        }
    }
}

/// Recurring charges, one account at a time (chips switch accounts), as a checklist for replacing its card.
struct PhoneRecurringChargesView: View {
    @State var accountID: String
    var body: some View {
        CardChecklistView(accountID: $accountID).navigationTitle("Recurring charges").navigationBarTitleDisplayMode(.large)
    }
}

struct PhoneSyncSetupView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var url = ""
    @State private var token = ""

    var body: some View {
        Form {
            TextField("Hub address", text: $url, prompt: Text("http://100.x.y.z:8791")).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            SecureField("Token", text: $token)
            Button("Save and sync") { if model.configureSync(url: url, token: token) { model.startAutoSync(); dismiss() } }.disabled(url.isEmpty || token.isEmpty)
        }.navigationTitle("Sync").scrollContentBackground(.hidden).screenSurface()
    }
}

struct PhoneApproveView: View {
    let add: () -> Void
    @Environment(AppModel.self) private var model
    @State private var choosing: CoinboxCore.Transaction?

    var body: some View {
        let rows = model.transactions(TransactionFilter(approved: false))
        Group {
            if rows.isEmpty {
                EmptyState("All caught up", systemImage: "checkmark.seal", message: "New bank activity shows up here to approve.")
            } else {
                List {
                    ForEach(days(rows), id: \.date) { day in
                        Section { ForEach(day.rows) { row($0) } } header: { SectionLabel(Fmt.shortDate(day.date), count: day.rows.count) }
                    }
                }.listSurface()
            }
        }
        .navigationTitle("Approve")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { AddButton(action: add) }
            ToolbarItem(placement: .topBarTrailing) {
                let ready = rows.filter { $0.categoryID != nil || $0.transferPairID != nil || !$0.splits.isEmpty }
                Button("Approve \(ready.count)") { model.approve(ready.map(\.id)) }.disabled(ready.isEmpty)
            }
        }
        .sheet(item: $choosing) { PhoneCategorizeView(transaction: $0) }
    }

    /// Unapproved activity by day, newest first, in the order the list had it.
    private func days(_ rows: [CoinboxCore.Transaction]) -> [(date: String, rows: [CoinboxCore.Transaction])] {
        var order: [String] = []
        var byDate: [String: [CoinboxCore.Transaction]] = [:]
        for t in rows {
            if byDate[t.date] == nil { order.append(t.date) }
            byDate[t.date, default: []].append(t)
        }
        return order.map { ($0, byDate[$0] ?? []) }
    }

    private func needsReview(_ t: CoinboxCore.Transaction) -> Bool { t.categoryID == nil && t.transferPairID == nil && t.splits.isEmpty }

    private func row(_ t: CoinboxCore.Transaction) -> some View {
        Button { choosing = t } label: {
            HStack(alignment: .center, spacing: Space.m) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(title(t)).textRole(.headline).foregroundStyle(ThemeColor.text).lineLimit(1)
                    HStack(spacing: Space.s) {
                        if needsReview(t) {
                            Chip("Needs review", tone: .danger)
                        } else {
                            Chip(t.transferPairID != nil ? "Transfer" : !t.splits.isEmpty ? "Split" : model.categoryName(t.categoryID), tone: t.amount > 0 ? .done : .neutral)
                        }
                        Text(model.accountName(t.accountID)).textRole(.footnote).foregroundStyle(ThemeColor.dim).lineLimit(1)
                    }
                }
                Spacer()
                Text(Money.format(t.amount)).textRole(.figure).foregroundStyle(needsReview(t) ? ThemeColor.danger : t.amount > 0 ? ThemeColor.done : ThemeColor.text)
            }
            .accessibilityElement(children: .combine)
        }
        .listRowBackground(ThemeColor.card.view)
        .swipeActions(edge: .leading) { if !needsReview(t) { Button("Approve") { model.approve([t.id]) }.tint(ThemeColor.done) } }
        .swipeActions(edge: .trailing) { Button("Delete", role: .destructive) { model.delete([t.id]) }.tint(ThemeColor.danger) }
    }

    private func title(_ t: CoinboxCore.Transaction) -> String {
        let name = model.payeeName(t.payeeID)
        return name.isEmpty ? (t.rawPayee ?? (t.transferPairID != nil ? "Transfer" : "Unknown")) : name
    }
}

struct PhoneCategorizeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let transaction: CoinboxCore.Transaction
    @State private var category: String?
    @State private var payee = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Amount", value: Money.format(transaction.amount))
                    LabeledContent("Date", value: Fmt.shortDate(transaction.date))
                    if let raw = transaction.rawPayee { LabeledContent("From the bank", value: raw) }
                }
                Section {
                    TextField("Payee", text: $payee)
                    if transaction.transferPairID == nil { CategoryPicker(title: "Category", selection: $category) }
                }
                Section {
                    Button("Approve") {
                        var t = transaction
                        t.categoryID = transaction.splits.isEmpty && transaction.transferPairID == nil ? category : transaction.categoryID
                        t.approved = true
                        model.save(t, payeeName: payee)
                        dismiss()
                    }.disabled(category == nil && transaction.transferPairID == nil && transaction.splits.isEmpty)
                }
            }
            .navigationTitle("Approve").navigationBarTitleDisplayMode(.inline).scrollContentBackground(.hidden).screenSurface()
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() }.tint(ThemeColor.dim) } }
            .onAppear { category = transaction.categoryID; payee = model.payeeName(transaction.payeeID) }
        }.themedSheet()
    }
}

/// Add a cash spend: the amount pad comes first, then payee, category and account.
struct AddTransactionView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var cents = 0
    @State private var isOutflow = true
    @State private var payee = ""
    @State private var category: String?
    @State private var accountID: String?
    @State private var chooseCategory = false

    private var amount: Milliunits { Milliunits(cents) * 10 * (isOutflow ? -1 : 1) }

    var body: some View {
        VStack(spacing: Space.l) {
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Picker("", selection: $isOutflow) { Text("Spent").tag(true); Text("Received").tag(false) }.pickerStyle(.segmented).frame(width: 180)
                Spacer()
                Color.clear.frame(width: 50)
            }
            Text(Money.format(abs(amount))).textRole(.figureHero).lineLimit(1).minimumScaleFactor(0.5).foregroundStyle(cents == 0 ? ThemeColor.faint : isOutflow ? ThemeColor.text : ThemeColor.done)
            VStack(spacing: Space.s) {
                TextField("Payee", text: $payee).fieldSurface()
                let matches = payee.isEmpty ? [] : model.payees.filter { $0.transferAccountID == nil && $0.name.localizedCaseInsensitiveContains(payee) && $0.name.caseInsensitiveCompare(payee) != .orderedSame }.prefix(3)
                if !matches.isEmpty {
                    HStack { ForEach(Array(matches), id: \.id) { p in Button(p.name) { payee = p.name; if category == nil { category = p.defaultCategoryID } }.buttonStyle(.bordered).controlSize(.small) }; Spacer() }
                }
                HStack {
                    Button { chooseCategory = true } label: { Label(category.map { model.categoryName($0) } ?? "Category", systemImage: "folder").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                    Picker("Account", selection: $accountID) { ForEach(model.openAccounts.filter { $0.onBudget }, id: \.id) { Text($0.name).tag(String?.some($0.id)) } }.labelsHidden()
                }
            }
            Spacer(minLength: 0)
            keypad
            Button { save() } label: { Text("Save") }.buttonStyle(.primary).disabled(cents == 0 || accountID == nil)
        }
        .padding(Space.l).screenSurface().sharedTheme(.coinbox)
        .sheet(isPresented: $chooseCategory) {
            NavigationStack {
                Form { CategoryPicker(title: "Category", selection: $category).pickerStyle(.inline) }.navigationTitle("Category").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { chooseCategory = false }.fontWeight(.semibold).tint(ThemeColor.accent) } }
            }.themedSheet(detents: [.large])
        }
        .onAppear { accountID = accountID ?? model.cashAccounts.first { $0.kind == .cash }?.id ?? model.cashAccounts.first?.id }
    }

    private var keypad: some View {
        let keys: [[String]] = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], ["00", "0", "⌫"]]
        return VStack(spacing: Space.s) {
            ForEach(keys, id: \.self) { row in
                HStack(spacing: Space.s) {
                    ForEach(row, id: \.self) { key in
                        Button { press(key) } label: { Text(key).textRole(.figureMedium).frame(maxWidth: .infinity, minHeight: 52).background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(ThemeColor.field)) }.buttonStyle(.pressable).foregroundStyle(ThemeColor.text)
                    }
                }
            }
        }
    }

    private func press(_ key: String) {
        switch key {
        case "⌫": cents /= 10
        case "00": if cents < 10_000_000 { cents *= 100 }
        default: if cents < 100_000_000 { cents = cents * 10 + (Int(key) ?? 0) }
        }
    }

    private func save() {
        guard let accountID else { return }
        model.save(CoinboxCore.Transaction(accountID: accountID, date: Fmt.today(), categoryID: category, amount: amount, cleared: .uncleared, approved: true, author: .iphone), payeeName: payee)
        if model.lastError == nil { dismiss() }
    }
}
#endif
