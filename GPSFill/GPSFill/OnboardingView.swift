import SwiftUI

struct OnboardingView: View {

    @EnvironmentObject private var permissions: PermissionStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header

                principleCard

                stepCard(
                    index: 1,
                    title: String(localized: "读取照片库"),
                    detail: String(localized: "选「完全访问」，找到所有缺位置的照片和视频；带定位的会当参考。"),
                    done: permissions.photosFull,
                    partial: permissions.photoStatus == .limited,
                    actionTitle: photosActionTitle,
                    action: { Task { await permissions.requestPhotosAccess() } },
                    fallbackTitle: permissions.photoStatus == .notDetermined ? String(localized: "没看到弹窗？去设置手动打开") : nil,
                    fallbackAction: permissions.photoStatus == .notDetermined ? { permissions.openSettings() } : nil
                )

                Text("位置只存本机，不上传。照片和视频的文件本身不会被改动。")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 4)
            }
            .padding(20)
        }
        .background(Color(.systemGroupedBackground))
    }

    // MARK: - 头部

    // 被拒绝之后系统不会再弹授权框，按钮必须换成「去设置」，
    // 否则用户点下去毫无反应，只能以为 App 坏了。

    private var photosActionTitle: String {
        switch permissions.photoStatus {
        case .notDetermined: return String(localized: "授权照片")
        case .limited: return String(localized: "改成完全访问")
        default: return String(localized: "去设置打开照片权限")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("万能GPS补全")
                .font(.system(size: 36, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.8)
                .lineLimit(1)
            Text("把你拍的照片和视频\n缺的位置补回来")
                .font(.title3)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 20)
    }

    // MARK: - 原理

    private var principleCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("它是怎么做到的", systemImage: "lightbulb")
                .font(.subheadline.weight(.semibold))

            VStack(alignment: .leading, spacing: 8) {
                principleLine("1", String(localized: "带定位的照片和视频，先当参考"))
                principleLine("2", String(localized: "缺位置的文件按拍摄时间对过去"))
                principleLine("3", String(localized: "对上了，就把地点补给它"))
            }

            Text("后台轨迹可选：开了更准；不开也能靠带定位的照片或手动指定地点。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func principleLine(_ number: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(number)
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 14)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.primary)
        }
    }

    // MARK: - 步骤卡

    private func stepCard(
        index: Int,
        title: String,
        detail: String,
        done: Bool,
        partial: Bool,
        actionTitle: String?,
        action: (() -> Void)?,
        fallbackTitle: String? = nil,
        fallbackAction: (() -> Void)? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(done ? Color.green : (partial ? Color.orange : Color.accentColor.opacity(0.15)))
                        .frame(width: 30, height: 30)
                    if done {
                        Image(systemName: "checkmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                    } else {
                        Text("\(index)")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(partial ? .white : Color.accentColor)
                    }
                }

                Text(title)
                    .font(.headline)

                Spacer()

                if done {
                    Text("完成")
                        .font(.caption)
                        .foregroundStyle(.green)
                } else if partial {
                    Text("还差一步")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Text(detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !done, let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(permissions.isRequesting)
            }

            if !done, let fallbackTitle, let fallbackAction {
                Button(action: fallbackAction) {
                    Text(fallbackTitle)
                        .font(.caption)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}
