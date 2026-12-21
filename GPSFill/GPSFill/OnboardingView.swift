import SwiftUI

struct OnboardingView: View {

    @EnvironmentObject private var permissions: PermissionStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header

                referenceCard

                stepCard(
                    index: 1,
                    title: String(localized: "读取照片库"),
                    detail: String(localized: "选「完全访问」，用来找出缺位置的照片和视频。"),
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

    // MARK: - 两种定位方式

    private var referenceCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("两种定位方式", systemImage: "lightbulb")
                .font(.subheadline.weight(.semibold))

            methodRow(
                symbol: "photo.on.rectangle",
                title: String(localized: "相册参考"),
                detail: String(localized: "带定位的照片和视频，直接当参考。"),
                showsLocationControl: false
            )

            methodRow(
                symbol: "location",
                title: String(localized: "后台轨迹"),
                detail: trackDetail,
                showsLocationControl: true
            )

            Divider()

            Text("开启后台轨迹后，会优先用这台手机的轨迹；没有轨迹结果时，再用相册里带定位的照片作参考。共用的 iCloud 账号里可能也有其他设备的照片。缺位置的照片和视频，按拍摄时间对上参考，就能补回地点。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var trackDetail: String {
        switch permissions.locationStatus {
        case .authorizedAlways:
            return String(localized: "随时都能匹配到位置，几乎不耗电。")
        case .authorizedWhenInUse:
            return String(localized: "改成「始终允许」后，随时都能匹配到位置，几乎不耗电")
        default:
            return String(localized: "需要开启位置。开启后，随时都能匹配到位置，几乎不耗电。")
        }
    }

    @ViewBuilder
    private var locationControl: some View {
        switch permissions.locationStatus {
        case .authorizedAlways:
            Label("已开启", systemImage: "checkmark.circle.fill")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.green)
                .padding(.top, 3)
        case .restricted:
            Text("受系统限制")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.top, 3)
        default:
            Button {
                Task { await permissions.requestLocationAccess() }
            } label: {
                Label(locationButtonTitle, systemImage: "location")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(permissions.isRequesting)
            .padding(.top, 3)
        }
    }

    private var locationButtonTitle: String {
        permissions.locationStatus == .notDetermined
            ? String(localized: "开启后台轨迹")
            : String(localized: "去设置")
    }

    private func methodRow(symbol: String,
                           title: String,
                           detail: String,
                           showsLocationControl: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 32, height: 32)
                .background(Color.accentColor.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if showsLocationControl {
                    locationControl
                }
            }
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
