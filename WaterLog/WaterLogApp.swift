import SwiftUI
import StoreKit
import UIKit

@main
@MainActor
struct WaterLogApp: App {
    @Environment(\.scenePhase) private var phase
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .modifier(PremiumPresentation())
                .environmentObject(model)
                .environment(\.timeZone, model.zone)
                .modifier(TestTextSize(enabled: model.config.enabled("-large-text")))
                .preferredColorScheme(.light)
                .tint(model.oceanAppearance ? Palette.ocean : Palette.blue)
                .task { await model.start() }
                .task(id: phase) {
                    if phase == .background { model.appearancePreview = false }
                    guard phase == .active else { return }
                    await model.refreshEnvironment(reconcileReminder: true)
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .seconds(20)) } catch { break }
                        await model.refreshEnvironment()
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                    Task { await model.refreshEnvironment(reconcileReminder: true) }
                }
                .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
                    Task { await model.refreshEnvironment(reconcileReminder: true) }
                }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.premiumAccess) private var premium
    @Environment(\.requestReview) private var requestReview
    @State private var path: [Route] = []
    @State private var sheet: Sheet?
    @State private var didRouteLaunch = false
    @State private var pendingWidget: WidgetUpgrade?

    enum Route: Hashable {
        case history, settings, day(String, preview: Bool), report(preview: Bool)
    }

    enum Sheet: Identifiable {
        case entry(DrinkEntry?), groups, goal, reminder, appearance, extraReminder, card(Int?), widget(WidgetUpgrade)
        var id: String {
            switch self {
            case .entry(let entry): return entry?.id.uuidString ?? "new"
            case .groups: return "groups"
            case .goal: return "goal"
            case .reminder: return "reminder"
            case .appearance: return "appearance"
            case .extraReminder: return "extraReminder"
            case .card: return "card"
            case .widget(let kind): return kind.rawValue
            }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if model.startupScreen == .paywall {
                    PaywallView(continueFromLaunch: model.finishFirstLaunchPaywall)
                } else if model.startupScreen == .home {
                    TodayView(
                        settings: { path.append(.settings) }, history: { path.append(.history) },
                        add: { sheet = .entry(nil) }, edit: { sheet = .entry($0) },
                        presets: { sheet = .groups }, card: openCard
                    )
                } else if model.startupScreen == .failed {
                    ContentUnavailableView {
                        Label(L.t("暂时无法读取记录，请重试。"), systemImage: "externaldrive.badge.exclamationmark")
                    } description: {
                        EmptyView()
                    } actions: {
                        Button(L.t("重试")) { Task { await model.start() } }
                            .accessibilityIdentifier("startup.retry")
                    }
                } else {
                    ProgressView().accessibilityLabel(L.t("正在读取记录"))
                }
            }
            .background(Palette.paper.ignoresSafeArea())
            .toolbar(model.startupScreen == .paywall ? .visible : .hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { route in
                destination(route).toolbar(.visible, for: .navigationBar)
            }
        }
        .sheet(item: $sheet) { item in
            NavigationStack { modal(item) }
                .modifier(PremiumPresentation())
                .presentationDragIndicator(.visible)
        }
        .alert(L.t("饮水记录"), isPresented: Binding(
            get: { model.startupScreen == .home && model.error != nil && sheet == nil },
            set: { if !$0 { model.error = nil } }
        )) {
            Button(L.t("好"), role: .cancel) { model.error = nil }
        } message: {
            Text(model.error ?? "")
        }
        .onOpenURL { url in
            let upgrade = WidgetUpgrade.allCases.first { $0.url == url }
            guard url == Launch.homeURL || upgrade != nil else { return }
            sheet = nil
            path = []
            Task {
                await model.refreshEnvironment()
                if let upgrade {
                    if model.startupScreen != .home { pendingWidget = upgrade }
                    else { openWidget(upgrade) }
                }
            }
        }
        .onChange(of: model.startupScreen == .home, initial: true) { _, ready in
            guard ready, !didRouteLaunch else { return }
            didRouteLaunch = true
            if let pendingWidget {
                self.pendingWidget = nil
                openWidget(pendingWidget)
            } else if model.config.enabled("-paywall") { premium.unlock() }
        }
        .onChange(of: model.quickLimitHits) { _, _ in premium.unlock() }
        .reviewAfterCoreAction(when: path.isEmpty && sheet == nil && model.startupScreen == .home && model.error == nil && !model.purchaseBusy && !model.reviewBlocked) { requestReview() }
        .onChange(of: path) { old, new in
            guard old == [.history], new.isEmpty, sheet == nil else { return }
            model.requestHistoryReview { requestReview() }
        }
    }

    @ViewBuilder private func destination(_ route: Route) -> some View {
        switch route {
        case .history:
            HistoryView(openDay: { path.append(.day($0, preview: $1)) },
                        report: { path.append(.report(preview: $0)) })
        case .settings:
            SettingsView(goal: { sheet = .goal }, reminder: { sheet = .reminder },
                         extraReminder: { sheet = .extraReminder }, appearance: { sheet = .appearance },
                         widget: openWidget)
        case .day(let key, let preview):
            HistoryDayView(key: key, preview: preview, edit: { sheet = .entry($0) })
        case .report(let preview):
            ReportView(preview: preview)
        }
    }

    @ViewBuilder private func modal(_ item: Sheet) -> some View {
        switch item {
        case .entry(let entry): EntryForm(entry: entry, unit: model.preferences.unit)
        case .groups: GroupsView(unit: model.preferences.unit)
        case .goal: GoalView(goal: model.preferences.goal, unit: model.preferences.unit)
        case .reminder: ReminderTimeView(settings: model.preferences.reminder)
        case .extraReminder: ExtraReminderView()
        case .appearance: AppearanceView()
        case .card(let milestone):
            ShareCardView(week: model.week, milestone: milestone, storeURL: model.config.storeURL)
        case .widget(let kind): WidgetLayoutPreview(kind: kind)
        }
    }

    private func openCard(_ milestone: Int?) {
        premium.use(.card) { confirmed in
            if await model.authorize(.card, confirmed: confirmed, onLocked: premium.unlock) {
                sheet = .card(milestone)
            }
        }
    }

    private func openWidget(_ kind: WidgetUpgrade) {
        if kind == .logging && !model.hasPro && model.today.entries.count >= FreeEdition.entriesPerDay {
            premium.unlock()
            return
        }
        premium.use(kind.feature) { confirmed in
            if kind == .logging {
                await model.logWidgetPreview(confirmed: confirmed, onLocked: premium.unlock)
            } else if await model.authorize(kind.feature, confirmed: confirmed, onLocked: premium.unlock) {
                sheet = .widget(kind)
            }
        }
    }
}
