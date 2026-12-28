import AppKit
import Foundation

/// Native macOS handoff helpers for "用 IINA 打开" and "在访达中显示".
@MainActor
enum ExternalPlayerHelper {
    static func iinaAppURL() -> URL? {
        if let found = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.colliderli.iina") {
            return found
        }
        let standard = URL(fileURLWithPath: "/Applications/IINA.app")
        if FileManager.default.fileExists(atPath: standard.path) {
            return standard
        }
        return nil
    }

    static func openInIINA(localPath: String?, fallbackStreamURL: URL?) -> String? {
        if let localPath, !localPath.isEmpty, FileManager.default.fileExists(atPath: localPath) {
            let fileURL = URL(fileURLWithPath: localPath)
            if let iinaURL = iinaAppURL() {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                NSWorkspace.shared.open([fileURL], withApplicationAt: iinaURL, configuration: config)
                return nil
            }
            if let encoded = fileURL.absoluteString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
               let schemeURL = URL(string: "iina://weblink?url=\(encoded)") {
                if NSWorkspace.shared.open(schemeURL) {
                    return nil
                }
            }
            NSWorkspace.shared.open(fileURL)
            return "未检测到 IINA，已改用系统默认播放器打开"
        }

        if let streamURL = fallbackStreamURL {
            if let encoded = streamURL.absoluteString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
               let schemeURL = URL(string: "iina://weblink?url=\(encoded)") {
                if NSWorkspace.shared.open(schemeURL) {
                    return nil
                }
            }
            return "未检测到 IINA（请安装 /Applications/IINA.app）"
        }

        return "无法定位视频文件或流地址"
    }

    static func revealInFinder(localPath: String?) -> String? {
        guard let localPath, !localPath.isEmpty else {
            return "远程服务器暂不支持在本地访达中显示"
        }
        guard FileManager.default.fileExists(atPath: localPath) else {
            return "本地文件不存在或磁盘未挂载"
        }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: localPath)])
        return nil
    }
}
