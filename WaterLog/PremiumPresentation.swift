import SwiftUI

struct PremiumAccess {
    typealias Action = @MainActor (Bool) async -> Void
    let request: @MainActor (PremiumFeature, Action?) -> Void
    let unlock: @MainActor () -> Void

    @MainActor func use(_ feature: PremiumFeature, _ action: @escaping Action) {
        request(feature, action)
    }
}

private struct PremiumAccessKey: EnvironmentKey {
    static let defaultValue = PremiumAccess(request: { _, _ in }, unlock: {})
}

extension EnvironmentValues {
    var premiumAccess: PremiumAccess {
        get { self[PremiumAccessKey.self] }
        set { self[PremiumAccessKey.self] = newValue }
    }
}

struct PremiumPresentation: ViewModifier {
    @EnvironmentObject private var model: AppModel
    @State private var pending: PremiumAccess.Action?
    @State private var confirming = false
    @State private var paywall = false
    @State private var running = false

    func body(content: Content) -> some View {
        content
            .environment(\.premiumAccess, PremiumAccess(request: request, unlock: { paywall = true }))
            .alert(L.t("高级功能可免费体验 1 次"), isPresented: $confirming) {
                Button(L.t("体验这一次")) {
                    if let pending { run(pending, confirmed: true) }
                    pending = nil
                }
                .accessibilityIdentifier("premium.preview.confirm")
                Button(L.t("取消"), role: .cancel) { pending = nil }
            }
            .sheet(isPresented: $paywall) {
                NavigationStack { PaywallView() }
                    .presentationDragIndicator(.visible)
            }
    }

    private func request(_ feature: PremiumFeature, action: PremiumAccess.Action?) {
        guard !running, !confirming, let action else { return }
        if model.hasPro {
            run(action, confirmed: false)
        } else if model.canPreview(feature) {
            pending = action
            confirming = true
        } else {
            paywall = true
        }
    }

    private func run(_ action: @escaping PremiumAccess.Action, confirmed: Bool) {
        running = true
        Task {
            await action(confirmed)
            running = false
        }
    }
}
