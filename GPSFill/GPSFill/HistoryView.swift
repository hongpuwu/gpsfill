import SwiftUI

/// 补全记录：按批次列出，可整批撤销
struct HistoryView: View {

    @EnvironmentObject private var writer: LocationWriter
    @EnvironmentObject private var library: MediaLibrary

    @State private var batches: [LocationWriter.Batch] = []
    @State private var pendingUndo: LocationWriter.Batch?
    @State private var resultMessage: String?

    var body: some View {
        List {
            if batches.isEmpty {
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
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            } else {
                Section("按批次，最新的在上") {
                    ForEach(batches) { batch in
                        row(batch)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("补全记录")
        .navigationBarTitleDisplayMode(.inline)
        .task { reload() }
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

            Button("撤销") {
                pendingUndo = batch
            }
            .font(.footnote)
            .buttonStyle(.bordered)
        }
        .padding(.vertical, 4)
    }

    private func reload() {
        batches = writer.batches()
    }

    private func undo(_ batch: LocationWriter.Batch) async {
        let count = await writer.undo(batchID: batch.id)
        pendingUndo = nil
        reload()
        await library.refresh()
        resultMessage = count > 0 ? "已撤销 \(count) 个" : (writer.lastError ?? "没有可撤销的记录")
    }
}
