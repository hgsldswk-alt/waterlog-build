import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.premiumAccess) private var premium
    @State private var sharing = SharePresentation()
    @State private var fullHistoryPreview = false
    var openDay: (String, Bool) -> Void
    var report: (Bool) -> Void

    private var fullHistory: Bool { model.hasPro || fullHistoryPreview }
    private var visibleDays: [DayLog] {
        let days = model.snapshot?.days ?? []
        if fullHistory { return days }
        let firstDay = FreeEdition.firstVisibleDay(at: model.now, in: model.zone)
        return days.filter { $0.id >= firstDay }
    }

    var body: some View {
        List {
            if visibleDays.isEmpty {
                Text(L.t("还没有饮水记录")).foregroundStyle(Palette.muted)
            }
            Section {
                ForEach(visibleDays) { day in
                    Button { openDay(day.id, fullHistoryPreview) } label: {
                        HStack {
                            Text(ContextDate.day(day.id, zone: model.zone)).foregroundStyle(Palette.ink)
                            Spacer(minLength: 6)
                            Text(model.preferences.unit.label(day.total)).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.darkBlue)
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Palette.muted)
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("history.day.\(day.id)")
                }
            }
            if !fullHistory {
                Section {
                    Button {
                        premium.use(.history) { confirmed in
                            if await model.authorize(.history, confirmed: confirmed, onLocked: premium.unlock) {
                                fullHistoryPreview = confirmed
                            }
                        }
                    } label: {
                        Label(L.t("查看完整历史"), systemImage: "clock.arrow.circlepath")
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("history.full")
                } footer: {
                    Text(L.f("免费版显示最近 %@ 天的记录。", String(FreeEdition.historyDays)))
                }
            }
        }
        .navigationTitle(L.t("历史"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    premium.use(.report) { confirmed in
                        if await model.authorize(.report, confirmed: confirmed, onLocked: premium.unlock) {
                            report(confirmed)
                        }
                    }
                } label: {
                    Label(L.t("近 7 天周报"), systemImage: model.hasPro ? "chart.bar" : "lock")
                }.accessibilityIdentifier("history.report")
                Menu {
                    Button {
                        premium.use(.csv) { confirmed in await exportCSV(confirmed: confirmed) }
                    } label: {
                        Label(L.t("导出 CSV"), systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("history.exportCSV")
                } label: {
                    Label(L.t("更多"), systemImage: "ellipsis.circle")
                }
                .accessibilityIdentifier("history.menu")
            }
        }
        .sharePresentation($sharing)
    }

    private func exportCSV(confirmed: Bool) async {
        guard let days = model.snapshot?.days else { return }
        do {
            let file = try await Task.detached {
                try ExportFiles.write(CSV.export(days), filename: "waterlog.csv")
            }.value
            do {
                guard await model.authorize(.csv, confirmed: confirmed, onLocked: premium.unlock) else {
                    ExportFiles.remove(file)
                    return
                }
                try sharing.present(SharedItems(values: [file], temporaryFile: file),
                                    type: "CSV", uiTesting: model.config.uiTesting)
            } catch {
                ExportFiles.remove(file)
                throw error
            }
        } catch {
            model.error = L.t("无法导出文件，请重试。")
        }
    }
}

struct HistoryDayView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.premiumAccess) private var premium
    let key: String
    let preview: Bool
    var edit: (DrinkEntry) -> Void

    var body: some View {
        let day = model.snapshot?.day(key)
        let unit = model.preferences.unit
        List {
            if preview || model.hasPro || key >= FreeEdition.firstVisibleDay(at: model.now, in: model.zone) {
                Section {
                    Text(unit.label(day?.total ?? 0)).font(.largeTitle.weight(.bold)).foregroundStyle(Palette.darkBlue)
                        .accessibilityIdentifier("day.total")
                }
                Section(L.t("饮水明细")) {
                    if day?.entries.isEmpty != false { Text(L.t("这天没有记录")).foregroundStyle(Palette.muted) }
                    ForEach(Array((day?.entries ?? []).enumerated()), id: \.element.id) { index, entry in
                        EntryRow(entry: entry, unit: unit) { edit(entry) }
                            .accessibilityIdentifier("day.entry.\(index)")
                    }
                }
            } else {
                Button(L.t("解锁高级版"), action: premium.unlock)
            }
        }
        .navigationTitle(ContextDate.day(key, zone: model.zone))
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ReportView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.premiumAccess) private var premium
    let preview: Bool

    var body: some View {
        List {
            if model.hasPro || preview {
                let week = model.week
                let maxTotal = max(1, week.map(\.total).max() ?? 0)
                Text(L.daysLogged(week.filter(\.recorded).count))
                    .font(.title2.weight(.semibold))
                    .accessibilityIdentifier("report.count")
                ForEach(week) { day in
                    VStack(alignment: .leading, spacing: 6) {
                        LabeledContent(ContextDate.label(day.date, zone: model.zone, format: "MMMdEEE"),
                                       value: model.preferences.unit.label(day.total))
                        ProgressView(value: Double(day.total) / Double(maxTotal))
                            .accessibilityHidden(true)
                    }
                }
            } else {
                Button(L.t("解锁高级版"), action: premium.unlock).accessibilityIdentifier("report.unlock")
            }
        }
        .navigationTitle(L.t("近 7 天周报"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
