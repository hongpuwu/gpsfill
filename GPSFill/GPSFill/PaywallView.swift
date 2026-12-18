import SwiftUI

/// 解锁页：免费额度用完，或者用户主动想买完整版时打开
struct PaywallView: View {

    /// 这次想补多少张（被额度拦下时用来说明原因）
    var requested: Int?

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var pro = ProStore.shared
    @State private var showPrivacy = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Image(systemName: pro.isPro ? "checkmark.seal.fill" : "sparkles")
                        .font(.system(size: 42))
                        .foregroundStyle(pro.isPro ? Color.green : Color.accentColor)
                        .padding(.top, 10)

                    VStack(spacing: 6) {
                        Text("解锁完整版")
                            .font(.title2.weight(.bold))
                        Text(pro.isPro ? "已解锁，感谢支持。" : "免费版最多补 100 张照片和视频。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    if !pro.isPro {
                        quotaCard
                    }

                    if !pro.isPro {
                        Button {
                            Task { await pro.purchase() }
                        } label: {
                            HStack(spacing: 8) {
                                if pro.isPurchasing {
                                    ProgressView().tint(.white)
                                }
                                Text(buyTitle)
                            }
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(pro.isPurchasing)
                        .padding(.top, 4)

                        if pro.product == nil {
                            Button("重试") {
                                Task { await pro.loadProduct() }
                            }
                            .font(.footnote)
                        }

                        Button("恢复购买") {
                            Task { await pro.restore() }
                        }
                        .font(.footnote)
                        .disabled(pro.isPurchasing)

                        if let message = pro.message {
                            Text(message)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }

                        Text("一次买断，永久可用。换手机后用同一个 Apple ID 恢复购买即可。")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .multilineTextAlignment(.center)
                            .padding(.top, 4)
                    } else {
                        Button("完成") { dismiss() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .padding(.top, 8)
                    }

                    HStack(spacing: 16) {
                        Button("隐私政策") { showPrivacy = true }
                        Button("使用条款") { openTerms() }
                    }
                    .font(.caption)
                    .padding(.top, 4)
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("完整版")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
            .sheet(isPresented: $showPrivacy) {
                PrivacyPolicyView()
            }
        }
    }

    private var quotaCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("已用 \(pro.freeUsed) / \(pro.freeLimit)")
                Spacer()
                Text("还剩 \(pro.remainingFree) 张")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)

            ProgressView(value: Double(min(pro.freeUsed, pro.freeLimit)),
                         total: Double(pro.freeLimit))

            if let requested, requested > pro.remainingFree {
                Text("这次选了 \(requested) 张，免费还剩 \(pro.remainingFree) 张。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var buyTitle: String {
        if pro.isPurchasing { return String(localized: "购买中…") }
        if let product = pro.product {
            return String(localized: "解锁完整版 · \(product.displayPrice)")
        }
        return String(localized: "解锁完整版")
    }

    private func openTerms() {
        guard let url = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/") else { return }
        UIApplication.shared.open(url)
    }
}
