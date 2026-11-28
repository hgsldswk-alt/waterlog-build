import SwiftUI
import StoreKit

struct PaywallView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    var continueFromLaunch: (@MainActor () -> Void)? = nil

    private var price: String? {
        if model.config.uiTesting { return L.t("US$2.99") }
        return model.proProduct?.displayPrice
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PremiumHero(title: L.t("解锁高级版"), subtitle: model.purchaseStatus,
                            titleID: "paywall.title", subtitleID: "paywall.status")
                benefits
                comparison
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .padding(.bottom, 18)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { checkout }
        .foregroundStyle(Palette.ink)
        .background(Palette.paper.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: continueFromLaunch == nil ? .cancellationAction : .topBarTrailing) {
                if let continueFromLaunch {
                    Button(model.entitlement.purchasedPro ? L.t("完成") : L.t("继续用免费版")) {
                        continueFromLaunch()
                    }
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("paywall.continue")
                } else {
                    Button(L.t("关闭")) { dismiss() }.accessibilityIdentifier("paywall.close")
                }
            }
        }
        .task { await model.loadProducts() }
    }

    private var benefits: some View {
        VStack(spacing: 11) {
            benefit("calendar", Palette.blue, L.t("不限笔数与完整历史"), L.t("全天随手记录，随时回看每一杯。"))
            benefit("chart.bar.xaxis", Palette.ocean, L.t("周报与导出"), L.t("看一周的饮水趋势，导出 CSV 或分享记录卡。"))
            benefit("square.grid.2x2", Palette.rgb(155, 78, 38), L.t("小组件与快捷记录"),
                    L.t("在主屏一键记入，在锁屏查看合计。"))
            benefit("bell.badge", Palette.rgb(135, 92, 16), L.t("提醒与个性化"), L.t("设置额外提醒，切换杯量组和主题。"))
        }
        .padding(13)
        .modifier(Panel(radius: 19))
        .shadow(color: Palette.ink.opacity(0.06), radius: 12, y: 4)
    }

    private func benefit(_ symbol: String, _ color: Color, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            PremiumIcon(symbol: symbol, color: color)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(Palette.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var comparison: some View {
        Grid(alignment: .leading, horizontalSpacing: 9, verticalSpacing: 8) {
            GridRow {
                Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
                Text(L.t("免费版")).bold()
                Text(L.t("高级版")).bold().foregroundStyle(Palette.darkBlue)
            }
            comparisonRow(L.t("每日记录"), L.f("%@ 笔", String(FreeEdition.entriesPerDay)), L.t("不限"))
            comparisonRow(L.t("历史"), L.f("最近 %@ 天", String(FreeEdition.historyDays)), L.t("完整历史"))
            comparisonRow(L.t("小组件"), L.t("默认尺寸"), L.t("全尺寸含锁屏"))
            comparisonRow(L.t("提醒"), L.t("每日 1 次"), L.t("每日 2 次"))
        }
        .font(.caption)
        .frame(maxWidth: .infinity)
        .padding(13)
        .background(Palette.tint, in: RoundedRectangle(cornerRadius: 17))
        .accessibilityIdentifier("paywall.compare")
    }

    private func comparisonRow(_ title: String, _ free: String, _ paid: String) -> some View {
        GridRow {
            Text(title).fontWeight(.semibold)
            Text(free).foregroundStyle(Palette.muted)
            Text(paid).foregroundStyle(Palette.darkBlue)
        }
    }

    private var checkout: some View {
        VStack(spacing: 4) {
            if !model.entitlement.purchasedPro {
                if let price {
                    Button {
                        Task { await model.purchasePro() }
                    } label: {
                        Label(L.f("一次买断 · %@ · 永久使用", price), systemImage: "lock.open.fill")
                            .frame(maxWidth: .infinity, minHeight: 42)
                    }
                    .buttonStyle(WaterButton(kind: .primary))
                    .accessibilityIdentifier("paywall.buy")
                } else if model.loadingProducts {
                    ProgressView(L.t("正在加载商品"))
                } else {
                    Button(L.t("重新加载商品")) { Task { await model.loadProducts() } }
                        .buttonStyle(WaterButton(kind: .outline)).accessibilityIdentifier("paywall.reload")
                }
            }
            Text(L.t("无订阅、无广告"))
                .font(.footnote).foregroundStyle(Palette.muted)
            Button(L.t("恢复购买")) { Task { await model.restorePurchases() } }
                .buttonStyle(WaterButton()).accessibilityIdentifier("paywall.restore")
            if let message = model.purchaseMessage {
                Text(message).font(.footnote).foregroundStyle(Palette.muted)
                    .accessibilityIdentifier("paywall.message")
            }
        }
        .disabled(model.purchaseBusy)
        .padding(.horizontal, 20)
        .padding(.top, 9)
        .padding(.bottom, 3)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .background { Color.white.shadow(color: Palette.ink.opacity(0.08), radius: 12, y: -4) }
    }
}
