import SwiftUI
import Photos
import UIKit
import SwiftData
import MapKit
import CoreLocation
import AVKit

// MARK: - 列表模式

enum ListMode {
    case locatable      // 能补到位置的
    case unmatched      // 没匹配的
}

// MARK: - 候选列表

struct SelectView: View {

    let mode: ListMode

    /// 从首页那块「没匹配」点进来时，把首页当前的扫描范围带下来，
    /// 否则卡片上写着「今天的 2 个」、列表里却是全库几千个，对不上。
    init(mode: ListMode, initialDateRange: ClosedRange<Date>? = nil) {
        self.mode = mode
        _dateRange = State(initialValue: initialDateRange)
    }

    @EnvironmentObject private var library: MediaLibrary
    @EnvironmentObject private var writer: LocationWriter
    @ObservedObject private var pro = ProStore.shared

    @State private var selected: Set<String> = []
    @State private var showPaywall = false
    @State private var paywallRequested = 0
    @State private var didAutoSelect = false
    /// 「没匹配」列表的日期筛选；nil = 全部时间
    @State private var dateRange: ClosedRange<Date>?
    @State private var showingDateRange = false
    @State private var detail: MediaRow?
    @State private var pickingPlace = false
    @State private var toast: Toast?
    @State private var largeConfirm: LargeAction?
    @State private var showTimeOffset = false

    /// 任何写入入口都先过额度闸
    private func begin(_ action: LargeAction) {
        guard pro.canFill(selected.count) else {
            paywallRequested = selected.count
            showPaywall = true
            return
        }
        if selected.count > 200 {
            largeConfirm = action
        } else {
            switch action {
            case .track: Task { await applyTrackSelection() }
            case .place: pickingPlace = true
            }
        }
    }

    // 分组结果缓存起来：六千多行时每次打勾都重新分组排序会明显卡
    @State private var rows: [MediaRow] = []
    @State private var sections: [DaySection] = []

    /// 一次写太多会分上百批，先提醒一下
    private enum LargeAction: Identifiable {
        case track
        case place
        var id: Int { self == .track ? 0 : 1 }
    }

    private struct DaySection: Identifiable {
        let day: Date
        let rows: [MediaRow]
        var id: Date { day }
    }

    private func reloadRows() {
        let all: [MediaRow]
        switch mode {
        case .locatable:
            all = library.locatable
        case .unmatched:
            // 历史补漏：不受首页扫描范围影响，永远看全库，再按日期收窄
            if let dateRange {
                all = library.allUnmatched.filter { dateRange.contains($0.date) }
            } else {
                all = library.allUnmatched
            }
        }

        rows = all
        sections = Dictionary(grouping: all, by: \.day)
            .map { DaySection(day: $0.key, rows: $0.value.sorted { $0.date > $1.date }) }
            .sorted { $0.day > $1.day }

        // 已经不在列表里的勾选要清掉（补完、撤销、日期筛选都可能让它们消失）
        let valid = Set(all.map(\.id))
        if !selected.isSubset(of: valid) {
            selected.formIntersection(valid)
        }
    }

    private var selectedRows: [MediaRow] {
        rows.filter { selected.contains($0.id) }
    }

    var body: some View {
        List {
            header
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 12, trailing: 16))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

            if sections.isEmpty {
                emptyState
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            } else {
                ForEach(sections, id: \.day) { section in
                    Section {
                        ForEach(section.rows) { row in
                            rowView(row)
                                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        }
                    } header: {
                        sectionHeader(section.day, rows: section.rows)
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(mode == .locatable
                         ? String(localized: "能补的")
                         : String(localized: "没匹配的"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showTimeOffset = true
                } label: {
                    Image(systemName: "clock")
                        .foregroundStyle(library.timeOffsetMinutes == 0
                                         ? Color.primary
                                         : Color.accentColor)
                }
                .accessibilityLabel("时间校准")
                .disabled(!library.isScanned)
            }
        }
        .safeAreaInset(edge: .bottom) {
            bottomBar
        }
        .overlay(alignment: .bottom) {
            if let toast {
                toastView(toast)
                    .padding(.bottom, 90)
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: toast?.text)
        .sheet(item: $detail) { row in
            MediaDetailView(row: row)
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView(requested: paywallRequested)
        }
        .sheet(isPresented: $showingDateRange) {
            DateRangeSheet(initialRange: dateRange,
                           dates: library.allUnmatched.map(\.date)) { picked in
                dateRange = picked
                selected.removeAll()
            }
        }
        .sheet(isPresented: $pickingPlace) {
            PlacePickerView(initialCenter: library.latestAnchorCoordinate,
                            count: selectedRows.count) { picked in
                Task { await applyPlace(picked) }
            }
        }
        .sheet(isPresented: $showTimeOffset) {
            TimeOffsetView(day: library.latestMissingDay ?? Date(),
                           minutes: library.timeOffsetMinutes)
                .environmentObject(library)
        }
        // A4：高/中置信默认勾上，但依然要用户点「补全」才写。
        // 用 onChange 而不是 task：扫描是异步的，行可能晚于页面出现。
        .onChange(of: rows.count, initial: true) { _, newValue in
            guard !didAutoSelect, newValue > 0 else { return }
            didAutoSelect = true
            guard mode == .locatable else { return }
            selected = Set(rows.filter { $0.match.confidence.defaultSelected }.map(\.id))
        }
        .confirmationDialog("要写入 \(selected.count) 个文件",
                            isPresented: Binding(get: { largeConfirm != nil },
                                                 set: { if !$0 { largeConfirm = nil } }),
                            titleVisibility: .visible) {
            Button("继续") {
                let action = largeConfirm
                largeConfirm = nil
                switch action {
                case .track: Task { await applyTrackSelection() }
                case .place: pickingPlace = true
                case nil: break
                }
            }
            Button("取消", role: .cancel) { largeConfirm = nil }
        } message: {
            Text("会分成约 \(Int(ceil(Double(selected.count) / 40.0))) 批写入，可能要几分钟，期间别退出 App。")
        }
        .onAppear { reloadRows() }
        .onChange(of: library.revision) { _, _ in reloadRows() }
        .onChange(of: dateRange) { _, _ in reloadRows() }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    // MARK: - 一行

    private func rowView(_ row: MediaRow) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isSelected(row) ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 21))
                .foregroundStyle(isSelected(row) ? Color.accentColor : Color.secondary.opacity(0.5))

            MediaRowView(row: row, dimmed: mode == .unmatched) {
                detail = row
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            toggle(row)
        }
    }

    private func isSelected(_ row: MediaRow) -> Bool {
        selected.contains(row.id)
    }

    private func toggle(_ row: MediaRow) {
        if selected.contains(row.id) {
            selected.remove(row.id)
        } else {
            selected.insert(row.id)
        }
    }

    // MARK: - 分组头

    private func sectionHeader(_ day: Date, rows: [MediaRow]) -> some View {
        HStack {
            Text(SelectView.dayTitle(day))
            Spacer()
            let allSelected = rows.allSatisfy { selected.contains($0.id) }
            Button(allSelected
                   ? String(localized: "取消本天")
                   : String(localized: "全选本天")) {
                if allSelected {
                    for row in rows { selected.remove(row.id) }
                } else {
                    for row in rows { selected.insert(row.id) }
                }
            }
            .font(.caption)
            .textCase(nil)
        }
    }

    // MARK: - 顶部说明

    @ViewBuilder
    private var header: some View {
        if mode == .locatable {
            HStack(spacing: 16) {
            countPill(color: .green, value: library.matchInfo.high, label: String(localized: "很可能"))
            countPill(color: .orange, value: library.matchInfo.medium, label: String(localized: "可能"))
                Spacer()
                Text(library.range.longLabel)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 4)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    showingDateRange = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "calendar")
                        Text(dateRangeLabel)
                            .lineLimit(1)
                        Spacer()
                        Text("\(rows.count) 个文件")
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)

                if dateRange != nil {
                    Button("清除日期筛选") {
                        dateRange = nil
                    }
                    .font(.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var dateRangeLabel: String {
        guard let range = dateRange else { return String(localized: "全部时间") }
        let style = Date.FormatStyle.dateTime.year().month().day()
        return "\(range.lowerBound.formatted(style)) - \(range.upperBound.formatted(style))"
    }

    private func countPill(color: Color, value: Int, label: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text("\(label) \(value)")
                .font(.footnote.weight(.medium))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(.secondarySystemBackground), in: Capsule())
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: mode == .locatable ? "checkmark.circle" : "clock.badge.questionmark")
                .font(.system(size: 40))
                .foregroundStyle(.tertiary)
            Text(mode == .locatable
                 ? String(localized: "这段时间没有能补的")
                 : String(localized: "这段时间没有缺位置的"))
                .font(.headline)
                .foregroundStyle(.secondary)
            Text(mode == .locatable
                 ? String(localized: "去拍点照片，或者切到更大的范围看看。")
                 : String(localized: "范围切到「全部」能看到全部历史遗留。"))
                .font(.footnote)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    // MARK: - 底部操作栏

    private var bottomBar: some View {
        VStack(spacing: 0) {
            Divider()

            HStack(spacing: 10) {
                Button {
                    if selected.count == rows.count {
                        selected.removeAll()
                    } else {
                        selected = Set(rows.map(\.id))
                    }
                } label: {
                    Text(selected.count == rows.count && !rows.isEmpty
                         ? String(localized: "取消全选")
                         : String(localized: "全选"))
                        .font(.footnote)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(rows.isEmpty)

                Spacer(minLength: 0)

                Button {
                    begin(.place)
                } label: {
                    Label("指定地点", systemImage: "mappin.and.ellipse")
                        .font(.footnote.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(selected.isEmpty || writer.isWorking)

                if mode == .locatable {
                    Button {
                        begin(.track)
                    } label: {
                        if writer.isWorking {
                            HStack(spacing: 6) {
                                ProgressView().tint(.white)
                                if let p = writer.lastProgress {
                                    Text("\(p.done)/\(p.total)")
                                        .font(.footnote)
                                }
                            }
                        } else {
                            Text("补全 \(selected.count) 个")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(selected.isEmpty || writer.isWorking)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 6)
        }
        .background(.bar)
    }

    // MARK: - 写入：用轨迹建议

    private func applyTrackSelection() async {
        let targets = selectedRows.compactMap { row -> LocationWriter.Target? in
            guard let lat = row.match.latitude, let lon = row.match.longitude else { return nil }
            return LocationWriter.Target(localIdentifier: row.id, latitude: lat, longitude: lon)
        }
        guard !targets.isEmpty else {
            showToast(Toast(text: String(localized: "选中的文件没有可用的位置建议"), batchID: nil))
            return
        }

        let batch = await writer.apply(targets, source: .track)
        await report(batch, prefix: String(localized: "已补全"))
    }

    // MARK: - 写入：指定地点

    private func applyPlace(_ picked: PickedPlace) async {
        let ids = selectedRows.map(\.id)
        guard !ids.isEmpty else { return }

        let targets = ids.map {
            LocationWriter.Target(localIdentifier: $0,
                                  latitude: picked.latitude,
                                  longitude: picked.longitude)
        }

        let batch = await writer.apply(targets, source: .manualPlace)
        let count = batch?.count ?? 0
        await report(batch, prefix: batch == nil
                     ? String(localized: "写入失败")
                     : String(localized: "已把 \(count) 个补到 \(picked.name)"))
    }

    /// 统一处理写入结果：全成功 / 部分成功 / 全失败
    private func report(_ batch: LocationWriter.Batch?, prefix: String) async {
        if let batch {
            selected.removeAll()
            library.handleWritten(ids: batch.itemIDs)
            if let warning = writer.lastError {
                // 部分失败：告诉用户有几个没成，剩下的可以撤销
                showToast(Toast(text: String(localized: "\(prefix)（\(warning)）"), batchID: batch.id))
            } else {
                showToast(Toast(text: prefix, batchID: batch.id))
            }
        } else if let error = writer.lastError {
            showToast(Toast(text: error, batchID: nil))
        }
    }

    // MARK: - 提示条

    private struct Toast: Equatable {
        let text: String
        let batchID: UUID?
    }

    private func showToast(_ value: Toast) {
        toast = value
        guard value.batchID != nil else { return }
        Task {
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if toast == value { toast = nil }
        }
    }

    private func toastView(_ value: Toast) -> some View {
        HStack(spacing: 12) {
            Image(systemName: value.batchID == nil ? "exclamationmark.circle" : "checkmark.circle.fill")
                .foregroundStyle(value.batchID == nil ? .orange : .green)

            Text(value.text)
                .font(.footnote)
                .lineLimit(2)

            Spacer(minLength: 0)

            if let batchID = value.batchID {
                Button("撤销") {
                    Task {
                        let ids = writer.items(in: batchID).map(\.localIdentifier)
                        let count = await writer.undo(batchID: batchID)
                        toast = nil
                        await library.handleUndone(ids: ids)
                        if count > 0 {
                            selected = []
                        }
                        if let note = writer.lastUndoNote ?? writer.lastError {
                            showToast(Toast(text: note, batchID: nil))
                        }
                    }
                }
                .font(.footnote.weight(.semibold))
            } else {
                Button("知道了") { toast = nil }
                    .font(.footnote)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .shadow(radius: 8, y: 2)
    }

    static func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return String(localized: "今天") }
        if calendar.isDateInYesterday(day) { return String(localized: "昨天") }
        return day.formatted(.dateTime.month().day().weekday(.wide))
    }
}
