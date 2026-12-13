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
                    detail: String(localized: "要选「完全访问」。这样才能看到哪些照片和视频缺位置，也才能把地点写回去。"),
                    done: permissions.photosFull,
                    partial: permissions.photoStatus == .limited,
                    actionTitle: photosActionTitle,
                    action: { Task { await permissions.requestPhotosAccess() } },
                    fallbackTitle: permissions.photoStatus == .notDetermined ? String(localized: "没看到弹窗？去设置手动打开") : nil,
                    fallbackAction: permissions.photoStatus == .notDetermined ? { permissions.openSettings() } : nil
                )

                stepCard(
                    index: 2,
                    title: String(localized: "定位「始终允许」"),
                    detail: locationDetail,
                    done: permissions.hasAlwaysLocation,
                    partial: permissions.locationStatus == .authorizedWhenInUse,
                    actionTitle: locationActionTitle,
                    action: { Task { await permissions.requestLocationAccess() } },
                    fallbackTitle: permissions.locationStatus == .notDetermined ? String(localized: "没看到弹窗？去设置手动打开") : nil,
                    fallbackAction: permissions.locationStatus == .notDetermined ? { permissions.openSettings() } : nil
                )

                stepCard(
                    index: 3,
                    title: String(localized: "攒够轨迹再回来"),
                    detail: String(localized: "App 不会自动改你的相册。等你回家打开它，勾选缺位置的文件，一键补上。"),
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

    // 被拒绝之后系统不会再弹授权框，按钮必须换成「去设置」，
    // 否则用户点下去毫无反应，只能以为 App 坏了。

    private var photosActionTitle: String {
        switch permissions.photoStatus {
        case .notDetermined: return String(localized: "授权照片")
        case .limited: return String(localized: "改成完全访问")
        default: return String(localized: "去设置打开照片权限")
        }
    }

    private var locationDetail: String {
        switch permissions.locationStatus {
        case .denied:
            return String(localized: "系统里已经把定位关掉了，App 没法再弹授权框。到「设置 › 隐私与安全性 › 定位服务」打开「万能GPS补全」并选「始终允许」；如果最上面的「定位服务」总开关也是关的，先把它打开。")
        case .restricted:
            return String(localized: "定位被系统限制住了（家长控制、屏幕使用时间或公司设备管理），App 没法弹授权框，也没法绕开。")
        case .authorizedWhenInUse:
            return String(localized: "现在是「使用期间」。关掉 App 就停止记录，那段时间拍的照片补不上；改成「始终允许」才管用。")
        default:
            return String(localized: "这是核心。选了始终允许，你出门拍照时系统会在移动时叫醒 App 记一个位置点；只选「使用期间」，关掉 App 就断了。")
        }
    }

    private var locationActionTitle: String {
        switch permissions.locationStatus {
        case .notDetermined: return String(localized: "授权定位")
        case .authorizedWhenInUse: return String(localized: "去设置改成「始终允许」")
        case .restricted: return String(localized: "去设置看看")
        default: return String(localized: "去设置打开定位")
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
                principleLine("1", String(localized: "手机在后台记下你走过的位置"))
                principleLine("2", String(localized: "照片和视频带着拍摄时间进来"))
                principleLine("3", String(localized: "对上了，就把那个地点补给它"))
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
