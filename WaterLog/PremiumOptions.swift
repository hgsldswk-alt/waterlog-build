import SwiftUI
import WidgetKit

extension WidgetUpgrade {
    var title: String {
        switch self {
        case .logging: return L.t("小组件快捷记录")
        case .homeLayouts: return L.t("更多小组件尺寸")
        case .lockScreen: return L.t("锁屏小组件")
        }
    }
}

struct WidgetLayoutPreview: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let kind: WidgetUpgrade

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if model.hasPro {
                    Text(L.t("长按主屏或锁屏，在小组件列表中添加饮水记录。"))
                        .font(.subheadline).foregroundStyle(Palette.muted)
                }
                if kind == .lockScreen {
                    sample(.accessoryInline, label: L.t("行内"), height: 34)
                    sample(.accessoryCircular, label: L.t("圆形"), height: 64)
                    sample(.accessoryRectangular, label: L.t("矩形"), height: 64)
                } else {
                    sample(.systemMedium, label: L.t("中尺寸"), height: 85)
                    sample(.systemLarge, label: L.t("大尺寸"), height: 130)
                }
            }
            .padding(20)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
        }
        .background(Palette.paper.ignoresSafeArea())
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L.t("关闭")) { dismiss() }.accessibilityIdentifier("widget.preview.close")
            }
        }
    }

    private func sample(_ family: WidgetFamily, label: String, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.caption.weight(.semibold))
            WidgetProgressView(total: model.today.total, unit: model.preferences.unit, family: family)
                .frame(height: height).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .foregroundStyle(Palette.darkBlue)
                .background(Palette.tint, in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

struct AppearanceView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.premiumAccess) private var premium

    var body: some View {
        Form {
            if model.hasPro { option(L.t("湖蓝"), color: Palette.blue, ocean: false) }
            option(L.t("海沫绿"), color: Palette.ocean, ocean: true)
            FieldError(message: model.error)
        }
        .navigationTitle(L.t("主题配色"))
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { model.error = nil }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L.t("关闭")) { dismiss() }
            }
        }
    }

    private func option(_ title: String, color: Color, ocean: Bool) -> some View {
        Button {
            model.error = nil
            premium.use(.appearance) { confirmed in
                if await model.setAppearance(ocean: ocean, confirmed: confirmed, onLocked: premium.unlock) { dismiss() }
            }
        } label: {
            HStack {
                PremiumIcon(symbol: "drop.fill", color: color)
                Text(title).foregroundStyle(Palette.ink)
                Spacer()
                if model.oceanAppearance == ocean { Image(systemName: "checkmark") }
            }
        }
        .accessibilityIdentifier(ocean ? "appearance.ocean" : "appearance.blue")
    }
}

struct ExtraReminderView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.premiumAccess) private var premium
    @State private var choice: Date?

    private var baseMinutes: Int {
        model.preferences.reminder.hour * 60 + model.preferences.reminder.minute
    }

    private var initial: Date {
        let minutes = model.hasPro ? model.preferences.reminder.extraMinutes : nil
        let time = minutes ?? (baseMinutes + 180) % 1440
        return ReminderTimeView.date(.init(hour: time / 60, minute: time % 60), zone: model.zone)
    }

    var body: some View {
        let selection = choice ?? initial
        let time = Days.calendar(in: model.zone).dateComponents([.hour, .minute], from: selection)
        let minutes = (time.hour ?? 0) * 60 + (time.minute ?? 0)
        Form {
            Section {
                DatePicker(L.t("提醒时间"), selection: Binding(get: { selection }, set: { choice = $0 }),
                           displayedComponents: .hourAndMinute)
                    .accessibilityIdentifier("reminder.extra.time")
            } footer: {
                if minutes == baseMinutes { Text(L.t("请选择不同于基础提醒的时间。")) }
                else if !model.hasPro { Text(L.t("仅发送下一次额外提醒。")) }
            }
            if model.hasPro && model.preferences.reminder.extraMinutes != nil {
                Button(L.t("关闭额外提醒"), role: .destructive) { save(nil) }
                    .disabled(model.reminderBusy)
            }
            FieldError(message: model.error)
        }
        .navigationTitle(L.t("额外提醒"))
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { model.error = nil }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L.t("取消")) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(L.t("保存")) { save(minutes) }
                    .disabled(model.reminderBusy || minutes == baseMinutes)
                    .accessibilityIdentifier("reminder.extra.save")
            }
        }
    }

    private func save(_ minutes: Int?) {
        model.error = nil
        premium.use(.extraReminder) { confirmed in
            if await model.configureExtraReminder(minutes, confirmed: confirmed, onLocked: premium.unlock) { dismiss() }
        }
    }
}
