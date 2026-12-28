// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import Darwin

/// Process entry point. Resolve and lock the data tree before SwiftUI creates
/// any stores, which may themselves trigger core initialization.
@main
enum SoraLaunch {
    private static let arguments = Array(CommandLine.arguments.dropFirst())
    private static let stock = URL.applicationSupportDirectory.appending(path: "SORA").standardizedFileURL
    static var singleGame: Bool { arguments.first == "--sora-rom" }
    static let root: URL = {
        guard singleGame, arguments.count >= 4, arguments[2] == "--sora-root" else { return stock }
        return URL(fileURLWithPath: arguments[3], isDirectory: true).standardizedFileURL
    }()
    static var slotPrefix: String {
        root.path == stock.path ? "sora.state." : "sora.externalState." + root.path + "/"
    }

    private static func describe() -> Never {
        let bundle = Bundle.main
        let keys = ["resolutionFactor", "layoutOption", "swapScreen", "useDiskShaderCache"]
        var overrides = [String: NSNumber]()
        if let domain = bundle.bundleIdentifier,
           let saved = UserDefaults.standard.persistentDomain(forName: domain) {
            for key in keys {
                overrides[key] = saved["fuji.settings." + key] as? NSNumber
            }
        }
        let info: [String: Any] = [
            "globalOverrides": overrides,
            "protocol": 1,
            "version": bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") ?? "",
            "build": bundle.object(forInfoDictionaryKey: "CFBundleVersion") ?? "",
            "dataRoot": stock.path,
            "preferencesDomain": bundle.bundleIdentifier ?? "",
            "capabilities": ["singleGame", "dataRoot", "freshShaders", "sessionLock", "startEvent"],
            "directories": ["saves": "sdmc/Nintendo 3DS", "states": "states",
                            "mods": "load/mods", "textures": "load/textures", "backups": "Backups"],
            "formats": ["3ds", "cci"]
        ]
        guard var data = try? JSONSerialization.data(withJSONObject: info, options: [.sortedKeys]) else { exit(74) }
        data.append(10)
        FileHandle.standardOutput.write(data)
        exit(0)
    }

    private static func validateSession() {
        let fm = FileManager.default
        var args = arguments
        if args.last == "--fresh-shaders" { args.removeLast() }
        guard args.count == 2 || args.count == 4, args[1].hasPrefix("/") else { exit(64) }
        let rom = URL(fileURLWithPath: args[1])
        guard ["3ds", "cci"].contains(rom.pathExtension.lowercased()),
              fm.isReadableFile(atPath: rom.path),
              let values = try? rom.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, (values.fileSize ?? 0) > 0 else { exit(66) }
        if args.count == 4 {
            guard args[2] == "--sora-root", args[3].hasPrefix("/"), args[3] == root.path,
                  root.path != "/", root.path.caseInsensitiveCompare(stock.path) != .orderedSame,
                  !root.path.lowercased().hasPrefix(stock.path.lowercased() + "/"),
                  !stock.path.lowercased().hasPrefix(root.path.lowercased() + "/"),
                  let marker = try? root.appending(path: ".sora-profile")
                      .resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  marker.isRegularFile == true, marker.isSymbolicLink == false else { exit(66) }
        }
        guard root.path == root.resolvingSymlinksInPath().path else { exit(66) }
    }

    @MainActor static func main() {
        if arguments == ["--sora-info"] { describe() }
        if singleGame {
            validateSession()
        } else {
            guard !arguments.contains(where: { $0.hasPrefix("--sora-") || $0 == "--fresh-shaders" }) else { exit(64) }
            do { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
            catch { exit(73) }
        }

        // Retain the descriptor until process exit, including core shutdown.
        let fd = open(root.appending(path: ".sora-session.lock").path,
                      O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_RDWR, 0o600)
        var status = stat()
        guard fd >= 0, fstat(fd, &status) == 0, status.st_mode & S_IFMT == S_IFREG,
              status.st_nlink == 1, status.st_uid == getuid(),
              flock(fd, LOCK_EX | LOCK_NB) == 0 else { exit(75) }
        SoraConfigureSession(root, singleGame && arguments.last == "--fresh-shaders")
        AzaharFujiApp.main()
    }
}
