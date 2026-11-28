import SwiftUI
import WidgetKit

private struct ReadingEntry: TimelineEntry {
    let date: Date
    let reading: WidgetReading?
}

private struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> ReadingEntry {
        let now = Date()
        return ReadingEntry(date: now, reading: WidgetReading(total: 750_000, unit: .ml, groupID: nil,
                                                             amount: nil, refresh: Days.nextMidnight(after: now),
                                                             hasPro: true))
    }

    func getSnapshot(in context: Context, completion: @escaping (ReadingEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
        } else {
            Task { completion(await current()) }
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ReadingEntry>) -> Void) {
        Task {
            let entry = await current()
            completion(Timeline(entries: [entry], policy: .after(entry.reading?.refresh ?? entry.date.addingTimeInterval(900))))
        }
    }

    private func current() async -> ReadingEntry {
        let now = Date()
        let reading = try? await LogStore().widgetReading(at: now, zone: .current)
        return ReadingEntry(date: now, reading: reading)
    }
}

private struct ReadingView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ReadingEntry
    private let blue = Color(red: 18/255, green: 82/255, blue: 186/255)
    private let ink = Color(red: 21/255, green: 36/255, blue: 58/255)

    var body: some View {
        Group {
            if family == .systemSmall || entry.reading?.hasPro == true {
                if isAccessory { progress.widgetURL(Launch.homeURL) }
                else { home }
            } else if isAccessory {
                Label(L.t("高级版"), systemImage: "lock.fill")
                    .widgetURL(WidgetUpgrade.lockScreen.url)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: "lock.circle.fill").font(.largeTitle)
                    Text(L.t("更多小组件尺寸")).font(.headline)
                    Text(L.t("解锁高级版")).font(.caption)
                }
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .widgetURL(WidgetUpgrade.homeLayouts.url)
            }
        }
        .containerBackground(for: .widget) { Color(red: 232/255, green: 240/255, blue: 1) }
    }

    private var isAccessory: Bool {
        [.accessoryInline, .accessoryCircular, .accessoryRectangular].contains(family)
    }

    private var progress: some View {
        WidgetProgressView(total: entry.reading?.total ?? 0, unit: entry.reading?.unit ?? .ml, family: family)
    }

    private var home: some View {
        VStack(alignment: .leading, spacing: 6) {
            if entry.reading == nil {
                Text(L.t("读数暂不可用")).font(.headline)
            } else {
                progress
            }
            Spacer(minLength: 2)
            if let reading = entry.reading, let group = reading.groupID, let amount = reading.amount {
                Button(intent: LogCupIntent(group: group, amount: amount)) {
                    Label(reading.unit.label(amount), systemImage: "plus")
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(blue, in: RoundedRectangle(cornerRadius: 9))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L.f("记一杯，%@", reading.unit.label(amount)))
                .accessibilityIdentifier("widget.log")
            } else if entry.reading != nil {
                Link(destination: WidgetUpgrade.logging.url) {
                    Label(L.t("小组件快捷记录"), systemImage: "plus.circle")
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .font(.caption.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("widget.open")
            }
        }
        .foregroundStyle(ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetURL(Launch.homeURL)
    }
}

@main
struct WaterLogWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Launch.widgetKind, provider: Provider()) { ReadingView(entry: $0) }
            .configurationDisplayName(L.t("饮水记录"))
            .description(L.t("查看今日合计，也可快捷记下常用杯量。"))
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge,
                                .accessoryInline, .accessoryCircular, .accessoryRectangular])
    }
}
