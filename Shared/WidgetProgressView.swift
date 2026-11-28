import SwiftUI
import WidgetKit

struct WidgetProgressView: View {
    let total: Int
    let unit: VolumeUnit
    let family: WidgetFamily

    var body: some View {
        switch family {
        case .accessoryInline:
            Label(unit.label(total), systemImage: "drop.fill")
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 1) {
                    Image(systemName: "drop.fill").font(.caption2)
                    Text(unit.number(total)).font(.caption2.weight(.bold))
                        .lineLimit(1).minimumScaleFactor(0.55)
                }
                .padding(4)
            }
            .accessibilityLabel(unit.label(total))
        case .accessoryRectangular:
            HStack(spacing: 6) {
                Image(systemName: "drop.fill")
                value
            }
        default:
            HStack(spacing: 12) {
                value
                if family != .systemSmall {
                    Spacer(minLength: 0)
                    Image(systemName: "drop.circle.fill")
                        .font(.system(size: family == .systemLarge ? 74 : 46, weight: .light))
                        .symbolRenderingMode(.hierarchical)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private var value: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L.t("今日已记录")).font(.caption.weight(.semibold))
            Text(unit.label(total)).font(.title2.weight(.bold).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.55)
        }
    }
}
