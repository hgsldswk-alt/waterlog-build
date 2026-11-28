import Foundation

struct Entitlement: Codable, Equatable {
    static let legacyTrialDays = 30

    var firstOpen: Date
    var proStartedAt: Date?
    var trialClaimedAt: Date?
    var purchasedPro = false
    var purchaseDate: Date?
    var purchaseRevoked = false
    var trialDays = 0

    init(firstOpen: Date) {
        self.firstOpen = firstOpen
    }

    private enum CodingKeys: String, CodingKey {
        case firstOpen, proStartedAt, trialClaimedAt, purchasedPro, purchaseDate, purchaseRevoked, trialDays
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        firstOpen = try values.decode(Date.self, forKey: .firstOpen)
        proStartedAt = try values.decodeIfPresent(Date.self, forKey: .proStartedAt)
        trialClaimedAt = try values.decodeIfPresent(Date.self, forKey: .trialClaimedAt)
        purchasedPro = try values.decode(Bool.self, forKey: .purchasedPro)
        purchaseDate = try values.decodeIfPresent(Date.self, forKey: .purchaseDate)
        purchaseRevoked = try values.decode(Bool.self, forKey: .purchaseRevoked)
        trialDays = try values.decodeIfPresent(Int.self, forKey: .trialDays) ?? Self.legacyTrialDays
    }

    var trialStart: Date {
        let localStart = proStartedAt ?? firstOpen
        return min(localStart, trialClaimedAt ?? localStart)
    }

    var trialEnd: Date { trialStart.addingTimeInterval(Double(trialDays) * 86_400) }

    func remainingDays(at now: Date) -> Int {
        guard trialDays > 0, now >= trialStart, now < trialEnd else { return 0 }
        return Int(ceil(trialEnd.timeIntervalSince(now) / 86_400))
    }

    mutating func startPaidPeriod(at now: Date, free: Bool) {
        if !free && proStartedAt == nil { proStartedAt = now }
    }

    func hasPro(at now: Date, free: Bool = Launch.isFree) -> Bool {
        free || purchasedPro || remainingDays(at: now) > 0
    }

    func widgetCanLog(at now: Date, free: Bool = Launch.isFree) -> Bool {
        free || (proStartedAt != nil && hasPro(at: now, free: false))
    }

    mutating func apply(_ purchase: VerifiedPurchase) {
        switch purchase.kind {
        case .trial:
            if !purchase.revoked {
                trialClaimedAt = min(trialClaimedAt ?? purchase.originalDate, purchase.originalDate)
                trialDays = Self.legacyTrialDays
            }
        case .pro:
            if let purchaseDate, purchase.date < purchaseDate ||
                (purchase.date == purchaseDate && purchaseRevoked && !purchase.revoked) { return }
            purchaseDate = purchase.date
            purchaseRevoked = purchase.revoked
            purchasedPro = !purchase.revoked
        }
    }
}

struct VerifiedPurchase {
    enum Kind { case pro, trial }
    var kind: Kind
    var date: Date
    var originalDate: Date
    var revoked: Bool
}
