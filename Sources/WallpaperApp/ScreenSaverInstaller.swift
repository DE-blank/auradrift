import AppKit
import Foundation

enum ScreenSaverInstallError: Error, LocalizedError {
    case embeddedBundleUnavailable

    var errorDescription: String? {
        switch self {
        case .embeddedBundleUnavailable:
            return "Auradrift.saver is not bundled in this build. Run scripts/build-app.sh to build Auradrift.app."
        }
    }
}

@MainActor
enum ScreenSaverInstaller {
    enum InstallStatus: Equatable {
        case notInstalled
        case outdated
        case installed
        case unavailableInDevBuild
    }

    static var embeddedSaverURL: URL? {
        let fm = FileManager.default
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("Auradrift.saver"),
           fm.fileExists(atPath: bundled.path) {
            return bundled
        }
        let devFallback = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent("dist/Auradrift.saver")
        if fm.fileExists(atPath: devFallback.path) {
            return devFallback
        }
        return nil
    }

    static var installedSaverURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Screen Savers/Auradrift.saver", isDirectory: true)
    }

    static func currentStatus() -> InstallStatus {
        guard let embedded = embeddedSaverURL else {
            return .unavailableInDevBuild
        }
        let installed = installedSaverURL
        let fm = FileManager.default
        guard fm.fileExists(atPath: installed.path) else {
            return .notInstalled
        }
        return bundlesMatch(embedded, installed) ? .installed : .outdated
    }

    static func installOrUpdate() throws {
        guard let embedded = embeddedSaverURL else {
            throw ScreenSaverInstallError.embeddedBundleUnavailable
        }
        let fm = FileManager.default
        let targetDir = installedSaverURL.deletingLastPathComponent()
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let tempURL = targetDir.appendingPathComponent(".Auradrift.saver.tmp-\(UUID().uuidString)")
        try? fm.removeItem(at: tempURL)
        try fm.copyItem(at: embedded, to: tempURL)

        if fm.fileExists(atPath: installedSaverURL.path) {
            _ = try fm.replaceItemAt(installedSaverURL, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: installedSaverURL)
        }
    }

    static func openScreenSaverSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.ScreenSaver-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    static func startScreenSaverNow() {
        let engineURL = URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app")
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: engineURL, configuration: config)
    }

    private static func bundlesMatch(_ lhs: URL, _ rhs: URL) -> Bool {
        let lhsExec = lhs.appendingPathComponent("Contents/MacOS/AuradriftSaver")
        let rhsExec = rhs.appendingPathComponent("Contents/MacOS/AuradriftSaver")
        guard let lhsAttrs = try? FileManager.default.attributesOfItem(atPath: lhsExec.path),
              let rhsAttrs = try? FileManager.default.attributesOfItem(atPath: rhsExec.path),
              let lhsSize = lhsAttrs[.size] as? NSNumber,
              let rhsSize = rhsAttrs[.size] as? NSNumber else {
            return false
        }
        if lhsSize != rhsSize {
            return false
        }
        let lhsVersion = Bundle(url: lhs)?.infoDictionary?["CFBundleVersion"] as? String
        let rhsVersion = Bundle(url: rhs)?.infoDictionary?["CFBundleVersion"] as? String
        return lhsVersion == rhsVersion
    }
}
