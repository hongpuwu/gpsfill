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
                    title: "读取照片库",
                    detail: "要选「完全访问」。这样才能看到哪些照片和视频缺位置，也才能把地点写回去。",
                    done: permissions.photosFull,
                    partial: permissions.photoStatus == .limited,
                    actionTitle: permissions.photoStatus == .limited ? "改成完全访问" : "授权照片",
                    action: {
                        if permissions.photoStatus == .limited {
                            permissions.openSettings()
                        } else {
                            Task { await permissions.requestPhotos() }
                        }
                    }
                )

                stepCard(
                    index: 2,
                    title: "定位「始终允许」",
                    detail: "这是核心。选了始终允许，你出门拍照时系统会在移动时叫醒 App 记一个位置点；只选「使用期间」，关掉 App 就断了。",
                    done: permissions.hasAlwaysLocation,
                    partial: permissions.locationStatus == .authorizedWhenInUse,
                    actionTitle: "授权定位",
                    action: { Task { await permissions.requestLocation() } }
                )

                stepCard(
                    index: 3,
                    title: "攒够轨迹再回来",
                    detail: "App 不会自动改你的相册。等你回家打开它，勾选缺位置的文件，一键补上。",
                    done: false,
                    partial: false,
                    actionTitle: nil,
                    action: nil
                )

                if !permissions.isReady {
                    Button {
                        permissions.openSettings()
                    } label: {
                        Label("已授权？去系统设置确认", systemImage: "gear")
                            .font(.footnote)
                    }
                }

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
                principleLine("1", "手机在后台记下你走过的位置")
                principleLine("2", "照片和视频带着拍摄时间进来")
                principleLine("3", "对上了，就把那个地点补给它")
            }

            Text("所以它补的是「你当时在哪」，比手动在地图上点一个点更靠谱。")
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
        action: (() -> Void)?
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
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}
