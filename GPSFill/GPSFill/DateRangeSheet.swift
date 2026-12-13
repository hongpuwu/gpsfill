import SwiftUI

// MARK: - 日期范围筛选

/// 历史文件动辄几千个、跨好几年。先按日期收窄到「某一次出行」，
/// 再勾选、再指定地点，才不会变成把三年照片都塞进同一个地方。
struct DateRangeSheet: View {

    /// 只需要日期，用来算边界和预览数量（候选可以是文件，也可以是批次）
    let dates: [Date]
    let onApply: (ClosedRange<Date>?) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var from: Date
    @State private var to: Date
    private let bounds: ClosedRange<Date>

    private struct Preset: Identifiable {
        let id = UUID()
        let title: String
        let days: Int
    }

    private let presets = [
        Preset(title: String(localized: "最近 7 天"), days: 7),
        Preset(title: String(localized: "最近 30 天"), days: 30),
        Preset(title: String(localized: "最近 3 个月"), days: 90)
    ]

    init(initialRange: ClosedRange<Date>?,
         dates: [Date],
         onApply: @escaping (ClosedRange<Date>?) -> Void) {
        self.dates = dates
        self.onApply = onApply

        let valid = dates.filter { $0 > .distantPast }
        let earliest = valid.min() ?? Date()
        let latest = valid.max() ?? Date()
        let upper = max(latest, earliest.addingTimeInterval(86_400))
        self.bounds = earliest...upper

        if let initialRange {
            _from = State(initialValue: max(initialRange.lowerBound, earliest))
            _to = State(initialValue: min(initialRange.upperBound, upper))
        } else {
            let start = Calendar.current.date(byAdding: .day, value: -30, to: latest) ?? earliest
            _from = State(initialValue: max(start, earliest))
            _to = State(initialValue: latest)
        }
    }

    // MARK: - 计算

    /// 把 from/to 对齐到「整天」，避免早上拍的被 00:00 切掉
    private func dayRange(_ start: Date, _ end: Date) -> ClosedRange<Date> {
        let calendar = Calendar.current
        let lower = calendar.startOfDay(for: min(start, end))
        let upperDay = calendar.startOfDay(for: max(start, end))
        let upper = calendar.date(byAdding: .day, value: 1, to: upperDay)?.addingTimeInterval(-1) ?? upperDay
        return lower...upper
    }

    private var currentRange: ClosedRange<Date> {
        dayRange(from, to)
    }

    private func count(in range: ClosedRange<Date>) -> Int {
        dates.filter { range.contains($0) }.count
    }

    private var matchedCount: Int { count(in: currentRange) }

    private func presetRange(_ preset: Preset) -> ClosedRange<Date> {
        let end = bounds.upperBound
        let start = Calendar.current.date(byAdding: .day, value: -preset.days, to: end) ?? bounds.lowerBound
        return dayRange(max(start, bounds.lowerBound), end)
    }

    // MARK: - 界面

    var body: some View {
        NavigationStack {
            List {
                Section {
                    DatePicker("从", selection: $from, in: bounds.lowerBound...max(bounds.lowerBound, to),
                               displayedComponents: .date)
                    DatePicker("到", selection: $to, in: min(from, to)...bounds.upperBound,
                               displayedComponents: .date)
                } header: {
                    Text("日期范围")
                } footer: {
                    Text("这些没轨迹的文件，拍摄时间从 \(spanText)。")
                }

                Section("快速选") {
                    ForEach(presets) { preset in
                        let range = presetRange(preset)
                        Button {
                            from = range.lowerBound
                            to = range.upperBound
                        } label: {
                            HStack {
                                Text(preset.title)
                                Spacer()
                                Text("\(count(in: range)) 个")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .disabled(count(in: range) == 0)
                    }
                }

                Section {
                    HStack {
                        Text("这个范围里")
                        Spacer()
                        Text("\(matchedCount) 个文件")
                            .fontWeight(.semibold)
                    }
                    if matchedCount == 0 {
                        Text("这几天没有没轨迹的文件，换个范围。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("按日期筛选")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("应用") {
                        onApply(matchedCount == dates.count ? nil : currentRange)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(matchedCount == 0)
                }
            }
        }
    }

    private var spanText: String {
        let valid = dates.filter { $0 > .distantPast }
        guard let first = valid.min(), let last = valid.max() else { return String(localized: "空") }
        let style = Date.FormatStyle.dateTime.year().month().day()
        return String(localized: "\(first.formatted(style)) 到 \(last.formatted(style))")
    }
}
