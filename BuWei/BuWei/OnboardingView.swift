import SwiftUI

struct OnboardingView: View {
    @EnvironmentObject private var permissions: PermissionStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header

                stepCard(
                    index: 1,
                    title: "读取照片库",
                    detail: "需要「完全访问」，才能看到哪些照片和视频缺位置，并把位置写回去。",
                    done: permissions.photosOK,
                    actionTitle: "授权照片",
                    action: { Task { await permissions.requestPhotos() } }
                )

                stepCard(
                    index: 2,
                    title: "始终允许定位",
                    detail: "这是核心。App 不在前台时，系统也会在移动时唤醒它记一个位置点。选「始终允许」，否则关掉 App 就断了。",
                    done: permissions.hasAlwaysLocation,
                    actionTitle: "授权定位",
                    action: { Task { await permissions.requestLocation() } }
                )

                stepCard(
                    index: 3,
                    title: "放着就行",
                    detail: "之后你正常拍照、录像、导入文件，缺位置的会自动补上。偶尔看到定位箭头闪几秒是正常的。",
                    done: permissions.isReady,
                    actionTitle: nil,
                    action: nil
                )

                if !permissions.isReady {
                    Button("已授权？去系统设置检查") {
                        permissions.openSettings()
                    }
                    .font(.footnote)
                }

                Spacer(minLength: 20)

                Text("M1 第 1 步 · 授权流程")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .padding(20)
        }
        .background(Color(.systemGroupedBackground))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("补位")
                .font(.system(size: 40, weight: .bold, design: .rounded))
            Text("把你拍的照片和视频\n缺的位置补回来")
                .font(.title3)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 24)
    }

    private func stepCard(
        index: Int,
        title: String,
        detail: String,
        done: Bool,
        actionTitle: String?,
        action: (() -> Void)?
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(done ? Color.green : Color.accentColor.opacity(0.15))
                        .frame(width: 30, height: 30)
                    if done {
                        Image(systemName: "checkmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                    } else {
                        Text("\(index)")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Color.accentColor)
                    }
                }

                Text(title)
                    .font(.headline)

                Spacer()

                if done {
                    Text("完成")
                        .font(.caption)
                        .foregroundStyle(.green)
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
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}
