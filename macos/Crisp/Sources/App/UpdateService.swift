import AppKit
import Foundation
import Observation

struct GitHubReleaseAsset: Decodable, Sendable {
    let name: String
    let browser_download_url: String
    let size: Int64
}

struct GitHubReleaseInfo: Decodable, Sendable {
    let tag_name: String
    let name: String?
    let body: String?
    let html_url: String
    let assets: [GitHubReleaseAsset]

    var cleanVersion: String {
        tag_name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
    }

    var preferredZipAsset: GitHubReleaseAsset? {
        assets.first(where: { $0.name.lowercased().hasSuffix(".zip") && $0.name.lowercased().contains("macos") })
            ?? assets.first(where: { $0.name.lowercased().hasSuffix(".zip") })
    }
}

enum UpdateState: Equatable {
    case idle
    case checking
    case upToDate(current: String)
    case updateAvailable(version: String, notes: String, downloadURL: String?, htmlURL: String, assetSize: Int64)
    case downloading(progress: Double)
    case installing
    case failed(message: String)
}

@MainActor
@Observable
final class UpdateService {
    static let shared = UpdateService()
    static let repoSlug = "star-evan/crisp"

    var state: UpdateState = .idle
    var autoCheckEnabled: Bool = (UserDefaults.standard.object(forKey: "CrispAutoCheckUpdates") as? Bool ?? true) {
        didSet {
            UserDefaults.standard.set(autoCheckEnabled, forKey: "CrispAutoCheckUpdates")
        }
    }

    private static let lastCheckKey = "CrispLastUpdateCheckTimestamp"

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.2.0"
    }

    private init() {}

    func checkInBackgroundIfDue() {
        guard autoCheckEnabled else { return }
        let last = UserDefaults.standard.double(forKey: Self.lastCheckKey)
        let now = Date().timeIntervalSince1970
        // Check at most once every 24 hours automatically
        guard now - last >= 86_400 else { return }
        Task {
            await checkForUpdates(userInitiated: false)
        }
    }

    func checkForUpdates(userInitiated: Bool) async {
        if case .downloading = state { return }
        if case .installing = state { return }

        if userInitiated {
            state = .checking
        }

        let endpoint = "https://api.github.com/repos/\(Self.repoSlug)/releases/latest"
        guard let url = URL(string: endpoint) else { return }

        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Crisp-macOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastCheckKey)

            guard let http = response as? HTTPURLResponse else {
                if userInitiated { state = .failed(message: "Invalid network response.") }
                return
            }

            if http.statusCode == 404 {
                if userInitiated {
                    state = .upToDate(current: currentVersion)
                }
                return
            }

            guard (200...299).contains(http.statusCode) else {
                if userInitiated {
                    state = .failed(message: "GitHub API returned HTTP \(http.statusCode).")
                }
                return
            }

            let release = try JSONDecoder().decode(GitHubReleaseInfo.self, from: data)
            let remoteVer = release.cleanVersion
            if Self.isVersion(remoteVer, newerThan: currentVersion) {
                let zipAsset = release.preferredZipAsset
                state = .updateAvailable(
                    version: remoteVer,
                    notes: release.body?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                    downloadURL: zipAsset?.browser_download_url,
                    htmlURL: release.html_url,
                    assetSize: zipAsset?.size ?? 0
                )
                if !userInitiated {
                    NotificationCenter.default.post(name: Self.didFindUpdateNotification, object: remoteVer)
                }
            } else if userInitiated {
                state = .upToDate(current: currentVersion)
            }
        } catch {
            if userInitiated {
                state = .failed(message: error.localizedDescription)
            }
        }
    }

    static let didFindUpdateNotification = Notification.Name("CrispDidFindUpdate")

    func downloadAndInstall(downloadURLString: String?, fallbackHTMLURL: String) {
        guard let urlStr = downloadURLString, let downloadURL = URL(string: urlStr) else {
            if let page = URL(string: fallbackHTMLURL) {
                NSWorkspace.shared.open(page)
            }
            return
        }

        state = .downloading(progress: 0.0)

        Task {
            do {
                let (bytes, response) = try await URLSession.shared.bytes(from: downloadURL)
                let expectedLength = response.expectedContentLength

                let workDir = URL(fileURLWithPath: NSTemporaryDirectory())
                    .appendingPathComponent("CrispUpdate_\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
                let zipURL = workDir.appendingPathComponent("Crisp-update.zip")
                FileManager.default.createFile(atPath: zipURL.path, contents: nil)
                let handle = try FileHandle(forWritingTo: zipURL)

                var buffer = Data()
                buffer.reserveCapacity(64 * 1024)
                var received: Int64 = 0
                var lastReported = Date.distantPast

                for try await byte in bytes {
                    buffer.append(byte)
                    received += 1
                    if buffer.count >= 64 * 1024 {
                        try handle.write(contentsOf: buffer)
                        buffer.removeAll(keepingCapacity: true)
                        let now = Date()
                        if expectedLength > 0 && now.timeIntervalSince(lastReported) >= 0.08 {
                            lastReported = now
                            state = .downloading(progress: min(0.99, Double(received) / Double(expectedLength)))
                        }
                    }
                }
                if !buffer.isEmpty {
                    try handle.write(contentsOf: buffer)
                }
                try handle.close()

                state = .installing
                try extractAndSwapApp(zipURL: zipURL, workDir: workDir)
            } catch {
                state = .failed(message: "Update failed: \(error.localizedDescription)")
            }
        }
    }

    private func extractAndSwapApp(zipURL: URL, workDir: URL) throws {
        let extractDir = workDir.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zipURL.path, extractDir.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else {
            throw NSError(domain: "CrispUpdater", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to unpack release archive."])
        }

        let newAppURL = extractDir.appendingPathComponent("Crisp.app")
        guard FileManager.default.fileExists(atPath: newAppURL.path) else {
            throw NSError(domain: "CrispUpdater", code: 2, userInfo: [NSLocalizedDescriptionKey: "Crisp.app not found in release archive."])
        }

        // Verify bundle identifier matches Crisp before replacing
        if let newBundle = Bundle(url: newAppURL),
           let bid = newBundle.bundleIdentifier,
           bid != "dev.star-evan.crisp" {
            throw NSError(domain: "CrispUpdater", code: 3, userInfo: [NSLocalizedDescriptionKey: "Unexpected bundle identifier: \(bid)"])
        }

        let currentAppURL = Bundle.main.bundleURL
        let destinationURL: URL
        if currentAppURL.pathExtension == "app" && FileManager.default.isWritableFile(atPath: currentAppURL.deletingLastPathComponent().path) {
            destinationURL = currentAppURL
        } else {
            destinationURL = URL(fileURLWithPath: "/Applications/Crisp.app")
        }

        // Launch detached handoff script to swap bundle cleanly after this process exits, then relaunch
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = """
        while kill -0 \(pid) 2>/dev/null; do sleep 0.15; done
        rm -rf "$2"
        /usr/bin/ditto "$1" "$2"
        /usr/bin/open "$2" --args --show
        rm -rf "$3"
        """

        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
        launcher.arguments = ["-c", script, "crisp-updater", newAppURL.path, destinationURL.path, workDir.path]
        try launcher.run()

        NSApp.terminate(nil)
    }

    static func isVersion(_ remote: String, newerThan local: String) -> Bool {
        let rParts = remote.split(separator: ".").compactMap { Int($0.prefix(while: \.isNumber)) }
        let lParts = local.split(separator: ".").compactMap { Int($0.prefix(while: \.isNumber)) }
        let count = max(rParts.count, lParts.count)
        for i in 0..<count {
            let rv = i < rParts.count ? rParts[i] : 0
            let lv = i < lParts.count ? lParts[i] : 0
            if rv != lv {
                return rv > lv
            }
        }
        return false
    }
}
