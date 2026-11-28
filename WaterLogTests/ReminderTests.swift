import XCTest

final class ReminderTests: XCTestCase {
    func testDenialAndReplacementAndDisable() async throws {
        let denied = ReminderSpy(allowRequest: false)
        let deniedService = ReminderService(client: denied)
        var settings = ReminderSettings(enabled: true, hour: 15, minute: 30)
        let outcome = try await deniedService.reconcile(settings, ask: true)
        XCTAssertEqual(outcome, .denied)
        let deniedRequest = await denied.requested
        let deniedPending = await denied.pending
        XCTAssertEqual(deniedRequest, 1)
        XCTAssertTrue(deniedPending.isEmpty)

        let allowed = ReminderSpy(allowRequest: true)
        let service = ReminderService(client: allowed)
        _ = try await service.reconcile(settings, ask: true)
        settings.hour = 18
        settings.minute = 5
        _ = try await service.reconcile(settings, ask: false)
        let updated = await allowed.pending
        XCTAssertEqual(updated, [ReminderService.identifier: "18:5"])
        settings.enabled = false
        _ = try await service.reconcile(settings, ask: false)
        let remaining = await allowed.pending
        XCTAssertTrue(remaining.isEmpty)
    }

    func testExtraReminderPreviewFiresOnceAndLegacySchedulesStopAtExpiry() async throws {
        let spy = ReminderSpy(allowRequest: true)
        let service = ReminderService(client: spy)
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-20T12:00:00Z"))
        var legacy = Entitlement(firstOpen: now.addingTimeInterval(-29 * 86_400))
        legacy.trialDays = 30
        let settings = ReminderSettings(enabled: true, hour: 18, minute: 0, extraMinutes: 960)
        try await service.schedulePreview(minutes: 14 * 60, at: now, zone: .gmt)
        try await service.reconcileExtra(settings, allowed: true, entitlement: legacy, free: false, now: now, zone: .gmt)
        let scheduled = await spy.pending
        XCTAssertEqual(scheduled[ReminderService.previewID], "2026-11-20T14:00:00Z")
        XCTAssertEqual(scheduled[ReminderService.extraID + ".0"], "2026-11-20T16:00:00Z")
        XCTAssertEqual(scheduled.count, 2)
        try await service.reconcileExtra(settings, allowed: true, entitlement: legacy, free: false,
                                         now: legacy.trialEnd, zone: .gmt)
        let expired = await spy.pending
        XCTAssertEqual(Set(expired.keys), [ReminderService.previewID])
        await service.cancelPreview()
        let cleared = await spy.pending
        XCTAssertTrue(cleared.isEmpty)
    }
}

private actor ReminderSpy: ReminderClient {
    private var status = ReminderPermission.undetermined
    private let allowRequest: Bool
    private(set) var requested = 0
    private(set) var pending: [String: String] = [:]

    init(allowRequest: Bool) { self.allowRequest = allowRequest }

    func permission() async -> ReminderPermission { status }
    func requestPermission() async throws -> Bool {
        requested += 1
        status = allowRequest ? .allowed : .denied
        return allowRequest
    }
    func remove(identifiers: [String]) async {
        for identifier in identifiers { pending[identifier] = nil }
    }
    func schedule(identifier: String, hour: Int, minute: Int) async throws { pending[identifier] = "\(hour):\(minute)" }
    func scheduleOnce(identifier: String, date: Date, zone: TimeZone) async throws {
        pending[identifier] = ISO8601DateFormatter().string(from: date)
    }
}
