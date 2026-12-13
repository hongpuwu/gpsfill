import Foundation
import UIKit

/// 「设置 → 反馈」用的邮件入口。
///
/// App 本身不上传任何东西：这里只拼一个 `mailto:` URL，
/// 由用户在自己的邮件 App 里确认并发送。所以隐私标签仍然是 Data Not Collected。
enum FeedbackMail {

    /// 收反馈的邮箱。
    static let address = "hpuwu@163.com"

    static var subject: String { String(localized: "\(appName) 反馈") }

    /// 打开系统邮件 App，正文和诊断信息已经填好。
    /// 设备上没有可用的邮件 App 时回调 `onFailure`（调用方负责提示用户复制地址）。
    @MainActor
    static func open(context: [String: String] = [:], onFailure: @escaping () -> Void) {
        guard let url = url(context: context) else {
            onFailure()
            return
        }
        UIApplication.shared.open(url, options: [:]) { ok in
            if !ok { onFailure() }
        }
    }

    @MainActor
    static func copyAddress() {
        UIPasteboard.general.string = address
    }

    static func url(context: [String: String] = [:]) -> URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = address
        components.queryItems = [
            URLQueryItem(name: "subject", value: subject),
            URLQueryItem(name: "body", value: body(context: context)),
        ]
        return components.url
    }

    /// 邮件正文：上面留空给用户写，下面是可以删掉的诊断信息。
    static func body(context: [String: String]) -> String {
        var lines = ["", "", ""]
        lines.append(String(localized: "—— 下面这些能帮我定位问题，不介意的话留着 ——"))
        lines.append(String(localized: "App: \(appName) \(version) (\(build))"))
        lines.append(String(localized: "iOS: \(UIDevice.current.systemVersion)"))
        lines.append(String(localized: "机型: \(modelIdentifier)"))
        lines.append(String(localized: "区域: \(Locale.current.identifier)"))
        for key in context.keys.sorted() {
            if let value = context[key], !value.isEmpty {
                lines.append("\(key): \(value)")
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - 诊断信息

    /// 本地化后的 App 名称（Info.plist 的 CFBundleDisplayName）。
    static var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "GPS Fill"
    }

    private static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }

    private static var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
    }

    /// 硬件标识（例如 iPhone17,1）。比 `UIDevice.current.model` 的「iPhone」有用得多。
    private static var modelIdentifier: String {
        var info = utsname()
        uname(&info)
        let identifier: String = withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return identifier.isEmpty ? UIDevice.current.model : identifier
    }
}
