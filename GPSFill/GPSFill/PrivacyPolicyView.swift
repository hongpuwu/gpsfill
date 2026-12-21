import SwiftUI

/// 应用内隐私政策。
/// 上架时 App Store Connect 里还要填一个公网 URL，但用户真正会点开的是这里，
/// 所以内容用原生视图写清楚，不依赖一份托管在外的文档。
struct PrivacyPolicyView: View {

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("位置数据只存在你自己的手机里，不上传、不分享、不出售。")
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)

                    section("位置与轨迹") {
                        line("后台轨迹", "开启后会在后台记录本机位置；匹配时优先采用本机轨迹，没有轨迹结果时才参考相册里带定位的照片。不开也能手动指定地点")
                        line("存放位置", "仅本机 App 的沙盒目录")
                        line("是否上传", "否。没有服务器，App 里没有任何上报代码")
                        line("保留期限", "90 天以上的轨迹点自动降采样，每 30 分钟最多留 1 个")
                        line("删除方式", "设置 → 数据 → 清空轨迹数据，立即删除")
                        Text("高精度模式会连续定位，直到切回其他模式。")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }

                    section("照片库") {
                        line("读取", "媒体类型、拍摄时间、是否已有位置及其坐标、生成缩略图")
                        line("参考", "带位置的照片和视频只在轨迹没有结果时作为参考，按拍摄时间匹配；只在本机读取")
                        line("写入", "只写相册数据库里的位置字段，照片和视频文件一个字节都不改")
                        line("是否上传", "否。缩略图只在本地渲染")
                    }

                    section("时间校准") {
                        Text("照片时间偏移只保存在本机，用于匹配；不会改动照片和视频的拍摄时间。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    section("地名查询") {
                        Text("把坐标显示成地名、或搜索地名时，用的是系统自带的 CLGeocoder 和 MKLocalSearch。这些请求由 iOS 直接发往 Apple 的地图服务（大陆底图由高德提供），App 自身不收集、不记录、不上传。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("不想产生任何网络请求时，断网使用即可：地名会显示成坐标，其他功能不受影响。")
                            .font(.footnote)
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    section("反馈邮件") {
                        Text("设置里的「反馈」按钮只是打开你自己的邮件 App，收件人和版本信息已经填好。App 本身不发送、不上传任何内容，发不发由你决定。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("邮件里会有：你写的内容、App 版本、iOS 版本、机型、区域，以及权限状态和轨迹点数量。只用来定位问题，随时可以要求删除。")
                            .font(.footnote)
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    section("不做什么") {
                        bullet("不需要注册，没有账号体系")
                        bullet("不收集 IDFA / IDFV 等设备标识")
                        bullet("不接入任何第三方统计、广告、崩溃上报 SDK")
                        bullet("不自动改你的相册，所有写入都要你手动勾选并确认")
                    }

                    Text("适用版本 1.0.1 起 · 最后更新 2026-12-19")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("隐私政策")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func section(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            VStack(alignment: .leading, spacing: 6) {
                content()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func line(_ title: LocalizedStringKey, _ value: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .leading)
            Text(value)
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func bullet(_ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("·")
                .font(.footnote)
                .foregroundStyle(.tertiary)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
