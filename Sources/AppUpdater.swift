import AppKit
import Foundation
import SwiftUI

struct AppUpdateRelease: Equatable {
    let version: String
    let tagName: String
    let title: String
    let notes: String
    let htmlURL: URL
    let assetURL: URL?
    let assetSize: Int64
}

enum AppUpdateState: Equatable {
    case idle
    case checking
    case upToDate(Date)
    case available(AppUpdateRelease)
    case downloading(AppUpdateRelease, progress: Double)
    case installing(AppUpdateRelease)
    case error(String)

    var availableRelease: AppUpdateRelease? {
        switch self {
        case .available(let rel), .downloading(let rel, _), .installing(let rel):
            return rel
        default:
            return nil
        }
    }

    var isBusy: Bool {
        switch self {
        case .checking, .downloading, .installing:
            return true
        default:
            return false
        }
    }
}

private final class UpdateDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    let onProgress: (Double) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private var destinationURL: URL?

    init(onProgress: @escaping (Double) -> Void) {
        self.onProgress = onProgress
    }

    func download(from url: URL, to dest: URL, userAgent: String) async throws -> URL {
        self.destinationURL = dest
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 180)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let config = URLSessionConfiguration.ephemeral
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withCheckedThrowingContinuation { cont in
            self.continuation = cont
            let task = session.downloadTask(with: request)
            task.resume()
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let ratio = min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        onProgress(ratio)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let dest = destinationURL else {
            continuation?.resume(throwing: NSError(domain: "AppUpdater", code: 1, userInfo: [NSLocalizedDescriptionKey: LT("Не задан путь сохранения")]))
            continuation = nil
            return
        }
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            continuation?.resume(throwing: NSError(domain: "AppUpdater", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: L("Сервер вернул HTTP \(http.statusCode)", "Server returned HTTP \(http.statusCode)")]))
            continuation = nil
            return
        }
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
            try fm.moveItem(at: location, to: dest)
            continuation?.resume(returning: dest)
            continuation = nil
        } catch {
            continuation?.resume(throwing: error)
            continuation = nil
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        continuation?.resume(throwing: error)
        continuation = nil
    }
}

@MainActor
final class AppUpdater: ObservableObject {
    static let shared = AppUpdater()

    static let repoSlug = "bulava92/dots-companion"
    static let latestReleaseAPI = URL(string: "https://api.github.com/repos/\(repoSlug)/releases?per_page=10")!
    static let allowedDownloadPrefix = "https://github.com/\(repoSlug)/releases/download/"
    static let macAssetName = "DotsCompanion-macOS.zip"

    private let lastCheckKey = "dots.updater.lastCheckAt"
    private let autoCheckKey = "dots.updater.autoCheck"
    private let checkInterval: TimeInterval = 12 * 3600

    @Published private(set) var state: AppUpdateState = .idle
    @Published var bannerDismissed: Bool = false

    private var backgroundLoop: Task<Void, Never>?

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "0.5.7"
    }

    var autoCheckEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: autoCheckKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: autoCheckKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: autoCheckKey)
        }
    }

    func startBackgroundChecks() {
        guard backgroundLoop == nil else { return }
        backgroundLoop = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            while !Task.isCancelled {
                guard let self else { return }
                if self.autoCheckEnabled {
                    let last = UserDefaults.standard.double(forKey: self.lastCheckKey)
                    if Date().timeIntervalSince1970 - last >= self.checkInterval {
                        await self.checkForUpdates(userInitiated: false)
                    }
                }
                try? await Task.sleep(nanoseconds: UInt64(self.checkInterval) * 1_000_000_000)
            }
        }
    }

    func triggerManualCheck() {
        Task { await checkForUpdates(userInitiated: true) }
    }

    func dismissBanner() {
        bannerDismissed = true
        if case .error = state {
            state = .idle
        }
    }

    func checkForUpdates(userInitiated: Bool) async {
        guard !state.isBusy else { return }
        if userInitiated {
            bannerDismissed = false
            state = .checking
        }
        do {
            var request = URLRequest(url: Self.latestReleaseAPI, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("DotsCompanion/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                throw NSError(domain: "AppUpdater", code: code, userInfo: [NSLocalizedDescriptionKey: L("Не удалось проверить релизы (HTTP \(code))", "Failed to check releases (HTTP \(code))")])
            }
            guard let releases = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                throw NSError(domain: "AppUpdater", code: 2, userInfo: [NSLocalizedDescriptionKey: LT("Некорректный ответ GitHub API")])
            }
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastCheckKey)

            for json in releases {
                let isDraft = (json["draft"] as? Bool) ?? false
                let isPrerelease = (json["prerelease"] as? Bool) ?? false
                guard !isDraft && !isPrerelease,
                      let tagName = json["tag_name"] as? String,
                      let htmlRaw = json["html_url"] as? String,
                      let htmlURL = URL(string: htmlRaw) else {
                    continue
                }

                let assets = (json["assets"] as? [[String: Any]]) ?? []
                guard let matched = assets.first(where: { ($0["name"] as? String) == Self.macAssetName }),
                      let urlStr = matched["browser_download_url"] as? String,
                      urlStr.hasPrefix(Self.allowedDownloadPrefix),
                      let assetURL = URL(string: urlStr) else {
                    continue
                }

                let remoteVersion = Self.normalizeVersion(tagName)
                if Self.isNewerVersion(remoteVersion, than: currentVersion) {
                    let assetSize = (matched["size"] as? NSNumber)?.int64Value ?? 0
                    let rawBody = (json["body"] as? String) ?? ""
                    let release = AppUpdateRelease(
                        version: remoteVersion,
                        tagName: tagName,
                        title: (json["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? tagName,
                        notes: Self.compactNotes(rawBody),
                        htmlURL: htmlURL,
                        assetURL: assetURL,
                        assetSize: assetSize
                    )
                    bannerDismissed = false
                    state = .available(release)
                } else {
                    state = userInitiated ? .upToDate(Date()) : .idle
                }
                return
            }

            state = userInitiated ? .upToDate(Date()) : .idle
        } catch {
            if userInitiated {
                bannerDismissed = false
                state = .error(error.localizedDescription)
            } else {
                state = .idle
            }
        }
    }

    func downloadAndInstall(_ release: AppUpdateRelease) {
        guard !state.isBusy else { return }
        guard let assetURL = release.assetURL,
              assetURL.absoluteString.hasPrefix(Self.allowedDownloadPrefix) else {
            NSWorkspace.shared.open(release.htmlURL)
            return
        }

        let currentAppURL = Bundle.main.bundleURL
        guard currentAppURL.pathExtension == "app" else {
            state = .error(LT("Обновление работает только для собранного .app бандла"))
            return
        }
        let parentDir = currentAppURL.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parentDir.path) else {
            state = .error(L("Нет прав записи в \(parentDir.path). Открой релиз и обнови вручную.", "No write permission in \(parentDir.path). Open the release and update manually."))
            return
        }

        bannerDismissed = false
        state = .downloading(release, progress: 0)

        let version = currentVersion
        Task { [weak self] in
            guard let self else { return }
            let fm = FileManager.default
            let workDir = fm.temporaryDirectory.appendingPathComponent("DotsCompanionUpdate-\(UUID().uuidString)", isDirectory: true)
            do {
                try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
                let zipURL = workDir.appendingPathComponent(Self.macAssetName)
                let delegate = UpdateDownloadDelegate { [weak self] ratio in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        if case .downloading(let rel, _) = self.state {
                            self.state = .downloading(rel, progress: ratio)
                        }
                    }
                }
                _ = try await delegate.download(from: assetURL, to: zipURL, userAgent: "DotsCompanion/\(version)")

                state = .installing(release)
                let extractDir = workDir.appendingPathComponent("extracted", isDirectory: true)
                try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)

                let newAppURL: URL = try await Task.detached(priority: .userInitiated) {
                    try Self.runProcess("/usr/bin/ditto", ["-xk", zipURL.path, extractDir.path])
                    let entries = try fm.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: nil)
                    guard let appBundle = entries.first(where: { $0.lastPathComponent == "Dots Companion.app" })
                            ?? entries.first(where: { $0.lastPathComponent == "Аля.app" })
                            ?? entries.first(where: { $0.pathExtension == "app" }) else {
                        throw NSError(domain: "AppUpdater", code: 3, userInfo: [NSLocalizedDescriptionKey: LT("В архиве не найден .app бандл")])
                    }
                    let execPath = appBundle.appendingPathComponent("Contents/MacOS/AlyaCompanion").path
                    let plistPath = appBundle.appendingPathComponent("Contents/Info.plist").path
                    guard fm.isExecutableFile(atPath: execPath), fm.fileExists(atPath: plistPath) else {
                        throw NSError(domain: "AppUpdater", code: 4, userInfo: [NSLocalizedDescriptionKey: LT("Повреждённый архив обновления")])
                    }
                    _ = try? Self.runProcess("/usr/bin/xattr", ["-dr", "com.apple.quarantine", appBundle.path])
                    return appBundle
                }.value

                try Self.launchSwapScript(
                    oldPID: ProcessInfo.processInfo.processIdentifier,
                    targetAppPath: currentAppURL.path,
                    newAppPath: newAppURL.path,
                    workDirPath: workDir.path
                )
                NSApp.terminate(nil)
            } catch {
                try? fm.removeItem(at: workDir)
                state = .error(error.localizedDescription)
            }
        }
    }

    nonisolated private static func runProcess(_ launchPath: String, _ args: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = args
        let stderr = Pipe()
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let msg = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw NSError(
                domain: "AppUpdater",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: msg.isEmpty ? L("Ошибка команды \(launchPath)", "Command failed: \(launchPath)") : msg]
            )
        }
    }

    nonisolated private static func launchSwapScript(
        oldPID: Int32,
        targetAppPath: String,
        newAppPath: String,
        workDirPath: String
    ) throws {
        let scriptURL = URL(fileURLWithPath: workDirPath).appendingPathComponent("apply-update.sh")
        let script = """
        #!/bin/sh
        OLD_PID="$1"
        TARGET="$2"
        NEW_APP="$3"
        WORK_DIR="$4"
        BACKUP="${WORK_DIR}/backup.app"

        i=0
        while kill -0 "$OLD_PID" 2>/dev/null && [ "$i" -lt 100 ]; do
          sleep 0.1
          i=$((i + 1))
        done

        if [ -d "$TARGET" ]; then
          mv "$TARGET" "$BACKUP" || exit 1
        fi
        if mv "$NEW_APP" "$TARGET"; then
          rm -rf "$BACKUP" "$WORK_DIR"
          open -n "$TARGET"
        else
          if [ -d "$BACKUP" ]; then
            mv "$BACKUP" "$TARGET"
          fi
          rm -rf "$WORK_DIR"
          exit 1
        fi
        """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
        launcher.arguments = [scriptURL.path, "\(oldPID)", targetAppPath, newAppPath, workDirPath]
        launcher.standardOutput = FileHandle.nullDevice
        launcher.standardError = FileHandle.nullDevice
        try launcher.run()
    }

    static func normalizeVersion(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    static func isNewerVersion(_ remote: String, than local: String) -> Bool {
        let rParts = normalizeVersion(remote).split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        let lParts = normalizeVersion(local).split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        let count = max(rParts.count, lParts.count)
        for i in 0..<count {
            let rv = i < rParts.count ? rParts[i] : 0
            let lv = i < lParts.count ? lParts[i] : 0
            if rv != lv { return rv > lv }
        }
        return false
    }

    private static func compactNotes(_ raw: String) -> String {
        let lines = raw
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") && !$0.hasPrefix("![") }
        let joined = lines.prefix(3).joined(separator: " • ")
        if joined.count > 180 {
            return String(joined.prefix(177)) + "…"
        }
        return joined
    }
}

struct UpdateTopBarBadge: View {
    @ObservedObject private var updater = AppUpdater.shared
    @ObservedObject private var loc = AppLocalization.shared
    let accent: Color
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 8) {
            Text("v\(updater.currentVersion)")
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.tertiary)

            switch updater.state {
            case .checking:
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.75)
                    Text(LT("Проверка…"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(Color.primary.opacity(0.055), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75))

            case .available(let release):
                Button {
                    if updater.bannerDismissed {
                        updater.bannerDismissed = false
                    } else {
                        updater.downloadAndInstall(release)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 11))
                        Text(L("Обновить до v\(release.version)", "Update to v\(release.version)"))
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(accent.opacity(hovered ? 0.22 : 0.14), in: Capsule())
                    .overlay(Capsule().strokeBorder(accent.opacity(hovered ? 0.55 : 0.36), lineWidth: 0.85))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .onHover { hovered = $0 }
                .help(L("Доступно обновление v\(release.version)", "Update v\(release.version) available"))

            case .downloading(_, let progress):
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.72)
                    Text(L("Загрузка \(Int(progress * 100))%", "Downloading \(Int(progress * 100))%"))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(accent)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(accent.opacity(0.12), in: Capsule())
                .overlay(Capsule().strokeBorder(accent.opacity(0.30), lineWidth: 0.75))

            case .installing:
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.72)
                    Text(LT("Установка…"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(accent)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(accent.opacity(0.12), in: Capsule())
                .overlay(Capsule().strokeBorder(accent.opacity(0.30), lineWidth: 0.75))

            case .upToDate:
                Button {
                    updater.triggerManualCheck()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.green)
                        Text("\(LT("Актуально")) ✓")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(Color.primary.opacity(hovered ? 0.09 : 0.055), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(hovered ? 0.16 : 0.09), lineWidth: 0.75))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .onHover { hovered = $0 }
                .help(LT("Установлена последняя версия. Нажми, чтобы проверить снова."))

            case .idle, .error:
                Button {
                    updater.triggerManualCheck()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10, weight: .semibold))
                        Text(LT("Проверить обновления"))
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(hovered ? .primary : .secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(Color.primary.opacity(hovered ? 0.10 : 0.06), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(hovered ? 0.18 : 0.10), lineWidth: 0.75))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .onHover { hovered = $0 }
                .help(LT("Проверить обновления"))
            }
        }
    }
}

struct UpdateBannerView: View {
    @ObservedObject private var updater = AppUpdater.shared
    @ObservedObject private var loc = AppLocalization.shared
    let accent: Color

    var body: some View {
        if !updater.bannerDismissed {
            switch updater.state {
            case .available(let release):
                bannerCard(
                    icon: "arrow.down.circle.fill",
                    iconColor: accent,
                    title: L("Доступно обновление v\(release.version)", "Update v\(release.version) available"),
                    subtitle: release.notes.isEmpty ? LT("Новая версия Dots Companion готова к установке") : release.notes
                ) {
                    HStack(spacing: 8) {
                        Button(LT("Релиз")) {
                            NSWorkspace.shared.open(release.htmlURL)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button(L("Обновить", "Update")) {
                            updater.downloadAndInstall(release)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(accent)
                        .controlSize(.small)

                        Button {
                            updater.dismissBanner()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            case .downloading(let release, let progress):
                bannerCard(
                    icon: "arrow.down.circle",
                    iconColor: accent,
                    title: L("Скачиваю Dots Companion v\(release.version)…", "Downloading Dots Companion v\(release.version)…"),
                    subtitle: "\(Int(progress * 100))%"
                ) {
                    ProgressView(value: progress)
                        .frame(width: 110)
                        .tint(accent)
                }
            case .installing(let release):
                bannerCard(
                    icon: "sparkles",
                    iconColor: accent,
                    title: L("Устанавливаю v\(release.version) и перезапускаю…", "Installing v\(release.version) and relaunching…"),
                    subtitle: LT("Приложение перезапустится автоматически")
                ) {
                    ProgressView()
                        .controlSize(.small)
                }
            case .error(let message):
                bannerCard(
                    icon: "exclamationmark.triangle.fill",
                    iconColor: .orange,
                    title: LT("Не удалось обновить"),
                    subtitle: message
                ) {
                    HStack(spacing: 8) {
                        Button(LT("Повторить")) {
                            updater.triggerManualCheck()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button {
                            updater.dismissBanner()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            default:
                EmptyView()
            }
        }
    }

    private func bannerCard<Actions: View>(
        icon: String,
        iconColor: Color,
        title: String,
        subtitle: String,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(iconColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            actions()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(iconColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(iconColor.opacity(0.28), lineWidth: 1)
        )
        .padding(.horizontal, 24)
        .padding(.top, 12)
    }
}
