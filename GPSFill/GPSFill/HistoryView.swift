import SwiftUI
import Photos

/// 补全记录：按批次列出，可整批撤，也可以点进去逐条撤
struct HistoryView: View {

    @EnvironmentObject private var writer: LocationWriter
    @EnvironmentObject private var library: MediaLibrary

    @State private var batches: [LocationWriter.Batch] = []
    @State private var dateRange: ClosedRange<Date>?
    @State private var showingDateRange = false
    @State private var pendingUndo: LocationWriter.Batch?
    @State private var resultMessage: String?

    private var filtered: [LocationWriter.Batch] {
        guard let range = dateRange else { return batches }
        return batches.filter { range.contains($0.createdAt) }
    }

    private var totalTagged: Int {
        filtered.reduce(0) { $0 + $1.count }
    }

    var body: some View {
        List {
            if batches.isEmpty {
                emptyState
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    filterRow
                } footer: {
                    Text("共 \(filtered.count) 批 · \(totalTagged) 个文件。点进去可以逐条撤销。")
                }

                Section {
                    ForEach(filtered) { batch in
                        NavigationLink {
                            BatchDetailView(batch: batch, onChange: reload)
                        } label: {
                            row(batch)
                        }
                        .swipeActions {
                            Button("撤销整批", role: .destructive) {
                                pendingUndo = batch
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("补全记录")
        .navigationBarTitleDisplayMode(.inline)
        .task { reload() }
        .sheet(isPresented: $showingDateRange) {
            DateRangeSheet(initialRange: dateRange, dates: batches.map(\.createdAt)) { picked in
                dateRange = picked
            }
        }
        .confirmationDialog("撤销这一批？",
                            isPresented: Binding(get: { pendingUndo != nil },
                                                 set: { if !$0 { pendingUndo = nil } }),
                            titleVisibility: .visible) {
            Button("撤销 \(pendingUndo?.count ?? 0) 个", role: .destructive) {
                if let batch = pendingUndo {
                    Task { await undo(batch) }
                }
            }
        } message: {
            Text("撤销只是把相册信息里的位置清掉，照片和视频本身一直没被动过。")
        }
        .alert("撤销完成", isPresented: Binding(get: { resultMessage != nil },
                                            set: { if !$0 { resultMessage = nil } })) {
            Button("好") { resultMessage = nil }
        } message: {
            Text(resultMessage ?? "")
        }
    }

    // MARK: - 子视图

    private var filterRow: some View {
        Button {
            showingDateRange = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "calendar")
                Text(dateRangeLabel)
                    .lineLimit(1)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .font(.subheadline)
        }
    }

    private var dateRangeLabel: String {
        guard let range = dateRange else { return String(localized: "全部时间") }
        let style = Date.FormatStyle.dateTime.year().month().day()
        return "\(range.lowerBound.formatted(style)) - \(range.upperBound.formatted(style))"
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 40))
                .foregroundStyle(.tertiary)
            Text("还没有补过")
                .font(.headline)
                .foregroundStyle(.secondary)
            Text("补完之后这里会记下每一批，随时能撤。")
                .font(.footnote)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    private func row(_ batch: LocationWriter.Batch) -> some View {
        HStack(spacing: 12) {
            Image(systemName: batch.source.icon)
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 3) {
                Text("\(batch.count) 个文件")
                    .font(.subheadline.weight(.medium))
                HStack(spacing: 6) {
                    Text(batch.source.label)
                    Text("·")
                    Text(batch.createdAt.formatted(.dateTime.month().day().hour().minute()))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding(.vertical, 4)
    }

    // MARK: - 动作

    private func reload() {
        batches = writer.batches()
        if batches.isEmpty { dateRange = nil }
    }

    private func undo(_ batch: LocationWriter.Batch) async {
        let ids = writer.items(in: batch.id).map(\.localIdentifier)
        let count = await writer.undo(batchID: batch.id)
        pendingUndo = nil
        reload()
        await library.handleUndone(ids: ids)
        var message = count > 0
            ? String(localized: "已撤销 \(count) 个")
            : (writer.lastError ?? String(localized: "没有可撤销的记录"))
        if let note = writer.lastUndoNote, count > 0 {
            message = String(localized: "\(message)（\(note)）")
        }
        resultMessage = message
    }
}

// MARK: - 一批里都有谁

struct BatchDetailView: View {

    let batch: LocationWriter.Batch
    let onChange: () -> Void

    @EnvironmentObject private var writer: LocationWriter
    @EnvironmentObject private var library: MediaLibrary
    @EnvironmentObject private var places: PlaceNameCache
    @Environment(\.dismiss) private var dismiss

    @State private var items: [LocationWriter.TaggedItem] = []
    @State private var meta: [String: MediaMeta] = [:]
    @State private var undoing: Set<String> = []
    @State private var showUndoAll = false
    @State private var undoMessage: String?

    private struct MediaMeta {
        let date: Date?
        let isVideo: Bool
    }

    var body: some View {
        List {
            Section {
                ForEach(items) { item in
                    row(item)
                }
            } header: {
                Text("\(items.count) 个 · \(batch.source.label)")
            } footer: {
                Text("点右边「撤销」只把这一张的位置清掉，同一批的其它文件不受影响。")
            }

            if let undoMessage {
                Section {
                    Text(undoMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("这一批")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("撤销整批", role: .destructive) {
                    showUndoAll = true
                }
                .disabled(items.isEmpty)
            }
        }
        .confirmationDialog("撤销整批 \(items.count) 个？", isPresented: $showUndoAll, titleVisibility: .visible) {
            Button("撤销整批", role: .destructive) {
                Task { await undoAll() }
            }
        }
        .task { load() }
    }

    private func row(_ item: LocationWriter.TaggedItem) -> some View {
        HStack(spacing: 12) {
            AssetThumbnail(localIdentifier: item.localIdentifier,
                           isVideo: meta[item.localIdentifier]?.isVideo ?? false)

            VStack(alignment: .leading, spacing: 4) {
                Text(dateText(item))
                    .font(.subheadline.weight(.medium))

                HStack(spacing: 5) {
                    Circle().fill(Color.green).frame(width: 7, height: 7)
                    Text(places.name(latitude: item.latitude, longitude: item.longitude) ?? String(localized: "查地名…"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Text(String(format: "%.5f, %.5f", item.latitude, item.longitude))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Spacer(minLength: 6)

            Button {
                Task { await undoItem(item) }
            } label: {
                if undoing.contains(item.localIdentifier) {
                    ProgressView().controlSize(.small)
                } else {
                    Text("撤销")
                        .font(.footnote)
                }
            }
            .buttonStyle(.bordered)
            .disabled(undoing.contains(item.localIdentifier))
        }
        .task(id: item.localIdentifier) {
            places.request(latitude: item.latitude, longitude: item.longitude)
        }
    }

    private func dateText(_ item: LocationWriter.TaggedItem) -> String {
        guard let date = meta[item.localIdentifier]?.date else { return "—" }
        return date.formatted(.dateTime.year().month().day().hour().minute())
    }

    // MARK: - 数据

    private func load() {
        items = writer.items(in: batch.id)

        let ids = items.map(\.localIdentifier)
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var resolved: [String: MediaMeta] = [:]
        assets.enumerateObjects { asset, _, _ in
            resolved[asset.localIdentifier] = MediaMeta(date: asset.creationDate,
                                                        isVideo: asset.mediaType == .video)
        }
        meta = resolved
    }

    private func undoItem(_ item: LocationWriter.TaggedItem) async {
        undoing.insert(item.localIdentifier)
        defer { undoing.remove(item.localIdentifier) }

        let ok = await writer.undoItem(item.localIdentifier)
        if ok {
            items.removeAll { $0.id == item.id }
            onChange()
            await library.handleUndone(ids: [item.localIdentifier])
        }
        if let note = writer.lastUndoNote ?? writer.lastError {
            undoMessage = note
        }
    }

    private func undoAll() async {
        let ids = items.map(\.localIdentifier)
        let count = await writer.undo(batchID: batch.id)
        onChange()
        await library.handleUndone(ids: ids)
        if count == 0, let note = writer.lastUndoNote ?? writer.lastError {
            undoMessage = note
            return
        }
        dismiss()
    }
}
