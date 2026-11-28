import SQLite3
import XCTest

final class LogStoreTests: XCTestCase {
    private let midnight = ISO8601DateFormatter().date(from: "2026-11-20T00:00:00Z")!

    private func databaseURL() -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("log.sqlite")
    }

    func testFirstLaunchPaywallIsClaimedOnlyOnceAcrossConnections() async throws {
        let url = databaseURL()
        let first = LogStore(url: url)
        let initial = try await first.begin(now: midnight, zone: .gmt, free: false, offerFirstLaunchPaywall: true)
        XCTAssertEqual(initial.state.firstLaunchPaywallPending, true)

        let reopened = LogStore(url: url)
        let pending = try await reopened.begin(now: midnight, zone: .gmt, free: false, offerFirstLaunchPaywall: true)
        XCTAssertEqual(pending.state.firstLaunchPaywallPending, true)
        async let firstOffer = first.resolveFirstLaunchPaywall(now: midnight, free: false)
        async let secondOffer = reopened.resolveFirstLaunchPaywall(now: midnight, free: false)
        let (a, b) = try await (firstOffer, secondOffer)
        XCTAssertNotEqual(a.shouldPresent, b.shouldPresent)

        let nextLaunch = try await LogStore(url: url).begin(now: midnight, zone: .gmt, free: false,
                                                           offerFirstLaunchPaywall: true)
        XCTAssertEqual(nextLaunch.state.firstLaunchPaywallPending, false)
    }

    func testFirstLaunchPaywallSkipsExistingAndPurchasedInstallations() async throws {
        let oldURL = databaseURL()
        _ = try await LogStore(url: oldURL).begin(now: midnight, zone: .gmt, free: false)
        let existing = try await LogStore(url: oldURL).begin(now: midnight, zone: .gmt, free: false,
                                                            offerFirstLaunchPaywall: true)
        XCTAssertNil(existing.state.firstLaunchPaywallPending)

        let legacy = try await LogStore(url: databaseURL()).begin(now: midnight, zone: .gmt, free: false,
                                                                 legacyTrial: true, expired: true,
                                                                 offerFirstLaunchPaywall: true)
        XCTAssertNil(legacy.state.firstLaunchPaywallPending)

        let paid = LogStore(url: databaseURL())
        _ = try await paid.begin(now: midnight, zone: .gmt, free: false, offerFirstLaunchPaywall: true)
        _ = try await paid.apply(.init(kind: .pro, date: midnight, originalDate: midnight, revoked: false))
        let offer = try await paid.resolveFirstLaunchPaywall(now: midnight, free: false)
        XCTAssertFalse(offer.shouldPresent)
        XCTAssertEqual(offer.snapshot.state.firstLaunchPaywallPending, false)
        XCTAssertTrue(offer.snapshot.state.entitlement.purchasedPro)
    }

    func testRapidAddsDeduplicateAndUndoKeepsTombstoneAcrossMidnight() async throws {
        let url = databaseURL()
        let store = LogStore(url: url)
        let beforeMidnight = midnight.addingTimeInterval(-60)
        let start = try await store.begin(now: beforeMidnight, zone: .gmt, free: false)
        XCTAssertEqual(start.state.preferences.activeGroup.amounts, CupPresetSet.defaults)
        XCTAssertNil(start.state.preferences.goal)

        let entries = [150_000, 250_000, 500_000].map {
            DrinkEntry(volume: $0, date: beforeMidnight, zone: .gmt, now: beforeMidnight)
        }
        for entry in entries { _ = try await store.add(entry, milestone: true) }
        let duplicate = try await store.add(entries[2], milestone: false)
        XCTAssertEqual(duplicate.day("2026-11-19").total, 900_000)
        XCTAssertEqual(duplicate.day("2026-11-19").entries.count, 3)

        let undo = try await store.delete(entries[2].id, now: midnight)
        XCTAssertEqual(undo.day("2026-11-19").total, 400_000)
        XCTAssertEqual(undo.day("2026-11-20").total, 0)
        let retry = try await LogStore(url: url).add(entries[2], milestone: true)
        XCTAssertEqual(retry.day("2026-11-19").total, 400_000)
        XCTAssertEqual(retry.day("2026-11-19").entries.map(\.id), [entries[1].id, entries[0].id])
    }

    func testEditFreezesZoneUnlessTimeChangesAndExportsConsistently() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let date = midnight.addingTimeInterval(-3600)
        let store = LogStore(url: databaseURL())
        _ = try await store.begin(now: midnight, zone: .gmt, free: false)
        let original = DrinkEntry(volume: 250_123, date: date, zone: zone, now: midnight)
        let logged = try await store.add(original, milestone: false)
        XCTAssertEqual(logged.day("2026-11-19").total, 0)
        XCTAssertEqual(logged.day("2026-11-20").total, 250_123)
        let edited = try await store.edit(original, amount: original.volume, drink: .tea, date: date, now: midnight)
        XCTAssertEqual(edited.day("2026-11-20").entries.first?.zoneID, zone.identifier)
        XCTAssertEqual(edited.day("2026-11-20").entries.first?.volume, 250_123)
        let moved = try await store.edit(original, amount: 330_001, drink: .water,
                                         date: date.addingTimeInterval(-86_400), now: midnight)
        XCTAssertEqual(moved.day("2026-11-19").entries.first?.drink, .tea)
        XCTAssertEqual(moved.day("2026-11-19").total, 330_001)
        let csv = String(decoding: CSV.export(moved.days), as: UTF8.self)
        XCTAssertTrue(csv.contains("Asia/Tokyo,tea,330.001"))
        _ = try await store.delete(original.id, now: midnight)
        let ended = try await store.read()
        XCTAssertTrue(ended.days.isEmpty)
        XCTAssertFalse(String(decoding: CSV.export(ended.days), as: UTF8.self).contains(original.id.uuidString))
    }

    func testFreeDailyLimitAcrossConnectionsAndLegacyOverageRemainsEditable() async throws {
        let url = databaseURL()
        let first = LogStore(url: url)
        let second = LogStore(url: url)
        let start = midnight.addingTimeInterval(3600)
        let legacy = try await first.begin(now: start, zone: .gmt, free: false, legacyTrial: true)
        let expiry = legacy.state.entitlement.trialEnd
        let stillPro = expiry.addingTimeInterval(-60)
        let day = Days.key(expiry, in: .gmt)
        var entries: [DrinkEntry] = []
        for _ in 0..<6 {
            let entry = DrinkEntry(volume: 150_000, date: stillPro, zone: .gmt, now: stillPro)
            entries.append(entry)
            _ = try await first.add(entry, milestone: false, free: false)
        }
        let blocked = DrinkEntry(volume: 150_000, date: expiry, zone: .gmt, now: expiry)
        do {
            _ = try await second.add(blocked, milestone: true, free: false, widgetPreview: true)
            XCTFail("An over-limit day cannot use a widget preview to add a record")
        } catch StorageError.dailyLimit {}
        let preserved = try await second.read()
        XCTAssertEqual(preserved.day(day).entries.count, 6)
        XCTAssertTrue(preserved.state.canPreview(.widgetLogging))
        let edited = try await second.edit(entries[0], amount: 250_000, drink: .tea, date: stillPro, now: expiry)
        XCTAssertEqual(edited.day(day).total, 1_000_000)
        for entry in entries.prefix(2) { _ = try await second.delete(entry.id, now: expiry) }

        let competing = DrinkEntry(volume: 200_000, date: expiry, zone: .gmt, now: expiry)
        let accepted = await withTaskGroup(of: Bool.self) { group in
            group.addTask { (try? await first.add(blocked, milestone: true, free: false)) != nil }
            group.addTask { (try? await second.add(competing, milestone: true, free: false)) != nil }
            var count = 0
            for await success in group where success { count += 1 }
            return count
        }
        XCTAssertEqual(accepted, 1)
        let capped = try await second.read()
        XCTAssertEqual(capped.day(day).entries.count, 5)
        let tomorrow = expiry.addingTimeInterval(86_400)
        let next = DrinkEntry(volume: 150_000, date: tomorrow, zone: .gmt, now: tomorrow)
        let previewed = try await first.add(next, milestone: true, free: false, widgetPreview: true)
        XCTAssertEqual(previewed.day(Days.key(tomorrow, in: .gmt)).entries.count, 1)
        XCTAssertFalse(previewed.state.canPreview(.widgetLogging))
        _ = try await first.apply(.init(kind: .pro, date: tomorrow, originalDate: tomorrow, revoked: false))
        let sixth = DrinkEntry(volume: 150_000, date: expiry, zone: .gmt, now: tomorrow)
        let purchased = try await second.add(sixth, milestone: false, free: false)
        XCTAssertEqual(purchased.day(day).entries.count, 6)
    }

    func testPreviewsRequireConfirmationPersistIndependentlyAndAllowPurchasedReuse() async throws {
        let url = databaseURL()
        let first = LogStore(url: url)
        let second = LogStore(url: url)
        _ = try await first.begin(now: midnight, zone: .gmt, free: false)
        do {
            _ = try await first.usePreview(.report, confirmed: false, now: midnight, free: false)
            XCTFail("An unconfirmed action must not consume the allowance")
        } catch StorageError.proRequired {}
        async let a = try? first.usePreview(.report, confirmed: true, now: midnight, free: false)
        async let b = try? second.usePreview(.report, confirmed: true, now: midnight, free: false)
        let results = await [a, b]
        XCTAssertEqual(results.compactMap { $0 }.count, 1)
        let reopened = LogStore(url: url)
        let used = try await reopened.read()
        XCTAssertFalse(used.state.canPreview(.report))
        XCTAssertTrue(used.state.canPreview(.csv))
        let group = used.state.preferences.activeGroup
        do {
            _ = try await reopened.apply(.importAmounts(group.id, []), now: midnight, free: false, preview: true)
            XCTFail("An invalid import must not consume the allowance")
        } catch StorageError.invalidInput {}
        let imported = try await reopened.apply(.importAmounts(group.id, [150_000, 350_000, 500_000]),
                                                now: midnight, free: false, preview: true)
        XCTAssertFalse(imported.state.canPreview(.cupImport))
        XCTAssertEqual(imported.state.preferences.activeGroup.amounts[1], 350_000)
        do {
            _ = try await reopened.apply(.add("Office", group.amounts), now: midnight, free: false, preview: true)
            XCTFail("An additional cup set cannot be previewed")
        } catch StorageError.proRequired {}
        _ = try await reopened.apply(.init(kind: .pro, date: midnight, originalDate: midnight, revoked: false))
        let purchased = try await reopened.usePreview(.report, confirmed: false, now: midnight, free: false)
        XCTAssertFalse(purchased.state.canPreview(.report))
        XCTAssertTrue(purchased.state.canPreview(.csv))
    }

    func testWidgetAndAppWriteConcurrentlyAndStaleWidgetDoesNotLog() async throws {
        let url = databaseURL()
        let app = LogStore(url: url)
        let widget = LogStore(url: url)
        let start = try await app.begin(now: midnight, zone: .gmt, free: false)
        let group = start.state.preferences.activeGroup
        let freeReading = try await widget.widgetReading(at: midnight, zone: .gmt)
        XCTAssertNil(freeReading.amount)
        let denied = try await widget.logFromWidget(group: group.id, amount: group.amounts[1], now: midnight, zone: .gmt)
        XCTAssertFalse(denied)
        _ = try await app.apply(.init(kind: .pro, date: midnight, originalDate: midnight, revoked: false))
        let appEntry = DrinkEntry(volume: 500_000, date: midnight, zone: .gmt, now: midnight)
        let requestID = UUID()
        async let left = app.add(appEntry, milestone: true)
        async let right = widget.logFromWidget(group: group.id, amount: group.amounts[1], now: midnight, zone: .gmt, requestID: requestID)
        let (_, saved) = try await (left, right)
        XCTAssertTrue(saved)
        _ = try await widget.logFromWidget(group: group.id, amount: group.amounts[1], now: midnight, zone: .gmt, requestID: requestID)
        let both = try await app.read()
        XCTAssertEqual(both.day("2026-11-20").total, 750_000)

        _ = try await app.apply(.edit(group.id, name: nil, amounts: [150_000, 350_000, 500_000]), now: midnight, free: false)
        let stale = try await widget.logFromWidget(group: group.id, amount: group.amounts[1], now: midnight, zone: .gmt)
        XCTAssertFalse(stale)
        let fresh = try await widget.widgetReading(at: midnight, zone: .gmt)
        XCTAssertEqual(fresh.amount, 350_000)
        let tomorrow = try await widget.widgetReading(at: midnight.addingTimeInterval(86_400), zone: .gmt)
        XCTAssertEqual(tomorrow.total, 0)

        let later = midnight.addingTimeInterval(31 * 86_400)
        let bought = try await widget.widgetReading(at: later, zone: .gmt)
        XCTAssertEqual(bought.amount, 350_000)
        _ = try await app.apply(.init(kind: .pro, date: midnight, originalDate: midnight, revoked: true))
        let revoked = try await widget.widgetReading(at: later, zone: .gmt)
        XCTAssertNil(revoked.amount)
    }

    func testExpiredGroupKeepsActiveEditableAndOtherGroupsReadable() async throws {
        let url = databaseURL()
        let store = LogStore(url: url)
        let initial = try await store.begin(now: midnight, zone: .gmt, free: false, legacyTrial: true)
        let defaultID = initial.state.preferences.activeGroup.id
        let created = try await store.apply(.add("Office", [150_000, 330_000, 500_000]), now: midnight, free: false)
        let active = created.state.preferences.activeGroup
        let end = initial.state.entitlement.trialEnd
        let lastMinute = try await store.widgetReading(at: end.addingTimeInterval(-60), zone: .gmt)
        XCTAssertEqual(lastMinute.amount, 330_000)
        XCTAssertEqual(lastMinute.refresh, end)
        let expired = try await store.widgetReading(at: end, zone: .gmt)
        XCTAssertNil(expired.amount)
        let denied = try await store.logFromWidget(group: active.id, amount: 330_000, now: end, zone: .gmt)
        XCTAssertFalse(denied)
        do {
            _ = try await store.apply(.activate(defaultID), now: end, free: false)
            XCTFail("Switching inactive groups requires Pro.")
        } catch StorageError.proRequired {}
        let edited = try await store.apply(.edit(active.id, name: active.name, amounts: [150_000, 350_000, 500_000]),
                                           now: end, free: false)
        XCTAssertEqual(edited.state.preferences.activeGroup.amounts[1], 350_000)
        let reopened = try await LogStore(url: url).read()
        XCTAssertEqual(reopened.state.preferences.groups.count, 2)
        XCTAssertEqual(reopened.state.preferences.activeGroup.id, active.id)
        XCTAssertEqual(reopened.state.preferences.groups.first?.amounts, CupPresetSet.defaults)
    }

    func testBackfillDefersMilestoneAndUndoClearsUnreachedMilestone() async throws {
        let url = databaseURL()
        let store = LogStore(url: url)
        _ = try await store.begin(now: midnight, zone: .gmt, free: false)
        let week = Days.week(ending: midnight, in: .gmt)
        let entries = week.map { DrinkEntry(volume: 150_000, date: $0, zone: .gmt, now: midnight) }
        for entry in entries { _ = try await store.add(entry, milestone: false) }
        let backfill = try await store.read()
        XCTAssertNil(backfill.state.preferences.pendingMilestone)

        let nextOpen = try await LogStore(url: url).begin(now: midnight.addingTimeInterval(86_400), zone: .gmt, free: false)
        XCTAssertEqual(nextOpen.state.preferences.pendingMilestone, 7)
        let deleted = try await store.delete(entries[6].id, now: midnight)
        XCTAssertEqual(deleted.days.count, 6)
        XCTAssertNil(deleted.state.preferences.pendingMilestone)
    }

    func testMigrationFailureRollsBackBeforeChangingExistingData() throws {
        let url = databaseURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try rawDatabase(url) { handle in
            XCTAssertEqual(sqlite3_exec(handle, "CREATE TABLE local_state (sentinel TEXT); INSERT INTO local_state VALUES ('keep me');", nil, nil, nil), SQLITE_OK)
        }
        XCTAssertThrowsError(try SQLiteDatabase(url: url))
        try rawDatabase(url) { handle in
            var statement: OpaquePointer?
            let sql = """
                SELECT sentinel, (SELECT COUNT(*) FROM sqlite_master WHERE name = 'drink_entry'),
                  (SELECT user_version FROM pragma_user_version) FROM local_state
                """
            XCTAssertEqual(sqlite3_prepare_v2(handle, sql, -1, &statement, nil), SQLITE_OK)
            guard let statement else { return XCTFail("Missing prepared statement") }
            defer { sqlite3_finalize(statement) }
            XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
            XCTAssertEqual(try SQLiteDatabase.text(statement, 0), "keep me")
            XCTAssertEqual(sqlite3_column_int(statement, 1), 0)
            XCTAssertEqual(sqlite3_column_int(statement, 2), 0)
        }
    }

    private func rawDatabase(_ url: URL, body: (OpaquePointer) throws -> Void) throws {
        var pointer: OpaquePointer?
        let status = sqlite3_open(url.path, &pointer)
        defer { if let pointer { sqlite3_close(pointer) } }
        XCTAssertEqual(status, SQLITE_OK)
        try body(XCTUnwrap(pointer))
    }
}
