import XCTest

final class TapbookTests: XCTestCase {
    private var directories: [URL] = []
    private var calendar: Calendar { Calendars.expense(timeZone: TimeZone(secondsFromGMT: 0)!) }

    override func tearDown() {
        StoreLocation.groupDirectoryOverride = nil
        KeychainVault.resetCacheForTests()
        for directory in directories {
            try? FileManager.default.removeItem(at: directory)
        }
        directories = []
        super.tearDown()
    }

    func testCategorySymbolPreservesWholeEmoji() {
        for symbol in ["⛽", "🧑🏽‍🍳", "🇮🇳", "1️⃣", "❤️"] {
            XCTAssertEqual(CategorySymbol.first(in: "abc " + symbol + "🍎"), symbol)
        }
        XCTAssertNil(CategorySymbol.first(in: "123 #* hello"))
    }

    func testEditingSeededAndCustomEmojiKeepsEarlierExpenses() throws {
        let store = try makeStore()
        let custom = try store.addCategory(name: "Road trips", emoji: "🚕", colorHex: "62768F")
        let ids = store.categories().map(\.id)
        for id in [SeedID.food, custom.id] {
            let entry = try store.addTransaction(sample(amount: 10, category: id, date: date(2025, 3, 5)))
            var category = try XCTUnwrap(store.categories().first { $0.id == id })
            category.emoji = "🧑🏽‍🍳"
            try store.updateCategory(category)
            XCTAssertEqual(store.categories().first { $0.id == id }?.emoji, category.emoji)
            XCTAssertEqual(store.categories().map(\.id), ids)
            let stored = try XCTUnwrap(store.transaction(id: entry.id))
            XCTAssertEqual(stored.categoryID, id)
            XCTAssertEqual(stored.amount, 10)
        }
    }

    func testAnalyticsDetailReflectsEditsAndFilters() throws {
        let store = try makeStore()
        let now = date(2025, 3, 5)
        let month = try XCTUnwrap(HistoryScope.month.range(now: now, startDay: 1, calendar: calendar))
        func metrics(_ category: String?) -> DisplayMetrics {
            DisplayMetrics(store.transactions(range: month, walletID: SeedID.cash, categoryID: category, search: nil))
        }
        var item = try store.addTransaction(sample(amount: 50, date: now))
        _ = try store.addTransaction(sample(amount: 10, credit: true, date: now))
        _ = try store.addTransaction(sample(amount: 120, wallet: SeedID.bank, date: now))
        XCTAssertEqual(metrics(SeedID.food).net, 40)
        item.amount = 80
        item.categoryID = SeedID.transport
        try store.updateTransaction(item)
        XCTAssertEqual(metrics(SeedID.food).count, 1)
        XCTAssertEqual(metrics(SeedID.food).net, -10)
        XCTAssertEqual(metrics(nil).net, 70)
        item.occurredAt = date(2025, 4, 3)
        try store.updateTransaction(item)
        XCTAssertEqual(metrics(SeedID.transport).count, 0)
        XCTAssertEqual(metrics(nil).net, -10)
    }

    func testTapUsagePrefersRecentExpensesAndIgnoresCredits() throws {
        let store = try makeStore()
        let a = try store.addTransaction(sample(amount: 4, date: date(2025, 3, 1)))
        let b = try store.addTransaction(sample(amount: 8, wallet: SeedID.bank, date: date(2025, 3, 2)))
        let c = try store.addTransaction(sample(amount: 1, category: SeedID.transport, date: date(2025, 3, 3)))
        let d = try store.addTransaction(sample(amount: 1, credit: true, date: date(2025, 3, 4)))
        let usage = TapUsage([d,c,b,a])
        XCTAssertEqual(usage.recent, [SeedID.transport, SeedID.food])
        XCTAssertEqual(usage.frequent, [SeedID.food, SeedID.transport])
        XCTAssertEqual(usage.wallet[SeedID.food], SeedID.bank)
        XCTAssertTrue(TapUsage([d]).wallet.isEmpty)
    }

    func testTemplateRoundTrip() throws {
        let item = TapTemplate(title: "Lunch", categoryID: SeedID.food, walletID: SeedID.cash,
                               amount: 12.75, code: "INR", credit: false, note: "🌯")
        let copy = try JSONDecoder().decode(TapTemplate.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(copy.id, item.id)
        XCTAssertEqual(copy.amount, item.amount)
        XCTAssertEqual(copy.note, item.note)
        XCTAssertEqual(copy.walletID, item.walletID)
        XCTAssertEqual(copy.code, item.code)
    }

    func testCustomRangeIncludesBothDatesAndLeapDay() {
        let range = SpendingInsights.interval(date(2024, 3, 1), date(2024, 2, 28), calendar: calendar)
        XCTAssertEqual(range.dayCount(calendar: calendar), 3)
        XCTAssertTrue(range.contains(date(2024, 2, 28, 0)))
        XCTAssertTrue(range.contains(date(2024, 3, 1, 23)))
        XCTAssertFalse(range.contains(date(2024, 3, 2, 0)))
        let single = SpendingInsights.interval(date(2024, 2, 29), date(2024, 2, 29), calendar: calendar)
        XCTAssertEqual(single.dayCount(calendar: calendar), 1)
    }

    func testPeakDayAndLargestExpenseTreatCreditsSeparately() throws {
        let store = try makeStore()
        let a = try store.addTransaction(sample(amount: 70, date: date(2025, 3, 1)))
        let b = try store.addTransaction(sample(amount: 50, date: date(2025, 3, 2)))
        let c = try store.addTransaction(sample(amount: 40, date: date(2025, 3, 2)))
        let refund = try store.addTransaction(sample(amount: 100, credit: true, date: date(2025, 3, 1)))
        let insights = SpendingInsights([a,b,c,refund], calendar: calendar)
        XCTAssertEqual(insights.highest, date(2025, 3, 2, 0))
        XCTAssertEqual(insights.days[date(2025, 3, 1, 0)], -30)
        XCTAssertEqual(insights.largest?.id, a.id)
        XCTAssertNil(SpendingInsights([refund], calendar: calendar).highest)
        XCTAssertNil(SpendingInsights([], calendar: calendar).largest)
    }

    func testTrendCrossesYearWithoutGaps() {
        let range = BudgetCycle.range(containing: date(2025, 2, 2), startDay: 28, calendar: calendar)
        let cycles = SpendingInsights.cycles(endingIn: range, startDay: 28, calendar: calendar)
        XCTAssertEqual(cycles.count, 6)
        XCTAssertEqual(cycles.first?.start, date(2024, 8, 28, 0))
        XCTAssertEqual(cycles.last, range)
        for index in 1..<cycles.count { XCTAssertEqual(cycles[index-1].end, cycles[index].start) }
    }

    func testCategoryBudgetScopesAreIndependent() {
        let key = SpendingInsights.budgetKey(code: "INR", wallet: nil, category: "food")
        XCTAssertNotEqual(key, SpendingInsights.budgetKey(code: "INR", wallet: "cash", category: "food"))
        XCTAssertNotEqual(key, SpendingInsights.budgetKey(code: "USD", wallet: nil, category: "food"))
        XCTAssertNotEqual(key, SpendingInsights.budgetKey(code: "INR", wallet: nil, category: "fuel"))
    }

    func testFreshStoreSeedsWalletsCategoriesAndINR() throws {
        let store = try makeStore()
        XCTAssertEqual(store.schemaVersion(), 3)
        XCTAssertEqual(store.wallets(includeArchived: false).map(\.name), ["Cash", "Bank / UPI", "Credit Card"])
        XCTAssertEqual(store.wallets(includeArchived: false).filter(\.isDefault).map(\.id), [SeedID.cash])
        XCTAssertEqual(store.categories().count, 8)
        XCTAssertEqual(store.settings().currencyCode, "INR")
        XCTAssertEqual(store.settings().cycleStartDay, 1)
        XCTAssertEqual(store.activeWalletID(), SeedID.cash)
        let again = try ExpenseStore(directory: store.directory, seedIfEmpty: true)
        XCTAssertEqual(again.wallets(includeArchived: true).count, 3)
        XCTAssertEqual(again.schemaVersion(), 3)
    }

    func testRenameExistingWalletKeepsExpensesAndSettings() throws {
        let store = try makeStore()
        let custom = try store.addWallet(name: "Travel", emoji: "✈️", colorHex: "4C8DFF", budget: 250)
        let original = store.wallets(includeArchived: true)
        for id in [SeedID.cash, SeedID.bank, SeedID.card, custom.id] {
            let entry = try store.addTransaction(sample(amount: 20, wallet: id, date: date(2025, 3, 2)))
            let before = try XCTUnwrap(original.first { $0.id == id })
            var edited = before
            edited.name = "My " + before.name
            edited.emoji = "🧑🏽‍🍳"
            edited.colorHex = "B052DB"
            try store.updateWallet(edited)
            let wallets = store.wallets(includeArchived: true)
            XCTAssertEqual(wallets.map(\.id), original.map(\.id))
            let after = try XCTUnwrap(wallets.first { $0.id == id })
            XCTAssertEqual(after.name, edited.name)
            XCTAssertEqual(after.emoji, edited.emoji)
            XCTAssertEqual(after.colorHex, edited.colorHex)
            XCTAssertEqual(after.isDefault, before.isDefault)
            XCTAssertEqual(after.budgetAmount, before.budgetAmount)
            XCTAssertEqual(store.transaction(id: entry.id)?.walletID, id)
        }
        try store.setWalletArchived(id: custom.id, archived: true)
        var archived = try XCTUnwrap(store.wallets(includeArchived: true).first { $0.id == custom.id })
        archived.name = "Old trips"
        try store.updateWallet(archived)
        XCTAssertTrue(store.wallets(includeArchived: true).contains { $0.id == custom.id && $0.isArchived && $0.name == "Old trips" })
    }

    func testWalletOrderSurvivesReopeningWithoutChangingDefault() throws {
        let store = try makeStore()
        let travel = try store.addWallet(name: "Travel", emoji: "✈️", colorHex: "4C8DFF", budget: 250)
        let initial = store.wallets(includeArchived: true)
        let expected = [travel.id] + initial.map(\.id).filter { $0 != travel.id }
        try store.reorderWallets(ids: expected)
        let reopened = try ExpenseStore(directory: store.directory)
        XCTAssertEqual(reopened.wallets(includeArchived: true).map(\.id), expected)
        XCTAssertEqual(reopened.wallets(includeArchived: false).map(\.id), expected)
        XCTAssertEqual(reopened.wallets(includeArchived: false).first(where: { $0.isDefault })?.id,
                       initial.first(where: { $0.isDefault })?.id)
    }

    func testWalletCRUDReorderArchiveDeleteAndDefault() throws {
        let store = try makeStore()
        let created = try store.addWallet(name: "  Travel  ", emoji: "✈️", colorHex: "#4C8DFF", budget: 250)
        XCTAssertEqual(created.name, "Travel")
        XCTAssertEqual(created.budgetAmount, Optional(Decimal(250)))
        var edited = created
        edited.name = "Trips"
        edited.isDefault = true
        try store.updateWallet(edited)
        XCTAssertEqual(store.wallets(includeArchived: false).first { $0.id == created.id }?.name, "Trips")
        XCTAssertEqual(store.wallets(includeArchived: false).filter(\.isDefault).map(\.id), [created.id])

        let original = store.wallets(includeArchived: true).map(\.id)
        try store.reorderWallets(ids: Array(original.reversed()))
        XCTAssertEqual(store.wallets(includeArchived: true).map(\.id), Array(original.reversed()))

        try store.setWalletArchived(id: SeedID.card, archived: true)
        XCTAssertFalse(store.wallets(includeArchived: false).contains { $0.id == SeedID.card })
        XCTAssertTrue(store.wallets(includeArchived: true).contains { $0.id == SeedID.card && $0.isArchived })

        let active = store.wallets(includeArchived: false).map(\.id)
        for id in active.dropLast() {
            try store.deleteWallet(id: id)
        }
        let last = try XCTUnwrap(store.wallets(includeArchived: false).first?.id)
        XCTAssertThrowsError(try store.deleteWallet(id: last))
        XCTAssertThrowsError(try store.setWalletArchived(id: last, archived: true))
        XCTAssertEqual(store.wallets(includeArchived: false).count, 1)
    }

    func testCannotDeleteWalletOrCategoryInUse() throws {
        let store = try makeStore()
        _ = try store.addTransaction(sample(amount: 20, wallet: SeedID.cash, category: SeedID.food, date: date(2025, 3, 2)))
        XCTAssertThrowsError(try store.deleteWallet(id: SeedID.cash)) { error in
            guard case StoreError.inUse = error else { return XCTFail("\(error)") }
        }
        XCTAssertThrowsError(try store.deleteCategory(id: SeedID.food)) { error in
            guard case StoreError.inUse = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(store.transactions(range: nil, walletID: nil, categoryID: nil, search: nil).count, 1)
        let ids = store.categories().map(\.id).filter { $0 != SeedID.food }
        for id in ids {
            try store.deleteCategory(id: id)
        }
        XCTAssertEqual(store.categories().map(\.id), [SeedID.food])
        XCTAssertThrowsError(try store.deleteCategory(id: SeedID.food))
    }

    func testTransactionEditSearchAndRestore() throws {
        let store = try makeStore()
        let when = date(2025, 4, 4, 9)
        let created = try store.addTransaction(sample(amount: Decimal(string: "12.50", locale: posix)!, note: "Nachos 100%", date: when))
        XCTAssertEqual(store.activeWalletID(), SeedID.cash)
        var edited = created
        edited.amount = 15
        edited.isCredit = true
        edited.note = "refund"
        edited.walletID = SeedID.bank
        edited.categoryID = SeedID.transport
        edited.occurredAt = date(2025, 4, 3, 12)
        try store.updateTransaction(edited)
        let stored = try XCTUnwrap(store.transaction(id: created.id))
        XCTAssertEqual(stored.amount, 15)
        XCTAssertTrue(stored.isCredit)
        XCTAssertEqual(stored.walletID, SeedID.bank)
        XCTAssertEqual(stored.note, "refund")

        _ = try store.addTransaction(sample(amount: 8, category: SeedID.food, note: "Nachos 100%", date: when))
        XCTAssertEqual(store.transactions(range: nil, walletID: nil, categoryID: nil, search: "nach").count, 1)
        XCTAssertEqual(store.transactions(range: nil, walletID: nil, categoryID: nil, search: "100%").count, 1)
        XCTAssertEqual(store.transactions(range: nil, walletID: nil, categoryID: nil, search: "FOOD").count, 1)
        XCTAssertTrue(store.transactions(range: nil, walletID: nil, categoryID: nil, search: "zzz").isEmpty)

        let removed = try XCTUnwrap(try store.deleteTransaction(id: created.id))
        XCTAssertNil(store.transaction(id: created.id))
        try store.restore(removed)
        XCTAssertEqual(store.transaction(id: created.id)?.note, "refund")
        XCTAssertThrowsError(try store.addTransaction(sample(amount: 0, date: when)))
    }

    func testMultipleWalletsAndPerWalletBudget() throws {
        let store = try makeStore()
        _ = try store.addTransaction(sample(amount: 10, wallet: SeedID.cash, date: date(2025, 5, 2)))
        _ = try store.addTransaction(sample(amount: 30, wallet: SeedID.bank, date: date(2025, 5, 3)))
        _ = try store.addTransaction(sample(amount: 4, wallet: SeedID.bank, credit: true, date: date(2025, 5, 3)))
        let cash = store.transactions(range: nil, walletID: SeedID.cash, categoryID: nil, search: nil)
        let bank = store.transactions(range: nil, walletID: SeedID.bank, categoryID: nil, search: nil)
        XCTAssertEqual(Analytics.net(of: cash), 10)
        XCTAssertEqual(Analytics.net(of: bank), 26)

        var settings = store.settings()
        settings.monthlyBudget = 500
        settings.budgetScope = .overall
        try store.save(settings: settings, now: date(2025, 5, 4))
        XCTAssertEqual(store.resolvedBudget(walletID: nil, settings: store.settings()), Optional(Decimal(500)))
        XCTAssertNil(store.resolvedBudget(walletID: SeedID.cash, settings: store.settings()))

        var cashWallet = try XCTUnwrap(store.wallets(includeArchived: false).first { $0.id == SeedID.cash })
        cashWallet.budgetAmount = 100
        try store.updateWallet(cashWallet)
        var bankWallet = try XCTUnwrap(store.wallets(includeArchived: false).first { $0.id == SeedID.bank })
        bankWallet.budgetAmount = 50
        try store.updateWallet(bankWallet)
        var scoped = store.settings()
        scoped.budgetScope = .perWallet
        try store.save(settings: scoped, now: date(2025, 5, 4))
        XCTAssertEqual(store.resolvedBudget(walletID: SeedID.cash, settings: store.settings()), Optional(Decimal(100)))
        XCTAssertEqual(store.resolvedBudget(walletID: nil, settings: store.settings()), Optional(Decimal(150)))

        var day = store.settings()
        day.cycleStartDay = 31
        try store.save(settings: day, now: date(2025, 5, 4))
        XCTAssertEqual(store.settings().cycleStartDay, 28)
    }

    func testCreditMathBudgetLeftAndProjection() {
        let period = BudgetCycle.range(containing: date(2025, 3, 5), startDay: 1, calendar: calendar)
        XCTAssertEqual(period.dayCount(calendar: calendar), 31)
        let summary = Analytics.summarize(
            transactions: [
                transaction(amount: 100, date: date(2025, 3, 2)),
                transaction(amount: 40, date: date(2025, 3, 3)),
                transaction(amount: 15, credit: true, date: date(2025, 3, 4))
            ],
            budget: 200,
            period: period,
            now: date(2025, 3, 5),
            calendar: calendar,
            previousNet: 100
        )
        XCTAssertEqual(summary.expense, 140)
        XCTAssertEqual(summary.credit, 15)
        XCTAssertEqual(summary.net, 125)
        XCTAssertEqual(summary.budgetLeft, Optional(Decimal(75)))
        XCTAssertEqual(summary.daysElapsed, 5)
        XCTAssertEqual(summary.dailyAverage, 25)
        XCTAssertEqual(summary.projected, 775)
        XCTAssertEqual(summary.comparedToPrevious, Optional(Decimal(25)))

        let progress = Analytics.progress(net: 250, budget: 200)
        XCTAssertEqual(progress.fraction, 1, accuracy: 0.001)
        XCTAssertTrue(progress.isOver)
        let under = Analytics.progress(net: -20, budget: 200)
        XCTAssertEqual(under.fraction, 0, accuracy: 0.001)
        XCTAssertFalse(under.isOver)
    }

    func testCategoryShareAndYearBars() {
        let rows = Analytics.categories(
            transactions: [
                transaction(amount: 75, category: "food", date: date(2025, 1, 2)),
                transaction(amount: 25, category: "taxi", date: date(2025, 1, 3)),
                transaction(amount: 10, category: "taxi", credit: true, date: date(2025, 1, 4))
            ],
            categoryOrder: []
        )
        XCTAssertEqual(rows.map(\.categoryID), ["food", "taxi"])
        XCTAssertEqual(rows[0].net, 75)
        XCTAssertEqual(rows[1].net, 15)
        XCTAssertEqual(rows[0].share, 75.0 / 90.0, accuracy: 0.001)
        XCTAssertEqual(rows[1].share, 15.0 / 90.0, accuracy: 0.001)

        let bars = Analytics.cycleBars(
            transactions: [
                transaction(amount: 10, date: date(2025, 1, 15)),
                transaction(amount: 5, credit: true, date: date(2025, 3, 2))
            ],
            year: 2025,
            startDay: 1,
            calendar: calendar
        )
        XCTAssertEqual(bars.count, 12)
        XCTAssertEqual(bars[0].net, 10)
        XCTAssertEqual(bars[1].net, 0)
        XCTAssertEqual(bars[2].net, -5)
        XCTAssertEqual(bars[0].name, "January")
    }

    func testFebruaryLeapNonLeapAndDay28Boundaries() {
        XCTAssertEqual(BudgetCycle.clampedStartDay(0), 1)
        XCTAssertEqual(BudgetCycle.clampedStartDay(28), 28)
        XCTAssertEqual(BudgetCycle.clampedStartDay(31), 28)

        let leap = BudgetCycle.range(containing: date(2024, 2, 29), startDay: 28, calendar: calendar)
        XCTAssertEqual(leap.start, midnight(2024, 2, 28))
        XCTAssertEqual(leap.end, midnight(2024, 3, 28))
        XCTAssertEqual(leap.dayCount(calendar: calendar), 29)
        XCTAssertTrue(leap.contains(date(2024, 2, 29)))
        XCTAssertFalse(leap.contains(date(2024, 2, 27)))
        XCTAssertFalse(leap.contains(midnight(2024, 3, 28)))

        let nonLeap = BudgetCycle.range(containing: date(2025, 2, 28), startDay: 28, calendar: calendar)
        XCTAssertEqual(nonLeap.start, midnight(2025, 2, 28))
        XCTAssertEqual(nonLeap.end, midnight(2025, 3, 28))
        XCTAssertEqual(nonLeap.dayCount(calendar: calendar), 28)

        let january = BudgetCycle.range(containing: date(2024, 1, 31), startDay: 28, calendar: calendar)
        XCTAssertEqual(january.dayCount(calendar: calendar), 31)
        XCTAssertFalse(january.contains(date(2024, 2, 29)))

        let lateJanuary = BudgetCycle.range(containing: date(2025, 1, 31), startDay: 28, calendar: calendar)
        XCTAssertEqual(lateJanuary.start, midnight(2025, 1, 28))
        XCTAssertTrue(lateJanuary.contains(date(2025, 1, 31)))
        XCTAssertFalse(lateJanuary.contains(date(2025, 1, 27)))

        let marchFirst = BudgetCycle.range(containing: date(2025, 3, 1), startDay: 28, calendar: calendar)
        XCTAssertEqual(marchFirst.start, midnight(2025, 2, 28))
        XCTAssertTrue(marchFirst.contains(date(2025, 3, 1)))
        XCTAssertFalse(marchFirst.contains(midnight(2025, 3, 28)))

        let newYear = BudgetCycle.range(containing: date(2025, 1, 1), startDay: 28, calendar: calendar)
        XCTAssertEqual(newYear.start, midnight(2024, 12, 28))
        XCTAssertEqual(newYear.end, midnight(2025, 1, 28))
        XCTAssertTrue(newYear.contains(date(2024, 12, 31)))

        let calendarMonth = BudgetCycle.range(containing: date(2025, 1, 31), startDay: 1, calendar: calendar)
        XCTAssertEqual(calendarMonth.start, midnight(2025, 1, 1))
        XCTAssertEqual(calendarMonth.end, midnight(2025, 2, 1))
        XCTAssertTrue(calendarMonth.contains(date(2025, 1, 31)))
        XCTAssertFalse(calendarMonth.contains(date(2025, 2, 1)))

        let forced = BudgetCycle.range(containing: date(2025, 1, 31), startDay: 31, calendar: calendar)
        XCTAssertEqual(forced.start, midnight(2025, 1, 28))

        let cycles = BudgetCycle.cyclesStarting(inYear: 2024, startDay: 28, calendar: calendar)
        XCTAssertEqual(cycles.count, 12)
        XCTAssertEqual(cycles[1].dayCount(calendar: calendar), 29)
        XCTAssertEqual(BudgetCycle.cyclesStarting(inYear: 2025, startDay: 28, calendar: calendar)[1].dayCount(calendar: calendar), 28)
    }

    func testWeekStartsMondayAndMonthScopeUsesCycle() throws {
        let week = BudgetCycle.weekRange(containing: date(2025, 1, 15), calendar: calendar)
        XCTAssertEqual(calendar.component(.weekday, from: week.start), 2)
        XCTAssertEqual(week.dayCount(calendar: calendar), 7)
        XCTAssertTrue(week.contains(date(2025, 1, 15)))
        XCTAssertFalse(week.contains(week.end))

        let now = date(2025, 2, 1)
        let month = try XCTUnwrap(HistoryScope.month.range(now: now, startDay: 28, calendar: calendar))
        XCTAssertEqual(month.start, midnight(2025, 1, 28))
        XCTAssertEqual(month.end, midnight(2025, 2, 28))

        let store = try makeStore()
        _ = try store.addTransaction(sample(amount: 1, date: date(2025, 1, 27)))
        _ = try store.addTransaction(sample(amount: 2, date: date(2025, 1, 31)))
        _ = try store.addTransaction(sample(amount: 3, date: date(2025, 2, 1)))
        _ = try store.addTransaction(sample(amount: 4, date: date(2025, 2, 28)))
        let rows = store.transactions(range: month, walletID: nil, categoryID: nil, search: nil)
        XCTAssertEqual(rows.map(\.amount), [Decimal(3), Decimal(2)])
    }

    func testMigrationAddsSourceAndKeepsLegacyRows() throws {
        let directory = scratch()
        try ExpenseStore.makeVersion1Database(at: directory)
        let connection = try SQLiteConnection(path: directory.appendingPathComponent("tapbook.sqlite").path)
        let stamp = Date(timeIntervalSince1970: 1_700_000_000).timeIntervalSince1970
        try connection.run(
            "INSERT INTO wallets (id, name, emoji, color_hex, sort_order, is_archived, is_default, budget_amount, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
            [.text("w"), .text("Cash"), .text("💵"), .text("34C759"), .int(0), .int(0), .int(1), .null, .double(stamp)]
        )
        try connection.run(
            "INSERT INTO categories (id, name, emoji, color_hex, sort_order, created_at) VALUES (?, ?, ?, ?, ?, ?)",
            [.text("c"), .text("Food"), .text("🍔"), .text("FF5A36"), .int(0), .double(stamp)]
        )
        try connection.run(
            "INSERT INTO transactions (id, wallet_id, category_id, amount, is_credit, note, occurred_at, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
            [.text("t"), .text("w"), .text("c"), .text("12.50"), .int(0), .text("legacy"), .double(stamp), .double(stamp), .double(stamp)]
        )
        connection.close()

        let store = try ExpenseStore(directory: directory, seedIfEmpty: false)
        XCTAssertEqual(store.schemaVersion(), 3)
        let legacy = try XCTUnwrap(store.transaction(id: "t"))
        XCTAssertEqual(legacy.source, TransactionSource.app)
        XCTAssertEqual(legacy.note, "legacy")
        XCTAssertEqual(legacy.amount, DecimalCoding.decode("12.50") ?? -1)
        let reopened = try ExpenseStore(directory: directory, seedIfEmpty: false)
        XCTAssertEqual(reopened.schemaVersion(), 3)
        XCTAssertEqual(reopened.transaction(id: "t")?.note, "legacy")
        XCTAssertEqual(reopened.wallets(includeArchived: true).count, 1)
    }

    func testMigrationOpensAStoreThatStoppedAfterAddingTheSourceColumn() throws {
        // A launch killed between adding the column and saving the version left this state.
        let directory = scratch()
        try ExpenseStore.makeVersion1Database(at: directory)
        let connection = try SQLiteConnection(path: directory.appendingPathComponent("tapbook.sqlite").path)
        try connection.execute("ALTER TABLE transactions ADD COLUMN source TEXT NOT NULL DEFAULT 'app'")
        connection.close()

        let store = try ExpenseStore(directory: directory)
        XCTAssertEqual(store.schemaVersion(), 3)
        let saved = try store.addTransaction(sample(amount: 12, note: "Tea", date: date(2025, 3, 5), source: TransactionSource.siri))
        XCTAssertEqual(store.transaction(id: saved.id)?.source, TransactionSource.siri)
        let reopened = try ExpenseStore(directory: directory)
        XCTAssertEqual(reopened.schemaVersion(), 3)
        XCTAssertEqual(reopened.transactions(range: nil, walletID: nil, categoryID: nil, search: nil).count, 1)
    }

    func testFreshAndUpgradedStoresReachTheCurrentSchemaVersion() throws {
        let fresh = scratch()
        XCTAssertEqual(try ExpenseStore(directory: fresh).schemaVersion(), ExpenseStore.schemaVersionCurrent)
        XCTAssertEqual(try ExpenseStore(directory: fresh).schemaVersion(), ExpenseStore.schemaVersionCurrent)

        let legacy = scratch()
        try ExpenseStore.makeVersion1Database(at: legacy)
        XCTAssertEqual(try ExpenseStore(directory: legacy, seedIfEmpty: false).schemaVersion(), ExpenseStore.schemaVersionCurrent)
    }

    func testCSVEscapingRangesAndWalletColumn() throws {
        XCTAssertEqual(CSVExporter.escape("plain"), "plain")
        XCTAssertEqual(CSVExporter.escape("hello, \"world\"\nnext"), "\"hello, \"\"world\"\"\nnext\"")

        let store = try makeStore()
        let inside = date(2025, 6, 10, 15)
        let outside = date(2024, 1, 2, 12)
        _ = try store.addTransaction(sample(
            amount: DecimalCoding.decode("9.50")!,
            wallet: SeedID.bank,
            category: SeedID.food,
            note: "hello, \"world\"\nnext",
            credit: true,
            date: inside
        ))
        _ = try store.addTransaction(sample(amount: 3, date: outside))
        let csv = CSVExporter.render(
            transactions: store.transactions(range: nil, walletID: nil, categoryID: nil, search: nil),
            wallets: store.wallets(includeArchived: true),
            categories: store.categories(),
            currencyCode: "INR",
            calendar: calendar
        )
        XCTAssertTrue(csv.hasPrefix("date,wallet,category,type,amount,currency,note\n"))
        XCTAssertTrue(csv.contains("Bank / UPI,Food,credit,"))
        XCTAssertTrue(csv.contains(",INR,"))
        XCTAssertTrue(csv.contains("\"hello, \"\"world\"\"\nnext\""))

        let custom = ExportSpan.custom(start: date(2025, 6, 1), end: date(2025, 6, 30))
        let range = try XCTUnwrap(custom.range(now: inside, startDay: 1, calendar: calendar))
        let filtered = store.transactions(range: range, walletID: nil, categoryID: nil, search: nil)
        XCTAssertEqual(filtered.count, 1)
        let year = try XCTUnwrap(ExportSpan.thisYear.range(now: inside, startDay: 1, calendar: calendar))
        XCTAssertTrue(year.contains(inside))
        XCTAssertFalse(year.contains(outside))
        XCTAssertNil(ExportSpan.all.range(now: inside, startDay: 1, calendar: calendar))
    }

    func testExportFilesWriteCSVAndABackupThatRestores() throws {
        let store = try makeStore()
        _ = try store.addTransaction(sample(
            amount: 150,
            wallet: SeedID.cash,
            category: SeedID.food,
            note: "Lunch",
            date: date(2025, 8, 4, 9)
        ))
        let csvText = CSVExporter.render(
            transactions: store.transactions(range: nil, walletID: nil, categoryID: nil, search: nil),
            wallets: store.wallets(includeArchived: true),
            categories: store.categories(),
            currencyCode: "INR",
            calendar: calendar
        )
        let folder = scratch()
        let csvURL = try ExportFiles.write(text: csvText, name: "Tapbook.csv", directory: folder)
        let csv = try String(contentsOf: csvURL, encoding: .utf8)
        XCTAssertTrue(csv.contains("date,wallet,category,type,amount,currency,note"))
        XCTAssertTrue(csv.contains("2025-08-04"))
        XCTAssertTrue(csv.contains("Cash"))
        XCTAssertTrue(csv.contains("Food"))
        XCTAssertTrue(csv.contains("150"))
        XCTAssertTrue(csv.contains("Lunch"))

        let backupURL = try ExportFiles.write(
            data: try ArchiveCoding.encode(store.checkedArchive()),
            name: "Tapbook.tapbook",
            directory: folder
        )
        let decoded = try ArchiveCoding.decode(try Data(contentsOf: backupURL))
        XCTAssertEqual(decoded.transactions.map(\.note), ["Lunch"])
        let restored = try makeStore()
        _ = try restored.addTransaction(sample(amount: 1, date: date(2025, 8, 5)))
        try restored.replace(with: decoded)
        let rows = restored.transactions(range: nil, walletID: nil, categoryID: nil, search: nil)
        XCTAssertEqual(rows.map(\.note), ["Lunch"])
        XCTAssertEqual(rows.map(\.categoryID), [SeedID.food])
    }

    func testBackupRoundTripAndRejectedArchiveDoesNotWipe() throws {
        let store = try makeStore()
        var settings = store.settings()
        settings.currencyCode = "USD"
        settings.monthlyBudget = 800
        settings.cycleStartDay = 15
        settings.budgetScope = .perWallet
        try store.save(settings: settings, now: date(2025, 7, 1))
        var card = try XCTUnwrap(store.wallets(includeArchived: true).first { $0.id == SeedID.card })
        card.isArchived = true
        card.budgetAmount = 40
        try store.updateWallet(card)
        _ = try store.addTransaction(sample(
            amount: DecimalCoding.decode("18.25")!,
            note: "café \"lunch\",\nline",
            credit: true,
            date: date(2025, 7, 2, 13),
            source: TransactionSource.siri
        ))

        let exportedAt = date(2025, 7, 3)
        let archive = try store.checkedArchive(now: exportedAt)
        let data = try ArchiveCoding.encode(archive)
        XCTAssertTrue(String(data: data, encoding: .utf8)?.contains("tapbook") == true)
        let decoded = try ArchiveCoding.decode(data)
        XCTAssertEqual(decoded.transactions.map(\.note), archive.transactions.map(\.note))
        XCTAssertEqual(decoded.settings.currencyCode, "USD")
        XCTAssertEqual(decoded.settings.cycleStartDay, 15)
        XCTAssertEqual(decoded.settings.monthlyBudget, 800)

        let restored = try makeStore()
        _ = try restored.addTransaction(sample(amount: 99, date: date(2025, 7, 4)))
        try restored.replace(with: decoded)
        XCTAssertEqual(restored.settings().currencyCode, "USD")
        XCTAssertEqual(restored.settings().cycleStartDay, 15)
        XCTAssertEqual(restored.settings().budgetScope, .perWallet)
        XCTAssertEqual(restored.wallets(includeArchived: true).first { $0.id == SeedID.card }?.isArchived, true as Bool?)
        XCTAssertEqual(restored.wallets(includeArchived: true).first { $0.id == SeedID.card }?.budgetAmount, Optional(Decimal(40)))
        let rows = restored.transactions(range: nil, walletID: nil, categoryID: nil, search: nil)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].note, "café \"lunch\",\nline")
        XCTAssertTrue(rows[0].isCredit)
        XCTAssertEqual(rows[0].amount, DecimalCoding.decode("18.25") ?? -1)
        XCTAssertEqual(rows[0].source, TransactionSource.siri)

        var broken = decoded
        broken.version = 99
        XCTAssertThrowsError(try restored.replace(with: broken))
        XCTAssertEqual(restored.transactions(range: nil, walletID: nil, categoryID: nil, search: nil).count, 1)

        var missing = decoded
        missing.transactions[0].categoryID = "missing"
        XCTAssertThrowsError(try restored.replace(with: missing))
        XCTAssertEqual(restored.transactions(range: nil, walletID: nil, categoryID: nil, search: nil).first?.note, "café \"lunch\",\nline")

        XCTAssertThrowsError(try ArchiveCoding.decode(Data("{\"format\":\"other\",\"version\":1}".utf8)))
    }

    func testBackupsFromThisAndEarlierFormatsRestoreAndNewerOnesAreRefusedClearly() throws {
        // A backup written in format 1. Keep this text as it is: if a later format change
        // stops it restoring, this test fails before any real backup is lost.
        let version1 = """
        {
          "format" : "tapbook",
          "version" : 1,
          "exportedAt" : "2025-07-03T12:00:00Z",
          "settings" : {
            "currencyCode" : "INR",
            "monthlyBudget" : "20000",
            "cycleStartDay" : 1,
            "budgetScope" : "overall",
            "lastWalletID" : "cash",
            "updatedAt" : "2025-07-01T12:00:00Z"
          },
          "wallets" : [
            { "id" : "cash", "name" : "Cash", "emoji" : "💵", "colorHex" : "34C759", "sortOrder" : 0,
              "isArchived" : false, "isDefault" : true, "createdAt" : "2025-01-01T00:00:00Z" }
          ],
          "categories" : [
            { "id" : "food", "name" : "Food", "emoji" : "🍔", "colorHex" : "FF5A36", "sortOrder" : 0,
              "createdAt" : "2025-01-01T00:00:00Z" }
          ],
          "transactions" : [
            { "id" : "t1", "walletID" : "cash", "categoryID" : "food", "amount" : "120.50", "isCredit" : false,
              "note" : "Lunch", "occurredAt" : "2025-07-02T13:00:00Z", "createdAt" : "2025-07-02T13:00:00Z",
              "updatedAt" : "2025-07-02T13:00:00Z" }
          ]
        }
        """
        for version in TapbookArchive.oldestRestorableVersion...TapbookArchive.currentVersion {
            XCTAssertNoThrow(try TapbookArchive.checkRestorable(version: version))
        }
        let decoded = try ArchiveCoding.decode(Data(version1.utf8))
        XCTAssertEqual(decoded.version, TapbookArchive.currentVersion)
        XCTAssertEqual(decoded.transactions.first?.amount, DecimalCoding.decode("120.50") ?? -1)
        XCTAssertEqual(decoded.transactions.first?.source, TransactionSource.app)
        let store = try makeStore()
        try store.replace(with: decoded)
        XCTAssertEqual(store.transaction(id: "t1")?.note, "Lunch")
        XCTAssertEqual(store.settings().monthlyBudget, 20000)

        // A newer backup is refused with a message that says why, and nothing is replaced.
        let newer = version1.replacingOccurrences(of: "\"version\" : 1", with: "\"version\" : \(TapbookArchive.currentVersion + 1)")
        XCTAssertThrowsError(try ArchiveCoding.decode(Data(newer.utf8))) { error in
            XCTAssertTrue(error.localizedDescription.contains("newer version of Tapbook"), error.localizedDescription)
        }
        // A newer backup with fields this build has never seen still gets the same message.
        let unknownShape = "{\"format\":\"tapbook\",\"version\":\(TapbookArchive.currentVersion + 1),\"entries\":[]}"
        XCTAssertThrowsError(try ArchiveCoding.decode(Data(unknownShape.utf8))) { error in
            XCTAssertTrue(error.localizedDescription.contains("newer version of Tapbook"), error.localizedDescription)
        }
        let older = version1.replacingOccurrences(of: "\"version\" : 1", with: "\"version\" : 0")
        XCTAssertThrowsError(try ArchiveCoding.decode(Data(older.utf8))) { error in
            XCTAssertTrue(error.localizedDescription.contains("old format"), error.localizedDescription)
        }
        var future = decoded
        future.version = TapbookArchive.currentVersion + 1
        XCTAssertThrowsError(try store.replace(with: future))
        XCTAssertEqual(store.transaction(id: "t1")?.note, "Lunch")
        XCTAssertThrowsError(try ArchiveCoding.decode(Data("not json".utf8))) { error in
            XCTAssertEqual(error.localizedDescription, "Tapbook couldn't read that backup.")
        }
    }

    func testProvisionParsingKeychainCandidatesAndStorageFallback() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>ApplicationIdentifierPrefix</key><array><string>ABCDE12345</string></array>
        <key>Entitlements</key><dict>
        <key>com.apple.security.application-groups</key>
        <array>
        <string>group.ABCDE12345.1</string>
        <string>group.app.tapbook.shared</string>
        <string>group.$(AppIdentifierPrefix).ignored</string>
        <string></string>
        </array>
        <key>keychain-access-groups</key>
        <array><string>ABCDE12345.*</string></array>
        <key>application-identifier</key>
        <string>ABCDE12345.app.tapbook.ios</string>
        </dict></dict></plist>
        """
        let data = Data("CMS-PREFIX".utf8) + Data(xml.utf8) + Data("TRAILER".utf8)
        XCTAssertEqual(
            SharedContainer.groups(inProvisionData: data).sorted(),
            ["group.ABCDE12345.1", "group.app.tapbook.shared"]
        )
        XCTAssertEqual(SharedContainer.teamPrefix(inProvisionData: data), "ABCDE12345")
        XCTAssertEqual(
            SharedContainer.keychainCandidates(accessGroups: SharedContainer.keychainAccessGroups(inProvisionData: data), teamPrefix: "ABCDE12345"),
            ["ABCDE12345.tapbook.shared"]
        )
        XCTAssertFalse(SharedContainer.isTeamID("short"))
        let ids = SharedContainer.candidateGroupIDs(bundle: Bundle(for: TapbookTests.self))
        XCTAssertTrue(ids.contains(SharedContainer.preferredGroupID))
        XCTAssertTrue(ids.allSatisfy { !$0.contains("$") })

        defer { StoreLocation.groupDirectoryOverride = nil }
        let groupRoot = scratch()
        StoreLocation.groupDirectoryOverride = { _ in groupRoot }
        let shared = StoreLocation.resolve(localDirectory: scratch())
        XCTAssertEqual(shared.mode, .appGroup)
        XCTAssertEqual(shared.groupID, SharedContainer.candidateGroupIDs().first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: shared.directory.path))

        StoreLocation.groupDirectoryOverride = { _ in nil }
        let localRoot = scratch()
        let local = StoreLocation.resolve(localDirectory: localRoot)
        XCTAssertEqual(local.mode, .local)
        XCTAssertNil(local.groupID)
        XCTAssertEqual(local.directory.standardizedFileURL.path, localRoot.standardizedFileURL.path)
        XCTAssertEqual(StorageMode.appGroup.title, "Shared folder")
        XCTAssertEqual(StorageMode.keychain.detail(group: "TEAM.tapbook.shared"), "TEAM.tapbook.shared")
        XCTAssertEqual(StorageMode.local.title, "This app only")
    }

    func testCurrencyCatalogAmountEntryAndLogLink() {
        XCTAssertGreaterThanOrEqual(CurrencyCatalog.codes.count, 150)
        XCTAssertTrue(CurrencyCatalog.codes.contains("INR"))
        XCTAssertTrue(CurrencyCatalog.codes.contains("USD"))
        XCTAssertTrue(CurrencyCatalog.codes.contains("EUR"))
        XCTAssertTrue(CurrencyCatalog.codes.contains("JPY"))
        XCTAssertEqual(CurrencyCatalog.symbol(for: "INR"), "₹")
        XCTAssertEqual(MoneyFormat.fractionDigits(for: "INR"), 2)
        XCTAssertEqual(MoneyFormat.fractionDigits(for: "JPY"), 0)

        var text = "0"
        text = AmountEntry.apply(.digit(2), to: text, fractionDigits: 2)
        text = AmountEntry.apply(.decimal, to: text, fractionDigits: 2)
        text = AmountEntry.apply(.digit(5), to: text, fractionDigits: 2)
        text = AmountEntry.apply(.digit(5), to: text, fractionDigits: 2)
        XCTAssertEqual(text, "2.55")
        text = AmountEntry.apply(.digit(9), to: text, fractionDigits: 2)
        XCTAssertEqual(text, "2.55")
        text = AmountEntry.apply(.backspace, to: text, fractionDigits: 2)
        XCTAssertEqual(text, "2.5")
        XCTAssertEqual(AmountEntry.apply(.decimal, to: "4", fractionDigits: 0), "4")
        XCTAssertEqual(AmountEntry.sanitize("₹12,50", fractionDigits: 2), "12.50")
        XCTAssertEqual(AmountEntry.decimal(from: "12."), 12)

        let link = URL(string: "tapbook://log?amount=12.5&note=coffee%20shop&credit=1&category=Food&wallet=Cash")!
        let seed = LogLink.parse(link)
        XCTAssertEqual(seed?.amountText, "12.5")
        XCTAssertEqual(seed?.note, "coffee shop")
        XCTAssertEqual(seed?.isCredit, true)
        XCTAssertEqual(seed?.category, "Food")
        XCTAssertEqual(seed?.wallet, "Cash")
        XCTAssertNotNil(LogLink.parse(URL(string: "tapbook://log")!))
        XCTAssertNil(LogLink.parse(URL(string: "https://example.com/log")!))
    }

    func testShortcutURLParsesAmountsCategoriesNotesAndSavesOnlyWhenComplete() {
        XCTAssertEqual(LogLink.parseAmount("150"), Optional(Decimal(150)))
        XCTAssertEqual(LogLink.parseAmount("150.5"), DecimalCoding.decode("150.5"))
        XCTAssertEqual(LogLink.parseAmount("150,5"), DecimalCoding.decode("150.5"))
        XCTAssertEqual(LogLink.parseAmount("1,500"), Optional(Decimal(1500)))
        XCTAssertEqual(LogLink.parseAmount("1.234,50"), DecimalCoding.decode("1234.50"))
        XCTAssertNil(LogLink.parseAmount("nope"))

        let food = Category(id: "food", name: "Food", emoji: "🍔", colorHex: "FF5A36", sortOrder: 0, createdAt: Date(timeIntervalSince1970: 0))
        let other = Category(id: "other", name: "Other", emoji: "✨", colorHex: "8E8E93", sortOrder: 1, createdAt: Date(timeIntervalSince1970: 0))
        let cash = Wallet(id: "cash", name: "Cash", emoji: "💵", colorHex: "34C759", sortOrder: 0, isArchived: false, isDefault: true, budgetAmount: nil, createdAt: Date(timeIntervalSince1970: 0))
        let bank = Wallet(id: "bank", name: "Bank / UPI", emoji: "🏦", colorHex: "4C8DFF", sortOrder: 1, isArchived: false, isDefault: false, budgetAmount: nil, createdAt: Date(timeIntervalSince1970: 0))
        let categories = [food, other]
        let wallets = [cash, bank]

        let plusNote = URL(string: "tapbook://log?amount=150&category=%F0%9F%8D%94%20Food&note=hello+world&wallet=bank%20/%20upi&date=yesterday")!
        let parsed = LogLink.parse(plusNote)
        XCTAssertEqual(parsed?.amountText, "150")
        XCTAssertEqual(parsed?.note, "hello world")
        XCTAssertEqual(parsed?.category, "🍔 Food")
        XCTAssertEqual(parsed?.day, "yesterday")

        guard case let .save(draft) = LogLink.handoff(plusNote, categories: categories, wallets: wallets) else {
            return XCTFail("A complete link should save")
        }
        XCTAssertEqual(draft.amount, 150)
        XCTAssertEqual(draft.categoryID, "food")
        XCTAssertEqual(draft.walletID, "bank")
        XCTAssertEqual(draft.note, "hello world")
        XCTAssertEqual(draft.source, "shortcut")

        let amountOnly = URL(string: "tapbook://log?amount=150")!
        guard case let .prefill(amountSeed) = LogLink.handoff(amountOnly, categories: categories, wallets: wallets) else {
            return XCTFail("Amount only should open the keypad")
        }
        XCTAssertEqual(amountSeed.amountText, "150")
        XCTAssertNil(amountSeed.hint)
        XCTAssertNil(amountSeed.category)

        guard case .prefill = LogLink.handoff(URL(string: "tapbook://log")!, categories: categories, wallets: wallets) else {
            return XCTFail("A bare log link should open the keypad")
        }

        let comma = URL(string: "tapbook://log?amount=150,5&category=food&note=tea")!
        guard case let .save(commaDraft) = LogLink.handoff(comma, categories: categories, wallets: wallets) else {
            return XCTFail("A comma amount with a category should save")
        }
        XCTAssertEqual(commaDraft.amount, DecimalCoding.decode("150.5") ?? -1)
        XCTAssertEqual(commaDraft.walletID, "cash")

        // A note is optional for every category, Other included, so these links save.
        for link in [
            "tapbook://log?amount=20&category=other",
            "tapbook://log?amount=20&category=food",
            "tapbook://log?amount=20&category=food&note=%20%20",
        ] {
            guard case let .save(noNote) = LogLink.handoff(URL(string: link)!, categories: categories, wallets: wallets) else {
                return XCTFail("A link without a note should save: \(link)")
            }
            XCTAssertEqual(noNote.amount, 20)
            XCTAssertEqual(noNote.note, "")
        }

        let unknown = URL(string: "tapbook://log?amount=20&category=Rent")!
        guard case let .prefill(unknownSeed) = LogLink.handoff(unknown, categories: categories, wallets: wallets) else {
            return XCTFail("An unknown category should open the keypad")
        }
        XCTAssertNil(unknownSeed.category)
        XCTAssertEqual(unknownSeed.hint, "No category named Rent.")

        let now = Date(timeIntervalSince1970: 1_000)
        XCTAssertFalse(LogSaveDeduper.accept(key: "same", now: now.addingTimeInterval(1), previousKey: "same", previousAt: now))
        XCTAssertTrue(LogSaveDeduper.accept(key: "same", now: now.addingTimeInterval(5), previousKey: "same", previousAt: now))
        XCTAssertTrue(LogSaveDeduper.accept(key: "other", now: now, previousKey: "same", previousAt: now))
    }

    func testCategoryMatchAcceptsAUniquePrefixOrOneEdit() {
        let names = ["Food", "Transport", "Shopping", "Bills", "Entertainment", "Personal", "Other", "Health"]
        let categories = names.enumerated().map { index, name in
            Category(id: name.lowercased(), name: name, emoji: "•", colorHex: "FFFFFF", sortOrder: index, createdAt: Date(timeIntervalSince1970: 0))
        }
        XCTAssertEqual(LogLink.matchCategory("Healt", in: categories)?.name, "Health")
        XCTAssertEqual(LogLink.matchCategory("healt", in: categories)?.name, "Health")
        XCTAssertEqual(LogLink.matchCategory("Entertainme", in: categories)?.name, "Entertainment")
        XCTAssertEqual(LogLink.matchCategory("FOOD", in: categories)?.name, "Food")
        XCTAssertEqual(LogLink.matchCategory("Healph", in: categories)?.name, "Health")
        XCTAssertNil(LogLink.matchCategory("Rent", in: categories))

        let shop = Category(id: "shopping", name: "Shopping", emoji: "•", colorHex: "FFFFFF", sortOrder: 0, createdAt: Date(timeIntervalSince1970: 0))
        let shoppe = Category(id: "shoppe", name: "Shoppe", emoji: "•", colorHex: "FFFFFF", sortOrder: 1, createdAt: Date(timeIntervalSince1970: 0))
        XCTAssertNil(LogLink.matchCategory("Shop", in: [shop, shoppe]))

        let cat = Category(id: "cat", name: "Cat", emoji: "•", colorHex: "FFFFFF", sortOrder: 0, createdAt: Date(timeIntervalSince1970: 0))
        let car = Category(id: "car", name: "Car", emoji: "•", colorHex: "FFFFFF", sortOrder: 1, createdAt: Date(timeIntervalSince1970: 0))
        XCTAssertNil(LogLink.matchCategory("Caz", in: [cat, car]))

        let health = categories.first { $0.name == "Health" }!
        let url = URL(string: "tapbook://log?amount=40&category=Healt&note=Checkup")!
        guard case let .save(draft) = LogLink.handoff(url, categories: categories, wallets: [
            Wallet(id: "cash", name: "Cash", emoji: "💵", colorHex: "34C759", sortOrder: 0, isArchived: false, isDefault: true, budgetAmount: nil, createdAt: Date(timeIntervalSince1970: 0))
        ]) else {
            return XCTFail("Healt should save as Health")
        }
        XCTAssertEqual(draft.categoryID, health.id)
    }

    func testAmountGroupingPreservesTypedDecimals() {
        XCTAssertEqual(MoneyFormat.entry("12345678.00", code: "INR"), "1,23,45,678.00")
        XCTAssertEqual(MoneyFormat.entry("1234.", code: "INR"), "1,234.")
        XCTAssertEqual(MoneyFormat.entry("1234", code: "USD"), "1234")
    }

    func testWalletPromptPolicy() {
        let ids = ["cash", "bank"]
        XCTAssertEqual(WalletChoice.resolve(fixed: nil, active: ids, ask: true), .choose)
        XCTAssertEqual(WalletChoice.resolve(fixed: nil, active: ids, ask: false), .use(nil))
        XCTAssertEqual(WalletChoice.resolve(fixed: "bank", active: ids, ask: true), .use("bank"))
        XCTAssertEqual(WalletChoice.resolve(fixed: nil, active: ["cash"], ask: true), .use("cash"))
        XCTAssertEqual(WalletChoice.resolve(fixed: nil, active: [], ask: true), .unavailable)
        XCTAssertEqual(WalletChoice.resolve(fixed: "old", active: ids, ask: true), .unavailable)
    }

    func testChosenWalletPersistsForShortcut() throws {
        let store = try makeStore()
        let wallets = store.wallets(includeArchived: false)
        let selected = try XCTUnwrap(wallets.first { $0.id != store.activeWalletID() })
        try ExpenseLogger.commit(amount: 52, categoryID: SeedID.food, walletID: selected.id, note: "Tea", store: store)
        let saved = store.transactions(range: nil, walletID: nil, categoryID: nil, search: nil)
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.walletID, selected.id)
        XCTAssertEqual(saved.first?.note, "Tea")
    }

    func testWidgetCycleRollover() {
        XCTAssertEqual(WidgetOptions.remainingDays(now: date(2024, 2, 29), day: 1, calendar: calendar), 1)
        XCTAssertEqual(WidgetOptions.remainingDays(now: date(2024, 3, 4), day: 5, calendar: calendar), 1)
        XCTAssertTrue(WidgetOptions().hidden)
    }

    func testShortcutCalculation() throws {
        XCTAssertEqual(try ShortcutCalculation.amount("250 + 180 − 30", digits: 2), 400)
        XCTAssertEqual(try ShortcutCalculation.amount("0.1+0.2", digits: 2), 0.3)
        XCTAssertEqual(try ShortcutCalculation.amount(" 120 ", digits: 0), 120)
        XCTAssertThrowsError(try ShortcutCalculation.amount("1.2", digits: 0))
        for input in ["", "2-", "1++2", "1 2", "3-3", "1-2", "1.005", "2*3", "12,500", "1e5", "."] {
            XCTAssertThrowsError(try ShortcutCalculation.amount(input, digits: 2))
        }
    }

    func testShortcutNoteAndWalletValidation() throws {
        let store = try makeStore()
        let now = Date()
        try ExpenseLogger.commit(amount: 25, categoryID: SeedID.food, note: "  tea  ", now: now, store: store)
        XCTAssertThrowsError(try ExpenseLogger.commit(amount: 25, categoryID: SeedID.food, walletID: "missing", note: "tea", store: store))
        XCTAssertThrowsError(try ExpenseLogger.commit(amount: 25, categoryID: "missing", note: "tea", store: store))
        let rows = store.transactions(range: nil, walletID: nil, categoryID: nil, search: nil)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.note, "tea")
    }

    func testIntentSaveWritesOnceUsesTheDefaultWalletAndAllowsABlankNoteForEveryCategory() throws {
        let store = try makeStore()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let when = Date(timeIntervalSince1970: 1_699_000_000)
        let first = try ExpenseLogger.commit(
            amount: 150,
            categoryID: SeedID.food,
            note: "Lunch",
            now: now,
            store: store
        )
        XCTAssertTrue(first.saved)
        let message = first.message
        XCTAssertEqual(message, "Saved \(MoneyFormat.currency(150, code: "INR", locale: Locale(identifier: "en_IN"))) · Food")
        XCTAssertTrue(message.contains("150"))
        XCTAssertTrue(message.contains("· Food"))
        var rows = store.transactions(range: nil, walletID: nil, categoryID: nil, search: nil)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].walletID, SeedID.cash)
        XCTAssertEqual(rows[0].note, "Lunch")
        XCTAssertEqual(rows[0].source, TransactionSource.siri)
        XCTAssertEqual(rows[0].occurredAt.timeIntervalSince1970, now.timeIntervalSince1970, accuracy: 1)

        // The same save a second later is not written and does not claim to be saved.
        let duplicate = try ExpenseLogger.commit(
            amount: 150,
            categoryID: SeedID.food,
            note: "Lunch",
            now: now.addingTimeInterval(1),
            store: store
        )
        XCTAssertFalse(duplicate.saved)
        XCTAssertFalse(duplicate.message.hasPrefix("Saved"))
        XCTAssertTrue(duplicate.message.contains("wasn’t added again"))
        XCTAssertEqual(store.transactions(range: nil, walletID: nil, categoryID: nil, search: nil).count, 1)

        // The same expense for another date is a different entry and is saved.
        let backdated = try ExpenseLogger.commit(
            amount: 150,
            categoryID: SeedID.food,
            note: "Lunch",
            occurredAt: when,
            now: now.addingTimeInterval(2),
            store: store
        )
        XCTAssertTrue(backdated.saved)
        XCTAssertEqual(backdated.message, message)
        let backdatedRows = store.transactions(range: nil, walletID: nil, categoryID: nil, search: nil)
        XCTAssertEqual(backdatedRows.count, 2)
        XCTAssertTrue(backdatedRows.contains { abs($0.occurredAt.timeIntervalSince1970 - when.timeIntervalSince1970) < 1 })

        let later = try ExpenseLogger.commit(
            amount: 150,
            categoryID: SeedID.food,
            note: "Lunch",
            now: now.addingTimeInterval(8),
            store: store
        )
        XCTAssertTrue(later.saved)
        XCTAssertEqual(store.transactions(range: nil, walletID: nil, categoryID: nil, search: nil).count, 3)

        XCTAssertThrowsError(try ExpenseLogger.commit(amount: 0, categoryID: SeedID.food, note: "Lunch", now: now, store: store))
        // A blank note saves for every category, Other included.
        for categoryID in [SeedID.other, SeedID.food, SeedID.bills] {
            let blank = try ExpenseLogger.commit(amount: 20, categoryID: categoryID, note: " ", now: now.addingTimeInterval(9), store: store)
            XCTAssertTrue(blank.saved)
        }
        let blankRows = store.transactions(range: nil, walletID: nil, categoryID: nil, search: nil).filter { $0.note.isEmpty }
        XCTAssertEqual(blankRows.count, 3)
        let noNote = try ExpenseLogger.commit(amount: 21, categoryID: SeedID.other, now: now.addingTimeInterval(9), store: store)
        XCTAssertTrue(noNote.saved)
        let other = try ExpenseLogger.commit(
            amount: 20,
            categoryID: SeedID.other,
            walletID: SeedID.bank,
            note: "Misc",
            now: now.addingTimeInterval(10),
            store: store
        )
        XCTAssertTrue(other.saved)
        XCTAssertTrue(other.message.contains("· Other"))
        rows = store.transactions(range: nil, walletID: SeedID.bank, categoryID: nil, search: nil)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].categoryID, SeedID.other)
    }

    func testWholeRupeesDropTrailingZerosAndAZeroPreviousPeriodIsNotAChange() {
        let whole = MoneyFormat.currency(150, code: "INR", locale: Locale(identifier: "en_IN"))
        XCTAssertFalse(whole.contains(".00"))
        XCTAssertTrue(whole.contains("150"))
        let fraction = MoneyFormat.currency(DecimalCoding.decode("150.50")!, code: "INR", locale: Locale(identifier: "en_IN"))
        XCTAssertTrue(fraction.contains("50"))
        XCTAssertEqual(Analytics.compare(current: 150, previous: 0), .noEarlierSpending)
        guard case let .changed(delta, percent) = Analytics.compare(current: 150, previous: 100) else {
            return XCTFail("Expected a comparison against last period")
        }
        XCTAssertEqual(delta, 50)
        XCTAssertEqual(percent, 50, accuracy: 0.01)
    }

    func testWeekAverageDividesByDaysElapsed() {
        let period = BudgetCycle.weekRange(containing: date(2025, 1, 15), calendar: calendar)
        let summary = Analytics.summarize(
            transactions: [transaction(amount: 90, date: date(2025, 1, 13, 10))],
            budget: nil,
            period: period,
            now: date(2025, 1, 15),
            calendar: calendar
        )
        XCTAssertEqual(summary.daysElapsed, 3)
        XCTAssertEqual(summary.daysInPeriod, 7)
        XCTAssertEqual(summary.dailyAverage, 30)
        XCTAssertEqual(summary.projected, 210)
    }

    func testFilteredDisplayMetrics() throws {
        let store = try makeStore()
        let day = date(2025, 3, 5)
        _ = try store.addTransaction(sample(amount: 60, date: day))
        _ = try store.addTransaction(sample(amount: 90, date: day))
        _ = try store.addTransaction(sample(amount: 20, credit: true, date: day))
        _ = try store.addTransaction(sample(amount: 500, wallet: SeedID.bank, date: day))
        let rows = store.transactions(range: nil, walletID: SeedID.cash, categoryID: nil, search: nil)
        let summary = DisplayMetrics(rows)
        XCTAssertEqual(summary.net, 130)
        XCTAssertEqual(summary.net, Analytics.net(of: rows))
        XCTAssertEqual(summary.gross, 150)
        XCTAssertEqual(summary.credits, 20)
        XCTAssertEqual(summary.count, 3)
        XCTAssertEqual(summary.average, 75)
        XCTAssertNil(DisplayMetrics([]).average)
        XCTAssertNil(DisplayMetrics(rows.filter(\.isCredit)).average)
    }

    func testPreviousCycleAnchorAcrossYear() {
        let now = date(2026, 1, 3)
        let anchor = DisplayMetrics.anchor(period: .month, offset: -1, day: 10, now: now, calendar: calendar)
        XCTAssertTrue(calendar.isDate(anchor, inSameDayAs: date(2025, 12, 9)))
        XCTAssertEqual(DisplayMetrics.anchor(period: .month, offset: 0, day: 10, now: now, calendar: calendar), now)
    }

    func testColourSuggestionsUseLeastUsed() {
        XCTAssertEqual(DisplayMetrics.suggestedColor(["AA", "BB"], used: ["aa"]), "BB")
        XCTAssertEqual(DisplayMetrics.suggestedColor(["AA", "BB"], used: ["AA", "BB", "BB"]), "AA")
    }

    func testTodayWidgetPrivacyChoices() throws {
        var options = WidgetOptions()
        XCTAssertFalse(options.showsToday)
        options.todayOnly = true
        let restored = try JSONDecoder().decode(WidgetOptions.self, from: JSONEncoder().encode(options))
        XCTAssertTrue(restored.showsToday)
        XCTAssertTrue(restored.hidden)
        options.todayOnly = false
        options.hidden = false
        XCTAssertTrue(options.showsToday)
    }

    func testTodayAcrossWalletsWithCreditAndMidnight() throws {
        let store = try makeStore()
        let day = date(2025, 3, 5)
        _ = try store.addTransaction(sample(amount: 80, date: day))
        _ = try store.addTransaction(sample(amount: 50, wallet: SeedID.bank, date: day))
        _ = try store.addTransaction(sample(amount: 10, credit: true, date: day))
        _ = try store.addTransaction(sample(amount: 200, date: date(2025, 3, 4)))
        XCTAssertEqual(store.widgetSnapshot(now: day, calendar: calendar).todaySpendDecimal, 120)
        XCTAssertEqual(store.widgetSnapshot(now: date(2025, 3, 6, 0), calendar: calendar).todaySpendDecimal, 0)
    }

    func testWidgetLoaderReadsTheSameDatabase() throws {
        let store = try makeStore()
        var settings = store.settings()
        settings.monthlyBudget = 200
        settings.cycleStartDay = 1
        try store.save(settings: settings, now: date(2025, 3, 5))
        _ = try store.addTransaction(sample(amount: 80, date: date(2025, 3, 4)))
        _ = try store.addTransaction(sample(amount: 20, credit: true, date: date(2025, 3, 4)))
        let snapshot = WidgetLoader.load(now: date(2025, 3, 5), calendar: calendar, directory: store.directory)
        XCTAssertEqual(snapshot.currencyCode, "INR")
        XCTAssertEqual(snapshot.cycleSpendDecimal, 60)
        XCTAssertEqual(snapshot.todaySpendDecimal, 0)
        XCTAssertEqual(snapshot.budgetDecimal, Optional(Decimal(200)))
        XCTAssertEqual(snapshot.budgetLeftDecimal, Optional(Decimal(140)))
        XCTAssertEqual(snapshot.progressFraction, 0.3, accuracy: 0.001)

        let coded = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(WidgetSnapshot.self, from: coded)
        XCTAssertEqual(decoded.cycleSpendDecimal, 60)
        XCTAssertEqual(WidgetLoader.load(directory: scratch()).currencyCode, "INR")
    }

    func testFailedIntentRollsBackAndCanRetryImmediately() throws {
        let store = try makeStore()
        let db = try SQLiteConnection(path: store.directory.appendingPathComponent("tapbook.sqlite").path)
        try db.execute("CREATE TRIGGER fail_settings BEFORE UPDATE ON meta WHEN NEW.key='settings' BEGIN SELECT RAISE(ABORT,'test'); END")
        let now = Date()
        XCTAssertThrowsError(try ExpenseLogger.commit(amount: 123, categoryID: SeedID.food, now: now, store: store))
        XCTAssertTrue(try store.checkedArchive().transactions.isEmpty)
        try db.execute("DROP TRIGGER fail_settings")
        XCTAssertTrue(try ExpenseLogger.commit(amount: 123, categoryID: SeedID.food, now: now, store: store).saved)
        XCTAssertFalse(try ExpenseLogger.commit(amount: 123, categoryID: SeedID.food, now: now, store: store).saved)
        XCTAssertEqual(try store.checkedArchive().transactions.count, 1)
    }

    func testReadFailureDoesNotExportOrResetSettings() throws {
        let store = try makeStore()
        let db = try SQLiteConnection(path: store.directory.appendingPathComponent("tapbook.sqlite").path)
        try db.execute("UPDATE meta SET value='broken' WHERE key='settings'")
        XCTAssertThrowsError(try store.checkedArchive())
        XCTAssertThrowsError(try store.addTransaction(sample(amount: 12, date: Date())))
        XCTAssertEqual(try db.query("SELECT value FROM meta WHERE key='settings'").first?.text("value"), "broken")
        try db.execute("DROP TABLE transactions")
        XCTAssertThrowsError(try store.checkedRows(range: nil, walletID: nil, categoryID: nil, search: nil))
    }

    func testReorderRollbackAndRestoreSafetyFailure() throws {
        let store = try makeStore()
        let original = try store.checkedArchive()
        let db = try SQLiteConnection(path: store.directory.appendingPathComponent("tapbook.sqlite").path)
        try db.execute("CREATE TRIGGER stop_order BEFORE UPDATE ON wallets WHEN NEW.sort_order=1 BEGIN SELECT RAISE(ABORT,'test'); END")
        XCTAssertThrowsError(try store.reorderWallets(ids: original.wallets.reversed().map(\.id)))
        XCTAssertEqual(try store.checkedArchive().wallets, original.wallets)
        _ = try store.addTransaction(sample(amount: 9, date: Date()))
        XCTAssertThrowsError(try store.replace(with: original) { _ in throw StoreError.invalid("Disk full") })
        XCTAssertEqual(try store.checkedArchive().transactions.count, 1)
    }

    func testLocationChangeCopiesAccessibleStoreAndProtectsMissingStore() throws {
        let suite = UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let old = try makeStore()
        let saved = try old.addTransaction(sample(amount: 12, date: Date()))
        let group = ResolvedStore(mode: .appGroup, directory: scratch(), groupID: "test")
        prefs.set("local", forKey: StoreContinuity.key)
        let migrated = try StoreContinuity.open(group, local: old.directory, defaults: prefs)
        XCTAssertEqual(migrated.transaction(id: saved.id)?.amount, 12)
        // The local copy is kept under another name so it can't block a later switch back.
        XCTAssertFalse(StoreContinuity.exists(old.directory))
        let kept = try FileManager.default.contentsOfDirectory(atPath: old.directory.path)
        XCTAssertTrue(kept.contains { $0.hasPrefix("tapbook-kept-") && $0.hasSuffix(".sqlite") })
        let missing = ResolvedStore(mode: .appGroup, directory: scratch(), groupID: "test")
        XCTAssertThrowsError(try StoreContinuity.open(missing, local: old.directory, defaults: prefs))
        XCTAssertFalse(StoreContinuity.exists(missing.directory))
    }

    func testSwitchBackToFolderWithOldCopyCanStillRestore() throws {
        let suite = UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let folder = scratch()
        let stale = try ExpenseStore(directory: folder)
        _ = try stale.addTransaction(sample(amount: 5, date: Date()))
        let backup = try makeStore()
        let wanted = try backup.addTransaction(sample(amount: 42, date: Date()))
        let archive = try backup.checkedArchive()
        // Storage was last in an app group, and this folder still holds an older copy.
        prefs.set("group.old", forKey: StoreContinuity.key)
        let here = ResolvedStore(mode: .local, directory: folder, groupID: nil)
        XCTAssertThrowsError(try StoreContinuity.open(here, local: folder, defaults: prefs))
        try StoreContinuity.recover(archive, at: folder)
        prefs.set("local", forKey: StoreContinuity.key)
        let restored = try StoreContinuity.open(here, local: folder, defaults: prefs)
        XCTAssertEqual(restored.transaction(id: wanted.id)?.amount, 42)
        XCTAssertEqual(restored.transactions(range: nil, walletID: nil, categoryID: nil, search: nil).count, 1)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("tapbook-kept-") && $0.hasSuffix(".sqlite") })
    }

    func testRecoverLeavesDatabaseInPlaceWhenBackupIsInvalid() throws {
        let folder = scratch()
        let existing = try ExpenseStore(directory: folder)
        let saved = try existing.addTransaction(sample(amount: 7, date: Date()))
        var broken = try existing.checkedArchive()
        broken.format = "not-tapbook"
        XCTAssertThrowsError(try StoreContinuity.recover(broken, at: folder))
        XCTAssertTrue(StoreContinuity.exists(folder))
        XCTAssertEqual(existing.transaction(id: saved.id)?.amount, 7)
    }

    func testFirstLaunchThatStoppedBeforeSeedingOpens() throws {
        let suite = UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let folder = scratch()
        _ = try ExpenseStore(directory: folder, seedIfEmpty: false)
        XCTAssertTrue(StoreContinuity.exists(folder))
        let here = ResolvedStore(mode: .local, directory: folder, groupID: nil)
        let store = try StoreContinuity.open(here, local: folder, defaults: prefs)
        XCTAssertFalse(store.wallets(includeArchived: true).isEmpty)
        XCTAssertFalse(store.categories().isEmpty)
    }

    func testPortablePreferencesRoundTrip() throws {
        let suite = UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let folder = scratch()
        let item = TapTemplate(title: "Tea", categoryID: "food", walletID: "cash", amount: 20, code: "INR", credit: false, note: "")
        let payload = PortablePreferences(text: ["tapbook.stars":"abc", "categoryLimit.INR.overall.food":"500", "accent":"Mint", "bookLock":"false"], switches: ["tapbook.calc":true], templates: [item])
        try payload.apply(defaults: prefs, folder: folder)
        var archive = try makeStore().checkedArchive()
        archive.personalisation = try JSONEncoder().encode(PortablePreferences.capture(defaults: prefs, folder: folder))
        let data = try XCTUnwrap(ArchiveCoding.decode(ArchiveCoding.encode(archive)).personalisation)
        let result = try JSONDecoder().decode(PortablePreferences.self, from: data)
        XCTAssertEqual(result.templates.first?.id, item.id)
        XCTAssertEqual(result.text["tapbook.stars"], "abc")
        XCTAssertEqual(result.text["categoryLimit.INR.overall.food"], "500")
        XCTAssertEqual(result.switches["tapbook.calc"], true)
        XCTAssertNil(result.text["bookLock"])
    }

    func testSafeCSVAndLiteralNotes() throws {
        XCTAssertEqual(CSVExporter.escape(" =1+1"), "' =1+1")
        let url = try ExportFiles.write(text: "₹🍔", name: "test.csv", directory: scratch())
        XCTAssertEqual(Array(try Data(contentsOf: url).prefix(3)), [239,187,191])
        XCTAssertNil(LogLink.parseAmount("1.2.3"))
        let link = try XCTUnwrap(URL(string: "tapbook://log?note=C%2B%2B%20%2520"))
        XCTAssertEqual(LogLink.parse(link)?.note, "C++ %20")
    }

    func testSelectionKeepsReviewedBytesWhenFilesCopyDisappears() throws {
        let store = try makeStore()
        _ = try store.addTransaction(sample(amount: 99, date: Date()))
        let data = try ArchiveCoding.encode(store.checkedArchive())
        let url = try ExportFiles.write(data: data, name: "Saved copy.tapbook", directory: scratch())
        let selection = try BackupSelection(file: url)
        try FileManager.default.removeItem(at: url)
        XCTAssertEqual(selection.entries, 1)
        XCTAssertEqual(selection.name, "Saved copy.tapbook")
        XCTAssertEqual(selection.data, data)
        XCTAssertThrowsError(try BackupSelection(file: url))
    }

    func testSelectionRejectsInvalidFilesWithoutChangingData() throws {
        let store = try makeStore()
        let tx = try store.addTransaction(sample(amount: 45, date: Date()))
        let url = try ExportFiles.write(data: Data("not a backup".utf8), name: "Bad.tapbook", directory: scratch())
        XCTAssertThrowsError(try BackupSelection(file: url))
        XCTAssertNotNil(store.transaction(id: tx.id))
    }

    // MARK: Sync groundwork (schema 3)

    func testDeletedExpenseIsHiddenKeptAndListedForSync() throws {
        let store = try makeStore()
        let saved = try store.addTransaction(sample(amount: 25, note: "Tea", date: date(2025, 3, 5)))
        try store.clearSyncChanges(store.pendingSyncChanges())
        XCTAssertTrue(try store.pendingSyncChanges().isEmpty)

        let removed = try XCTUnwrap(try store.deleteTransaction(id: saved.id))
        XCTAssertNil(store.transaction(id: saved.id))
        XCTAssertTrue(store.transactions(range: nil, walletID: nil, categoryID: nil, search: nil).isEmpty)
        XCTAssertTrue(try store.checkedArchive().transactions.isEmpty)
        let db = try rawDatabase(store)
        let row = try XCTUnwrap(try db.query("SELECT deleted_at, updated_at FROM transactions WHERE id = ?", [.text(saved.id)]).first)
        XCTAssertNotNil(row.optionalText("deleted_at"))
        XCTAssertEqual(try store.pendingSyncChanges().map(\.rowID), [saved.id])
        XCTAssertEqual(try store.pendingSyncChanges().map(\.entity), [.transactions])

        try store.restore(removed)
        XCTAssertEqual(store.transaction(id: saved.id)?.note, "Tea")
        let back = try XCTUnwrap(try db.query("SELECT deleted_at, updated_at FROM transactions WHERE id = ?", [.text(saved.id)]).first)
        XCTAssertNil(back.optionalText("deleted_at"))
        XCTAssertGreaterThanOrEqual(back.double("updated_at"), row.double("updated_at"))
    }

    func testDeletedWalletAndCategoryStayHiddenAndNamesCanBeReused() throws {
        let store = try makeStore()
        let wallet = try store.addWallet(name: "Travel", emoji: "✈️", colorHex: "4C8DFF", budget: nil)
        let category = try store.addCategory(name: "Fuel", emoji: "⛽", colorHex: "F0B429")
        try store.deleteWallet(id: wallet.id)
        try store.deleteCategory(id: category.id)
        XCTAssertFalse(store.wallets(includeArchived: true).contains { $0.id == wallet.id })
        XCTAssertFalse(store.categories().contains { $0.id == category.id })
        let again = try store.addWallet(name: "Travel", emoji: "✈️", colorHex: "4C8DFF", budget: nil)
        XCTAssertEqual(store.wallets(includeArchived: true).filter { $0.name == "Travel" }.map(\.id), [again.id])
        let pending = Set(try store.pendingSyncChanges().map(\.rowID))
        XCTAssertTrue(pending.isSuperset(of: [wallet.id, category.id, again.id]))
        // A wallet whose only expenses were deleted can be deleted too.
        let spare = try store.addWallet(name: "Spare", emoji: "👛", colorHex: "34C759", budget: nil)
        let entry = try store.addTransaction(sample(amount: 5, wallet: spare.id, date: date(2025, 3, 5)))
        XCTAssertThrowsError(try store.deleteWallet(id: spare.id))
        _ = try store.deleteTransaction(id: entry.id)
        XCTAssertNoThrow(try store.deleteWallet(id: spare.id))
    }

    func testWalletAndCategoryEditsGetANewChangeTime() throws {
        let store = try makeStore()
        try store.clearSyncChanges(store.pendingSyncChanges())
        let db = try rawDatabase(store)
        let before = try XCTUnwrap(try db.query("SELECT updated_at FROM wallets WHERE id = ?", [.text(SeedID.bank)]).first).double("updated_at")
        try store.reorderWallets(ids: [SeedID.bank, SeedID.cash, SeedID.card])
        let after = try XCTUnwrap(try db.query("SELECT updated_at FROM wallets WHERE id = ?", [.text(SeedID.bank)]).first).double("updated_at")
        XCTAssertGreaterThan(after, before)
        var food = try XCTUnwrap(store.categories().first { $0.id == SeedID.food })
        food.name = "Eating out"
        try store.updateCategory(food)
        let pending = try store.pendingSyncChanges()
        XCTAssertTrue(pending.contains { $0.entity == .categories && $0.rowID == SeedID.food })
        XCTAssertTrue(pending.contains { $0.entity == .wallets && $0.rowID == SeedID.bank })
        XCTAssertFalse(pending.contains { $0.entity == .categories && $0.rowID == SeedID.transport })
    }

    func testOnlySyncedSettingsAreListedForSync() throws {
        let store = try makeStore()
        try store.clearSyncChanges(store.pendingSyncChanges())
        _ = try store.addTransaction(sample(amount: 9, wallet: SeedID.bank, date: date(2025, 3, 5)))
        XCTAssertFalse(try store.pendingSyncChanges().contains { $0.entity == .settings })
        var settings = store.settings()
        settings.currencyCode = "USD"
        try store.save(settings: settings)
        XCTAssertTrue(try store.pendingSyncChanges().contains { $0.entity == .settings && $0.rowID == "settings" })
    }

    func testClearingSyncChangesKeepsALaterEdit() throws {
        let store = try makeStore()
        var saved = try store.addTransaction(sample(amount: 12, date: date(2025, 3, 5)))
        let sent = try store.pendingSyncChanges()
        Thread.sleep(forTimeInterval: 0.01)
        saved.amount = 13
        try store.updateTransaction(saved)
        try store.clearSyncChanges(sent)
        XCTAssertEqual(try store.pendingSyncChanges().map(\.rowID), [saved.id])
    }

    func testRowsArrivingFromTheCloudAreNotListedAgain() throws {
        let store = try makeStore()
        let saved = try store.addTransaction(sample(amount: 12, date: date(2025, 3, 5)))
        try store.clearSyncChanges(store.pendingSyncChanges())
        let db = try rawDatabase(store)
        try db.execute("INSERT INTO meta (key, value) VALUES ('sync.applying', '1')")
        try db.run("UPDATE transactions SET note = 'from iPad', updated_at = 5 WHERE id = ?", [.text(saved.id)])
        try db.execute("DELETE FROM meta WHERE key = 'sync.applying'")
        XCTAssertTrue(try store.pendingSyncChanges().isEmpty)
        let row = try XCTUnwrap(try db.query("SELECT updated_at FROM transactions WHERE id = ?", [.text(saved.id)]).first)
        XCTAssertEqual(row.double("updated_at"), 5)
        XCTAssertEqual(store.transaction(id: saved.id)?.note, "from iPad")
    }

    func testVersion1StoreUpgradesToSchema3AndListsEverythingForTheFirstUpload() throws {
        let directory = scratch()
        try ExpenseStore.makeVersion1Database(at: directory)
        let connection = try SQLiteConnection(path: directory.appendingPathComponent("tapbook.sqlite").path)
        let stamp = Date(timeIntervalSince1970: 1_700_000_000).timeIntervalSince1970
        try connection.run(
            "INSERT INTO wallets (id, name, emoji, color_hex, sort_order, is_archived, is_default, budget_amount, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
            [.text("w"), .text("Cash"), .text("💵"), .text("34C759"), .int(0), .int(0), .int(1), .null, .double(stamp)]
        )
        try connection.run(
            "INSERT INTO categories (id, name, emoji, color_hex, sort_order, created_at) VALUES (?, ?, ?, ?, ?, ?)",
            [.text("c"), .text("Food"), .text("🍔"), .text("FF5A36"), .int(0), .double(stamp)]
        )
        try connection.run(
            "INSERT INTO transactions (id, wallet_id, category_id, amount, is_credit, note, occurred_at, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
            [.text("t"), .text("w"), .text("c"), .text("12.50"), .int(0), .text("legacy"), .double(stamp), .double(stamp), .double(stamp)]
        )
        connection.close()

        let store = try ExpenseStore(directory: directory, seedIfEmpty: false)
        XCTAssertEqual(store.schemaVersion(), 3)
        XCTAssertEqual(store.transaction(id: "t")?.note, "legacy")
        let pending = Set(try store.pendingSyncChanges().map { "\($0.entity.rawValue)/\($0.rowID)" })
        XCTAssertEqual(pending, ["wallets/w", "categories/c", "transactions/t"])
        let db = try rawDatabase(store)
        XCTAssertEqual(try XCTUnwrap(try db.query("SELECT updated_at FROM wallets WHERE id = 'w'").first).double("updated_at"), stamp)
        let reopened = try ExpenseStore(directory: directory, seedIfEmpty: false)
        XCTAssertEqual(reopened.schemaVersion(), 3)
        XCTAssertEqual(try reopened.pendingSyncChanges().count, 3)
    }

    func testRestoreHidesRowsMissingFromTheBackupAndBringsBackOnesInIt() throws {
        let store = try makeStore()
        let kept = try store.addTransaction(sample(amount: 10, note: "Kept", date: date(2025, 3, 5)))
        let archive = try store.checkedArchive()
        let extra = try store.addTransaction(sample(amount: 20, note: "Extra", date: date(2025, 3, 6)))
        _ = try store.deleteTransaction(id: kept.id)
        try store.replace(with: archive)
        XCTAssertEqual(store.transactions(range: nil, walletID: nil, categoryID: nil, search: nil).map(\.note), ["Kept"])
        XCTAssertNil(store.transaction(id: extra.id))
        let db = try rawDatabase(store)
        XCTAssertNotNil(try XCTUnwrap(try db.query("SELECT deleted_at FROM transactions WHERE id = ?", [.text(extra.id)]).first).optionalText("deleted_at"))
        let pending = Set(try store.pendingSyncChanges().map(\.rowID))
        XCTAssertTrue(pending.isSuperset(of: [kept.id, extra.id]))
        XCTAssertEqual(store.wallets(includeArchived: true).count, 3)
        XCTAssertEqual(store.categories().count, 8)
    }

    // MARK: Cloud sign-in

    func testSignInCodeReadsTypedAndPastedText() {
        XCTAssertEqual(SignInCode.clean("12345678"), "12345678")
        XCTAssertEqual(SignInCode.clean(" 1234 5678\n"), "12345678")
        XCTAssertEqual(SignInCode.clean("Sent 28/12/2026. Your code: 12345678"), "12345678")
        XCTAssertEqual(SignInCode.clean("123456789"), "12345678")
        XCTAssertEqual(SignInCode.clean("12a"), "12")
        XCTAssertEqual(SignInCode.clean("no code"), "")
    }

    func testUnknownEmailReadsAsNoAccount() {
        XCTAssertEqual(SignInMessage.text(for: "otp_disabled"), SignInMessage.noAccount)
        XCTAssertEqual(SignInMessage.text(for: "signup_disabled"), SignInMessage.noAccount)
        XCTAssertEqual(SignInMessage.text(for: nil, message: "Signups not allowed for otp"), SignInMessage.noAccount)
        XCTAssertEqual(SignInMessage.text(for: "otp_expired", message: "Signups not allowed for otp"), SignInMessage.text(for: "otp_expired"))
        XCTAssertNil(SignInMessage.text(for: nil, message: "Something else"))
        XCTAssertNotEqual(SignInMessage.text(for: "email_provider_disabled"), SignInMessage.noAccount)
    }

    func testSignInEmailCatchesSlips() {
        XCTAssertTrue(SignInEmail.looksValid(" Name@Example.com "))
        XCTAssertEqual(SignInEmail.clean(" Name@Example.com "), "name@example.com")
        for slip in ["", "name", "name@", "@example.com", "name@example", "name@example.", "a b@example.com", "a@b@example.com"] {
            XCTAssertFalse(SignInEmail.looksValid(slip), slip)
        }
    }

    func testAnotherCodeCanBeSentAfterAMinute() {
        let sent = Date(timeIntervalSince1970: 1_800_000_000)
        let pending = PendingSignIn(email: "name@example.com", sentAt: sent)
        XCTAssertEqual(pending.secondsUntilResend(at: sent), 60)
        XCTAssertEqual(pending.secondsUntilResend(at: sent.addingTimeInterval(20)), 40)
        XCTAssertEqual(pending.secondsUntilResend(at: sent.addingTimeInterval(90)), 0)
    }

    func testAutoFillsLeadingSpaceIsNotADigit() {
        XCTAssertEqual(SignInCode.clean(" "), "")
        XCTAssertEqual(SignInCode.clean(" 12345678"), "12345678")
    }

    // MARK: Cloud rows

    func testCloudTimeKeepsMicrosecondsAndReadsPostgresFormats() throws {
        let seconds = 1_766_860_000.123456
        let text = CloudTime.string(seconds)
        XCTAssertTrue(text.hasSuffix(".123456Z"), text)
        XCTAssertEqual(try XCTUnwrap(CloudTime.seconds(text)), seconds, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(CloudTime.seconds("2025-12-27T18:25:10.5+00:00")), 1_766_859_910.5, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(CloudTime.seconds("2025-12-27T18:25:10+00")), 1_766_859_910, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(CloudTime.seconds("2025-12-27T23:55:10+05:30")), 1_766_859_910, accuracy: 0.000001)
        XCTAssertNil(CloudTime.seconds("yesterday"))
        XCTAssertEqual(CloudTime.string(10.9999999), "1970-01-01T00:00:11.000000Z")
    }

    func testCloudRowsCarryHiddenRowsAndExactAmounts() throws {
        let store = try makeStore()
        let saved = try store.addTransaction(sample(amount: DecimalCoding.decode("1234.56")!, note: "Rent", date: date(2025, 3, 5)))
        _ = try store.deleteTransaction(id: saved.id)
        let rows = try store.cloudRows(for: [
            SyncChange(entity: .transactions, rowID: saved.id, changedAt: 0),
            SyncChange(entity: .wallets, rowID: SeedID.cash, changedAt: 0),
            SyncChange(entity: .settings, rowID: "settings", changedAt: 1_700_000_000)
        ])
        let expense = try XCTUnwrap(rows[.transactions]?.first)
        XCTAssertEqual(expense["amount"] as? String, "1234.56")
        XCTAssertEqual(expense["note"] as? String, "Rent")
        XCTAssertNotNil(expense["deleted_at"] as? String)
        let cash = try XCTUnwrap(rows[.wallets]?.first)
        XCTAssertEqual(cash["is_default"] as? Bool, true)
        XCTAssertTrue(cash["budget_amount"] is NSNull)
        XCTAssertTrue(cash["deleted_at"] is NSNull)
        let settings = try XCTUnwrap(rows[.settings]?.first)
        XCTAssertEqual(settings["currency_code"] as? String, "INR")
        XCTAssertEqual(settings["updated_at"] as? String, CloudTime.string(1_700_000_000))
        // Every row of a table has the same keys, as Supabase's bulk insert needs.
        XCTAssertEqual(Set(expense.keys).count, 11)
    }

    func testCloudRowsApplyQuietlyAndKeepANewerLocalEdit() throws {
        let store = try makeStore()
        var mine = try store.addTransaction(sample(amount: 10, note: "Mine", date: date(2025, 3, 5)))
        try store.clearSyncChanges(store.pendingSyncChanges())
        let remoteNew = cloudExpense(id: "from-ipad", amount: "42.10", note: "Lunch", updated: date(2025, 3, 6).timeIntervalSince1970)
        try store.applyCloudRows(.transactions, rows: [remoteNew])
        XCTAssertEqual(store.transaction(id: "from-ipad")?.amount, DecimalCoding.decode("42.10"))
        XCTAssertTrue(try store.pendingSyncChanges().isEmpty)

        // A newer unsent edit here wins over an older copy from the cloud.
        mine.note = "Edited here"
        try store.updateTransaction(mine)
        let older = cloudExpense(id: mine.id, amount: "10", note: "Old", updated: date(2025, 3, 1).timeIntervalSince1970)
        try store.applyCloudRows(.transactions, rows: [older])
        XCTAssertEqual(store.transaction(id: mine.id)?.note, "Edited here")
        XCTAssertEqual(try store.pendingSyncChanges().map(\.rowID), [mine.id])

        // A newer copy from the cloud replaces it, and the local change is dropped.
        let newer = cloudExpense(id: mine.id, amount: "11", note: "From iPad", updated: Date().addingTimeInterval(60).timeIntervalSince1970)
        try store.applyCloudRows(.transactions, rows: [newer])
        XCTAssertEqual(store.transaction(id: mine.id)?.note, "From iPad")
        XCTAssertTrue(try store.pendingSyncChanges().isEmpty)

        // A delete from the cloud hides the expense.
        var gone = newer
        gone["deleted_at"] = CloudTime.string(Date().addingTimeInterval(61).timeIntervalSince1970)
        gone["updated_at"] = gone["deleted_at"]
        try store.applyCloudRows(.transactions, rows: [gone])
        XCTAssertNil(store.transaction(id: mine.id))
        XCTAssertTrue(try store.pendingSyncChanges().isEmpty)
    }

    func testCloudSettingsApplyButKeepTheLastWalletOnThisDevice() throws {
        let store = try makeStore()
        _ = try store.addTransaction(sample(amount: 5, wallet: SeedID.bank, date: date(2025, 3, 5)))
        try store.clearSyncChanges(store.pendingSyncChanges())
        try store.applyCloudRows(.settings, rows: [[
            "currency_code": "USD", "monthly_budget": "900", "cycle_start_day": 15,
            "budget_scope": "perWallet", "updated_at": CloudTime.string(Date().timeIntervalSince1970), "server_rev": 7
        ]])
        let settings = store.settings()
        XCTAssertEqual(settings.currencyCode, "USD")
        XCTAssertEqual(settings.monthlyBudget, 900)
        XCTAssertEqual(settings.cycleStartDay, 15)
        XCTAssertEqual(settings.budgetScope, .perWallet)
        XCTAssertEqual(settings.lastWalletID, SeedID.bank)
        XCTAssertTrue(try store.pendingSyncChanges().isEmpty)
    }

    func testTidyBringsBackAWalletAnExpenseStillUsesAndKeepsOneDefault() throws {
        let store = try makeStore()
        let travel = try store.addWallet(name: "Travel", emoji: "✈️", colorHex: "4C8DFF", budget: nil)
        let entry = try store.addTransaction(sample(amount: 5, wallet: travel.id, date: date(2025, 3, 5)))
        let hidden = cloudWallet(id: travel.id, name: "Travel", isDefault: true, deleted: Date().addingTimeInterval(30).timeIntervalSince1970)
        try store.applyCloudRows(.wallets, rows: [hidden])
        XCTAssertFalse(store.wallets(includeArchived: true).contains { $0.id == travel.id })
        try store.tidyAfterCloudPull()
        XCTAssertTrue(store.wallets(includeArchived: true).contains { $0.id == travel.id })
        XCTAssertNotNil(store.transaction(id: entry.id))
        XCTAssertEqual(store.wallets(includeArchived: false).filter(\.isDefault).count, 1)
        XCTAssertTrue(try store.pendingSyncChanges().contains { $0.rowID == travel.id })
    }

    func testFirstSyncHelpers() throws {
        let store = try makeStore()
        XCTAssertTrue(try store.isBlankForCloud())
        try store.clearAllSyncChanges()
        try store.listEverythingForCloud(includeSettings: false)
        XCTAssertEqual(try store.pendingSyncChanges().count, 11)
        try store.listEverythingForCloud(includeSettings: true)
        XCTAssertEqual(try store.pendingSyncChanges().count, 12)
        _ = try store.addTransaction(sample(amount: 5, date: date(2025, 3, 5)))
        XCTAssertFalse(try store.isBlankForCloud())

        try store.setCloudCursor(.wallets, 41)
        XCTAssertEqual(store.cloudCursor(.wallets), 41)
        try store.resetCloudCursors()
        XCTAssertEqual(store.cloudCursor(.wallets), 0)
        XCTAssertEqual(ExpenseStore.highestRevision(in: [["server_rev": 3], ["server_rev": NSNumber(value: 9)]]), 9)

        try store.hideRowsMissingFromCloud(.wallets, keeping: [SeedID.cash])
        XCTAssertEqual(store.wallets(includeArchived: true).map(\.id), [SeedID.cash])
    }

    private func cloudExpense(id: String, amount: String, note: String, updated: Double) -> CloudRow {
        [
            "id": id, "wallet_id": SeedID.cash, "category_id": SeedID.food, "amount": amount,
            "is_credit": false, "note": note,
            "occurred_at": CloudTime.string(date(2025, 3, 5).timeIntervalSince1970),
            "created_at": CloudTime.string(updated), "updated_at": CloudTime.string(updated),
            "source": "app", "deleted_at": NSNull(), "server_rev": 1
        ]
    }

    private func cloudWallet(id: String, name: String, isDefault: Bool, deleted: Double?) -> CloudRow {
        let stamp = deleted ?? Date().timeIntervalSince1970
        return [
            "id": id, "name": name, "emoji": "✈️", "color_hex": "4C8DFF", "sort_order": 3,
            "is_archived": false, "is_default": isDefault, "budget_amount": NSNull(),
            "created_at": CloudTime.string(stamp), "updated_at": CloudTime.string(stamp),
            "deleted_at": deleted.map { CloudTime.string($0) as Any } ?? NSNull(), "server_rev": 2
        ]
    }

    func testChangeTimeNeverMovesBackwardsAndOldTriggersAreReplaced() throws {
        let store = try makeStore()
        let db = try rawDatabase(store)
        let future = Date().addingTimeInterval(3600).timeIntervalSince1970
        try db.execute("INSERT INTO meta (key, value) VALUES ('sync.applying', '1')")
        try db.run("UPDATE categories SET updated_at = ? WHERE id = ?", [.double(future), .text(SeedID.food)])
        try db.execute("DELETE FROM meta WHERE key = 'sync.applying'")
        var food = try XCTUnwrap(store.categories().first { $0.id == SeedID.food })
        food.name = "Meals"
        try store.updateCategory(food)
        let stamp = try XCTUnwrap(try db.query("SELECT updated_at FROM categories WHERE id = ?", [.text(SeedID.food)]).first).double("updated_at")
        XCTAssertGreaterThan(stamp, future)

        // A store whose triggers are from an earlier build gets the current ones on open.
        try db.execute("UPDATE meta SET value = '1' WHERE key = 'sync.triggers'")
        try db.execute("DROP TRIGGER sync_categories_update")
        let reopened = try ExpenseStore(directory: store.directory)
        XCTAssertEqual(try XCTUnwrap(try db.query("SELECT value FROM meta WHERE key = 'sync.triggers'").first).text("value"), ExpenseStore.syncTriggerVersion)
        try reopened.clearSyncChanges(reopened.pendingSyncChanges())
        food.name = "Food"
        try reopened.updateCategory(food)
        XCTAssertEqual(try reopened.pendingSyncChanges().map(\.rowID), [SeedID.food])
    }

    // MARK: Synced preferences

    func testSyncedPreferencesCaptureApplyAndMerge() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let folder = scratch()
        defaults.set("5000", forKey: "categoryLimit.INR.all.food")
        defaults.set("", forKey: "categoryLimit.INR.all.bills")
        defaults.set("dark", forKey: "tapbook.appearance")
        let tea = TapTemplate(title: "Tea", categoryID: SeedID.food, walletID: SeedID.cash,
                              amount: DecimalCoding.decode("12.50")!, code: "INR", credit: false, note: "")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode([tea]).write(to: folder.appendingPathComponent("TapTemplates.json"))

        let local = try SyncedPreferences.capture(defaults: defaults, folder: folder)
        XCTAssertEqual(local.categoryLimits, ["categoryLimit.INR.all.food": "5000"])
        XCTAssertEqual(local.templates.map(\.title), ["Tea"])
        let json = try local.canonicalJSON()
        XCTAssertFalse(json.contains("appearance"))
        XCTAssertEqual(try SyncedPreferences(json: json).canonicalJSON(), json)
        XCTAssertEqual(try SyncedPreferences.canonical(Data(json.utf8)), json)

        let bus = TapTemplate(title: "Bus", categoryID: SeedID.transport, walletID: SeedID.cash,
                              amount: 20, code: "INR", credit: false, note: "")
        let cloud = SyncedPreferences(categoryLimits: ["categoryLimit.INR.all.food": "6000",
                                                       "categoryLimit.INR.all.fuel": "900"], templates: [bus])
        let combined = local.merged(over: cloud)
        XCTAssertEqual(combined.categoryLimits["categoryLimit.INR.all.food"], "6000")
        XCTAssertEqual(combined.categoryLimits.count, 2)
        XCTAssertEqual(combined.templates.map(\.title), ["Bus", "Tea"])

        try cloud.apply(defaults: defaults, folder: folder)
        XCTAssertEqual(defaults.string(forKey: "categoryLimit.INR.all.food"), "6000")
        XCTAssertNil(defaults.string(forKey: "categoryLimit.INR.all.bills"))
        XCTAssertEqual(defaults.string(forKey: "tapbook.appearance"), "dark")
        XCTAssertEqual(try SyncedPreferences.capture(defaults: defaults, folder: folder).templates.map(\.title), ["Bus"])
    }

    func testPreferencesTravelWithTheSettingsRow() throws {
        let store = try makeStore()
        try store.clearSyncChanges(store.pendingSyncChanges())
        let settingsChange = SyncChange(entity: .settings, rowID: "settings", changedAt: 1)
        XCTAssertNil(try store.cloudRows(for: [settingsChange])[.settings]?.first?["preferences"])

        let json = #"{"categoryLimits":{"categoryLimit.INR.all.food":"5000"},"templates":[]}"#
        XCTAssertTrue(try store.notePreferences(json))
        XCTAssertFalse(try store.notePreferences(json))
        XCTAssertEqual(try store.pendingSyncChanges().map(\.entity), [.settings])
        let sent = try XCTUnwrap(try store.cloudRows(for: [settingsChange])[.settings]?.first?["preferences"] as? [String: Any])
        XCTAssertEqual((sent["categoryLimits"] as? [String: String])?["categoryLimit.INR.all.food"], "5000")

        try store.clearSyncChanges(store.pendingSyncChanges())
        try store.applyCloudRows(.settings, rows: [[
            "currency_code": "INR", "monthly_budget": NSNull(), "cycle_start_day": 1, "budget_scope": "overall",
            "preferences": ["templates": [Any](), "categoryLimits": ["categoryLimit.INR.all.food": "7000"]] as [String: Any],
            "updated_at": CloudTime.string(Date().timeIntervalSince1970), "server_rev": 9
        ]])
        XCTAssertEqual(store.syncValue("preferences"), #"{"categoryLimits":{"categoryLimit.INR.all.food":"7000"},"templates":[]}"#)
        XCTAssertTrue(try store.pendingSyncChanges().isEmpty)
    }

    private func rawDatabase(_ store: ExpenseStore) throws -> SQLiteConnection {
        try SQLiteConnection(path: store.directory.appendingPathComponent("tapbook.sqlite").path)
    }

    private func makeStore() throws -> ExpenseStore {
        try ExpenseStore(directory: scratch())
    }

    private func scratch() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tapbook-\(UUID().uuidString)", isDirectory: true)
        directories.append(url)
        return url
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        midnight(year, month, day).addingTimeInterval(TimeInterval(hour) * 3600)
    }

    private func midnight(_ year: Int, _ month: Int, _ day: Int) -> Date {
        BudgetCycle.dateOn(year: year, month: month, day: day, calendar: calendar)
    }

    private func sample(
        amount: Decimal,
        wallet: String = SeedID.cash,
        category: String = SeedID.food,
        note: String = "",
        credit: Bool = false,
        date: Date,
        source: String = TransactionSource.app
    ) -> TransactionDraft {
        TransactionDraft(
            walletID: wallet,
            categoryID: category,
            amount: amount,
            isCredit: credit,
            note: note,
            occurredAt: date,
            source: source
        )
    }

    private func transaction(
        amount: Decimal,
        category: String = "food",
        credit: Bool = false,
        date: Date
    ) -> Transaction {
        Transaction(
            id: UUID().uuidString,
            walletID: "w",
            categoryID: category,
            amount: amount,
            isCredit: credit,
            note: "",
            occurredAt: date,
            createdAt: date,
            updatedAt: date,
            source: TransactionSource.app
        )
    }

    private var posix: Locale { Locale(identifier: "en_US_POSIX") }
}
