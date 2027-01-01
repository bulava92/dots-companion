import AppKit
import Darwin
import SwiftUI

struct MacGatewayServiceStatus: Identifiable, Equatable {
    let id: String
    let label: String
    let title: String
    let subtitle: String
    let port: Int?
    let pid: Int?
    let plistInstalled: Bool
    let portListening: Bool

    var isRunning: Bool {
        if let port, port > 0 { return pid != nil || portListening }
        return pid != nil
    }
}

struct GatewayCalendarInfo: Identifiable, Equatable {
    let id: String
    let title: String
    let source: String
    let allowsModifications: Bool
    var readAllowed: Bool
    var writeAllowed: Bool
    var deleteAllowed: Bool
}

struct MacGatewaySnapshot: Equatable {
    var runtimeExists: Bool = false
    var appInstalled: Bool = false
    var helperInstalled: Bool = false
    var engine: String = "swift-native"
    var version: String = "0.6.0"
    var mcpPort: Int = 18766
    var tunnelHealthPort: Int = 18767
    var services: [MacGatewayServiceStatus] = []
    var toolsCount: Int = 0
    var remindersAccess: String = "unknown"
    var calendarAccess: String = "unknown"
    var eventCalendarsCount: Int = 0
    var readListsCount: Int = 0
    var writeListsCount: Int = 0
    var deleteListsCount: Int = 0
    var calendars: [GatewayCalendarInfo] = []
    var musicEnabled: Bool = false
    var diagnosticsEnabled: Bool = false
    var filesEnabled: Bool = false
    var companionEnabled: Bool = false
    var tunnelConfigured: Bool = false
    var tunnelLive: Bool = false
    var enabledFileAliases: Set<String> = []

    var gatewayRunning: Bool {
        services.first(where: { $0.id == "gateway" })?.isRunning ?? false
    }
    var runningCount: Int { services.filter(\.isRunning).count }
    var installedServicesCount: Int { services.filter(\.plistInstalled).count }
}

@MainActor
final class MacGatewayStore: ObservableObject {
    static let shared = MacGatewayStore()

    nonisolated static let gatewayLabel = "guru.shd.dots.gateway"
    nonisolated static let tunnelLabel = "guru.shd.dots.tunnel"

    static let allFileAliases: [(key: String, ru: String, en: String, relPath: String)] = [
        ("documents", "Документы", "Documents", "Documents"),
        ("desktop", "Рабочий стол", "Desktop", "Desktop"),
        ("downloads", "Загрузки", "Downloads", "Downloads"),
        ("pictures", "Изображения", "Pictures", "Pictures"),
        ("music", "Музыка", "Music", "Music"),
        ("movies", "Фильмы", "Movies", "Movies"),
        ("developer", "Developer", "Developer", "Developer"),
        ("icloud", "iCloud Drive", "iCloud Drive", "Library/Mobile Documents/com~apple~CloudDocs")
    ]

    @Published var snapshot = MacGatewaySnapshot()
    @Published var isBusy = false
    @Published var statusNote: String? = nil

    private var refreshTask: Task<Void, Never>?

    var runtimeDir: URL { CompanionRuntime.gatewayDir }
    var gatewayAppURL: URL { runtimeDir.appendingPathComponent("DotsGateway.app") }

    var repoRootURL: URL? {
        let appParent = Bundle.main.bundleURL.deletingLastPathComponent()
        if FileManager.default.isExecutableFile(atPath: appParent.appendingPathComponent("scripts/install-gateway.sh").path) {
            return appParent
        }
        let devFallback = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Developer/AlyaCompanion")
        if FileManager.default.isExecutableFile(atPath: devFallback.appendingPathComponent("scripts/install-gateway.sh").path) {
            return devFallback
        }
        return nil
    }

    var shortStatusLabel: String {
        if !snapshot.appInstalled { return L("Не установлен", "Not installed") }
        if snapshot.gatewayRunning {
            return snapshot.tunnelConfigured
                ? (snapshot.tunnelLive ? L("Онлайн", "Online") : L("Локально", "Local"))
                : L("Работает", "Running")
        }
        return L("Остановлен", "Stopped")
    }

    var badgeColor: Color? {
        guard snapshot.appInstalled || snapshot.runtimeExists else { return nil }
        if snapshot.gatewayRunning { return .green }
        return .orange
    }

    func plistURL(for label: String) -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    func refresh() {
        refreshTask?.cancel()
        let dir = runtimeDir
        refreshTask = Task.detached(priority: .utility) {
            let next = await Self.collectSnapshot(runtimeDir: dir)
            await MainActor.run {
                self.snapshot = next
            }
        }
    }

    func installOrRebuild() {
        guard let script = repoRootURL?.appendingPathComponent("scripts/install-gateway.sh").path else {
            statusNote = L("Скрипт scripts/install-gateway.sh не найден", "scripts/install-gateway.sh not found")
            return
        }
        isBusy = true
        statusNote = L("Собираем и устанавливаем DotsGateway.app…", "Building and installing DotsGateway.app…")
        let dir = runtimeDir
        Task.detached(priority: .userInitiated) {
            let rc = Self.runProcess("/bin/zsh", [script])
            try? await Task.sleep(nanoseconds: 500_000_000)
            let next = await Self.collectSnapshot(runtimeDir: dir)
            await MainActor.run {
                self.snapshot = next
                self.isBusy = false
                self.statusNote = rc == 0
                    ? L("DotsGateway.app собран и запущен", "DotsGateway.app built and running")
                    : L("Ошибка сборки DotsGateway (код \(rc))", "DotsGateway install failed (exit \(rc))")
            }
        }
    }

    func uninstall() {
        guard let script = repoRootURL?.appendingPathComponent("scripts/uninstall-gateway.sh").path else {
            statusNote = L("Скрипт scripts/uninstall-gateway.sh не найден", "scripts/uninstall-gateway.sh not found")
            return
        }
        isBusy = true
        statusNote = L("Останавливаем службы DotsGateway…", "Stopping DotsGateway services…")
        let dir = runtimeDir
        Task.detached(priority: .userInitiated) {
            let rc = Self.runProcess("/bin/zsh", [script])
            try? await Task.sleep(nanoseconds: 350_000_000)
            let next = await Self.collectSnapshot(runtimeDir: dir)
            await MainActor.run {
                self.snapshot = next
                self.isBusy = false
                self.statusNote = rc == 0
                    ? L("Шлюз остановлен (токены и списки сохранены)", "Gateway stopped (tokens & lists preserved)")
                    : L("Не удалось остановить шлюз (код \(rc))", "Failed to uninstall gateway (exit \(rc))")
            }
        }
    }

    func restartService(_ label: String) {
        isBusy = true
        statusNote = nil
        let plist = plistURL(for: label).path
        let dir = runtimeDir
        Task.detached(priority: .userInitiated) {
            let domain = "gui/\(getuid())"
            let kick = Self.runProcess("/bin/launchctl", ["kickstart", "-k", "\(domain)/\(label)"])
            if kick != 0 && FileManager.default.fileExists(atPath: plist) {
                _ = Self.runProcess("/bin/launchctl", ["bootstrap", domain, plist])
                _ = Self.runProcess("/bin/launchctl", ["kickstart", "-k", "\(domain)/\(label)"])
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
            let next = await Self.collectSnapshot(runtimeDir: dir)
            await MainActor.run {
                self.snapshot = next
                self.isBusy = false
            }
        }
    }

    func restartAll() {
        isBusy = true
        statusNote = nil
        let labels = [Self.gatewayLabel, Self.tunnelLabel]
        let plists = labels.map { ($0, plistURL(for: $0).path) }
        let dir = runtimeDir
        Task.detached(priority: .userInitiated) {
            let domain = "gui/\(getuid())"
            for (label, plist) in plists where FileManager.default.fileExists(atPath: plist) {
                let kick = Self.runProcess("/bin/launchctl", ["kickstart", "-k", "\(domain)/\(label)"])
                if kick != 0 {
                    _ = Self.runProcess("/bin/launchctl", ["bootstrap", domain, plist])
                }
            }
            try? await Task.sleep(nanoseconds: 600_000_000)
            let next = await Self.collectSnapshot(runtimeDir: dir)
            await MainActor.run {
                self.snapshot = next
                self.isBusy = false
                self.statusNote = L("Службы шлюза перезапущены", "Gateway services restarted")
            }
        }
    }

    func requestRemindersAccess() {
        launchGatewayArg("--request-access", note: L("Открыт запрос доступа к Напоминаниям и Календарю для DotsGateway", "Requested Reminders & Calendar access for DotsGateway"))
    }

    func requestCalendarAccess() {
        launchGatewayArg("--request-calendar-access", note: L("Открыт запрос доступа к Календарю для DotsGateway", "Requested Calendar access for DotsGateway"))
    }

    func requestMusicAutomation() {
        launchGatewayArg("--request-music-automation", note: L("Открыт запрос управления Music.app для DotsGateway", "Requested Music.app automation for DotsGateway"))
    }

    private func launchGatewayArg(_ arg: String, note: String) {
        guard FileManager.default.fileExists(atPath: gatewayAppURL.path) else {
            statusNote = L("DotsGateway.app не установлен", "DotsGateway.app is not installed")
            return
        }
        statusNote = note
        let appPath = gatewayAppURL.path
        let dir = runtimeDir
        Task.detached(priority: .userInitiated) {
            _ = Self.runProcess("/usr/bin/open", ["-W", "-n", "-a", appPath, "--args", arg])
            let next = await Self.collectSnapshot(runtimeDir: dir)
            await MainActor.run {
                self.snapshot = next
            }
        }
    }

    func openRuntimeFolder() {
        NSWorkspace.shared.open(runtimeDir)
    }

    func copyMCPURL() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString("http://127.0.0.1:\(snapshot.mcpPort)/mcp", forType: .string)
        statusNote = L("Адрес MCP скопирован: http://127.0.0.1:\(snapshot.mcpPort)/mcp", "MCP URL copied: http://127.0.0.1:\(snapshot.mcpPort)/mcp")
    }

    func toggleCalendarAccess(_ calendarID: String, writable: Bool, enabled: Bool) {
        let readURL = runtimeDir.appendingPathComponent("rich-read-lists.json")
        let writeURL = runtimeDir.appendingPathComponent("write-lists.json")
        var readSet = Set(Self.readStringArray(readURL))
        var writeSet = Set(Self.readStringArray(writeURL))

        if writable {
            if enabled {
                readSet.insert(calendarID)
                writeSet.insert(calendarID)
            } else {
                writeSet.remove(calendarID)
            }
        } else {
            if enabled {
                readSet.insert(calendarID)
            } else {
                readSet.remove(calendarID)
                writeSet.remove(calendarID)
            }
        }

        if Self.writePrivateJSON(Array(readSet).sorted(), to: readURL)
            && Self.writePrivateJSON(Array(writeSet).sorted(), to: writeURL)
        {
            refresh()
        } else {
            statusNote = L("Не удалось сохранить списки допуска", "Failed to save reminder allowlists")
        }
    }

    func toggleFileAlias(_ key: String, enabled: Bool) {
        let homePath = FileManager.default.homeDirectoryForCurrentUser.path
        var current = snapshot.enabledFileAliases
        if enabled {
            current.insert(key)
        } else {
            guard current.count > 1 else {
                statusNote = L("Оставьте хотя бы одну папку включённой", "Keep at least one folder enabled")
                return
            }
            current.remove(key)
        }
        var payload: [String: String] = [:]
        for item in Self.allFileAliases where current.contains(item.key) {
            payload[item.key] = "\(homePath)/\(item.relPath)"
        }
        let target = runtimeDir.appendingPathComponent("file-aliases.json")
        if Self.writePrivateJSON(payload, to: target) {
            snapshot.enabledFileAliases = current
        } else {
            statusNote = L("Не удалось обновить file-aliases.json", "Failed to update file-aliases.json")
        }
    }

    nonisolated private static func readStringArray(_ url: URL) -> [String] {
        guard let data = try? Data(contentsOf: url),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [String]
        else { return [] }
        return arr
    }

    nonisolated private static func writePrivateJSON(_ object: Any, to target: URL) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return false }
        let tmp = target.deletingLastPathComponent().appendingPathComponent(".\(target.lastPathComponent).\(UUID().uuidString).tmp")
        do {
            try data.write(to: tmp, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmp.path)
            _ = try FileManager.default.replaceItemAt(target, withItemAt: tmp)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
            return true
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            return false
        }
    }

    nonisolated private static func loopbackSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:]
        cfg.timeoutIntervalForRequest = 1.5
        cfg.timeoutIntervalForResource = 2.0
        return URLSession(configuration: cfg)
    }

    nonisolated private static func collectSnapshot(runtimeDir: URL) async -> MacGatewaySnapshot {
        let fm = FileManager.default
        var snap = MacGatewaySnapshot()
        var isDir: ObjCBool = false
        snap.runtimeExists = fm.fileExists(atPath: runtimeDir.path, isDirectory: &isDir) && isDir.boolValue
        let appURL = runtimeDir.appendingPathComponent("DotsGateway.app")
        snap.appInstalled = fm.fileExists(atPath: appURL.path)
        snap.helperInstalled = fm.isExecutableFile(atPath: appURL.appendingPathComponent("Contents/Helpers/reminderkit-tree").path)

        snap.readListsCount = readStringArray(runtimeDir.appendingPathComponent("rich-read-lists.json")).count
        snap.writeListsCount = readStringArray(runtimeDir.appendingPathComponent("write-lists.json")).count
        snap.deleteListsCount = readStringArray(runtimeDir.appendingPathComponent("chat-delete-lists.json")).count
        snap.musicEnabled = fm.fileExists(atPath: runtimeDir.appendingPathComponent("mcp-music-token").path)
        snap.diagnosticsEnabled = fm.fileExists(atPath: runtimeDir.appendingPathComponent("mcp-diagnostics-token").path)
        snap.filesEnabled = fm.fileExists(atPath: runtimeDir.appendingPathComponent("mcp-files-token").path)
        snap.companionEnabled = fm.fileExists(atPath: runtimeDir.appendingPathComponent("mcp-companion-token").path)
        snap.tunnelConfigured = fm.fileExists(atPath: runtimeDir.appendingPathComponent("openai-tunnel/profile.yaml").path)

        if let data = try? Data(contentsOf: runtimeDir.appendingPathComponent("file-aliases.json")),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String]
        {
            snap.enabledFileAliases = Set(dict.keys)
        }

        let session = loopbackSession()
        if let url = URL(string: "http://127.0.0.1:\(snap.mcpPort)/health"),
           let (data, resp) = try? await session.data(from: url),
           (resp as? HTTPURLResponse)?.statusCode == 200,
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        {
            if let eng = obj["engine"] as? String { snap.engine = eng }
            if let ver = obj["version"] as? String { snap.version = ver }
            if let tc = obj["toolsCount"] as? Int { snap.toolsCount = tc }
            if let acc = obj["remindersAccess"] as? String { snap.remindersAccess = acc }
            if let calAcc = obj["calendarAccess"] as? String { snap.calendarAccess = calAcc }
            if let calCnt = obj["eventCalendarsCount"] as? Int { snap.eventCalendarsCount = calCnt }
            if let helper = obj["reminderKitHelper"] as? Bool { snap.helperInstalled = helper }
            if let rawCals = obj["calendars"] as? [[String: Any]] {
                snap.calendars = rawCals.compactMap { c in
                    guard let id = c["id"] as? String, let title = c["title"] as? String else { return nil }
                    return GatewayCalendarInfo(
                        id: id,
                        title: title,
                        source: (c["source"] as? String) ?? "",
                        allowsModifications: (c["allowsModifications"] as? Bool) ?? false,
                        readAllowed: (c["readAllowed"] as? Bool) ?? false,
                        writeAllowed: (c["writeAllowed"] as? Bool) ?? false,
                        deleteAllowed: (c["deleteAllowed"] as? Bool) ?? false
                    )
                }
            }
        }

        if let turl = URL(string: "http://127.0.0.1:\(snap.tunnelHealthPort)/healthz"),
           let (tdata, tresp) = try? await session.data(from: turl),
           (tresp as? HTTPURLResponse)?.statusCode == 200,
           String(data: tdata, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) == "live"
        {
            snap.tunnelLive = true
        }

        let pids = launchdPIDs()
        let agentsDir = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents")
        let gwPlist = fm.fileExists(atPath: agentsDir.appendingPathComponent("\(gatewayLabel).plist").path)
        let tunPlist = fm.fileExists(atPath: agentsDir.appendingPathComponent("\(tunnelLabel).plist").path)

        var svcs: [MacGatewayServiceStatus] = [
            MacGatewayServiceStatus(
                id: "gateway",
                label: gatewayLabel,
                title: "DotsGateway (Swift MCP)",
                subtitle: "127.0.0.1:\(snap.mcpPort)/mcp",
                port: snap.mcpPort,
                pid: pids[gatewayLabel],
                plistInstalled: gwPlist,
                portListening: isTCPPortOpen(snap.mcpPort)
            )
        ]
        if snap.tunnelConfigured || tunPlist {
            svcs.append(MacGatewayServiceStatus(
                id: "tunnel",
                label: tunnelLabel,
                title: "OpenAI Tunnel",
                subtitle: snap.tunnelLive ? "live · 127.0.0.1:\(snap.tunnelHealthPort)" : "127.0.0.1:\(snap.tunnelHealthPort)",
                port: snap.tunnelHealthPort,
                pid: pids[tunnelLabel],
                plistInstalled: tunPlist,
                portListening: snap.tunnelLive || isTCPPortOpen(snap.tunnelHealthPort)
            ))
        }
        snap.services = svcs
        return snap
    }

    nonisolated private static func launchdPIDs() -> [String: Int] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        proc.arguments = ["list"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        guard (try? proc.run()) != nil else { return [:] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard let text = String(data: data, encoding: .utf8) else { return [:] }
        var out: [String: Int] = [:]
        for line in text.split(separator: "\n") {
            let cols = line.split(separator: "\t")
            guard cols.count >= 3, let pid = Int(cols[0]) else { continue }
            out[String(cols[2])] = pid
        }
        return out
    }

    nonisolated private static func isTCPPortOpen(_ port: Int) -> Bool {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }
        var tv = timeval(tv_sec: 0, tv_usec: 150_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        return withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
    }

    @discardableResult
    nonisolated private static func runProcess(_ exe: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}

struct MacGatewayTabView: View {
    @ObservedObject var model: ControlCenterModel
    @ObservedObject private var gateway = MacGatewayStore.shared
    @ObservedObject private var calReminder = CalendarReminderMonitor.shared

    private var remindersGranted: Bool {
        gateway.snapshot.remindersAccess == "fullAccess"
    }

    private var calendarGranted: Bool {
        gateway.snapshot.calendarAccess == "fullAccess"
    }

    var body: some View {
        let snap = gateway.snapshot
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                title: LT("Шлюз Mac"),
                subtitle: LT("DotsGateway: нативный Swift MCP-шлюз для Напоминаний, Music, файлов и диагностики"),
                trailing: AnyView(
                    HStack(spacing: 8) {
                        PillButton(title: LT("Обновить"), symbol: "arrow.clockwise", compact: true) {
                            gateway.refresh()
                        }
                        if snap.appInstalled {
                            PillButton(title: LT("Перезапустить всё"), symbol: "bolt.horizontal.circle", active: true, compact: true) {
                                gateway.restartAll()
                            }
                            .disabled(gateway.isBusy)
                        }
                    }
                )
            )

            // Hero card
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill((snap.gatewayRunning ? Color.green : Color.orange).opacity(0.16))
                            .frame(width: 44, height: 44)
                        Image(systemName: snap.gatewayRunning ? "antenna.radiowaves.left.and.right" : "exclamationmark.triangle")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(snap.gatewayRunning ? .green : .orange)
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        Text(snap.appInstalled ? "DotsGateway.app · v\(snap.version)" : L("DotsGateway не установлен", "DotsGateway not installed"))
                            .font(.system(size: 16, weight: .bold))
                        ChipFlowLayout(spacing: 6, lineSpacing: 6) {
                            InfoChip(
                                symbol: "cpu",
                                text: snap.gatewayRunning ? "Swift Native · \(snap.toolsCount) MCP" : L("Остановлен", "Stopped"),
                                tint: snap.gatewayRunning ? .green : .orange
                            )
                            InfoChip(
                                symbol: remindersGranted ? "checkmark.shield.fill" : "exclamationmark.shield",
                                text: remindersGranted ? LT("Напоминания: OK") : LT("Напоминания: нужен доступ"),
                                tint: remindersGranted ? .green : .orange
                            )
                            InfoChip(
                                symbol: calendarGranted ? "calendar.badge.checkmark" : "calendar.badge.exclamationmark",
                                text: calendarGranted ? LT("Календарь: OK") : LT("Календарь: нужен доступ"),
                                tint: calendarGranted ? .green : .orange
                            )
                            if snap.tunnelConfigured {
                                InfoChip(
                                    symbol: "network",
                                    text: snap.tunnelLive ? "Tunnel Live" : "Tunnel",
                                    tint: snap.tunnelLive ? .green : .orange
                                )
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let note = gateway.statusNote {
                    Text(note)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.7)
                    )
            )

            // Services
            SectionCard(title: LT("Службы")) {
                VStack(spacing: 8) {
                    ForEach(snap.services) { svc in
                        HStack(spacing: 10) {
                            Circle()
                                .fill(svc.isRunning ? Color.green : (svc.plistInstalled ? Color.orange : Color.secondary.opacity(0.4)))
                                .frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(svc.title)
                                    .font(.system(size: 13, weight: .semibold))
                                Text(svc.pid.map { "\(svc.subtitle) · PID \($0)" } ?? svc.subtitle)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if svc.plistInstalled {
                                PillButton(title: LT("Рестарт"), symbol: "arrow.clockwise", compact: true) {
                                    gateway.restartService(svc.label)
                                }
                                .disabled(gateway.isBusy)
                            }
                        }
                        if svc.id != snap.services.last?.id {
                            Divider().opacity(0.35)
                        }
                    }

                    Divider().opacity(0.35)
                    ChipFlowLayout(spacing: 8, lineSpacing: 8) {
                        PillButton(
                            title: snap.appInstalled ? LT("Пересобрать шлюз") : LT("Установить шлюз"),
                            symbol: "hammer",
                            active: !snap.appInstalled,
                            compact: true
                        ) {
                            gateway.installOrRebuild()
                        }
                        .disabled(gateway.isBusy)

                        PillButton(title: LT("Копировать MCP URL"), symbol: "doc.on.doc", compact: true) {
                            gateway.copyMCPURL()
                        }

                        if snap.appInstalled {
                            PillButton(title: LT("Удалить шлюз"), symbol: "trash", compact: true) {
                                gateway.uninstall()
                            }
                            .disabled(gateway.isBusy)
                        }
                    }
                }
            }

            // Capabilities
            SectionCard(title: LT("Доступные модули MCP")) {
                VStack(alignment: .leading, spacing: 10) {
                    scopeRow(
                        symbol: "checklist",
                        title: LT("Apple Напоминания"),
                        detail: L(
                            "Чтение: \(snap.readListsCount) · Запись: \(snap.writeListsCount) · Удаление: \(snap.deleteListsCount)\(snap.helperInstalled ? " · Подзадачи" : "")",
                            "Read: \(snap.readListsCount) · Write: \(snap.writeListsCount) · Delete: \(snap.deleteListsCount)\(snap.helperInstalled ? " · Subtasks" : "")"
                        ),
                        active: remindersGranted && snap.readListsCount > 0
                    )
                    Divider().opacity(0.35)
                    scopeRow(
                        symbol: "calendar",
                        title: LT("Apple Календарь"),
                        detail: calendarGranted
                            ? L("Календарей: \(snap.eventCalendarsCount) · чтение, создание, правка событий", "Calendars: \(snap.eventCalendarsCount) · read, create & update events")
                            : LT("Нужен системный доступ macOS к Календарю (кнопка ниже)"),
                        active: calendarGranted
                    )
                    SwitchRow(
                        title: LT("Напоминать за 5 минут до события Календаря"),
                        subtitle: LT("Пикси покажет мягкую карточку перед ближайшей встречей (без повторов)"),
                        isOn: $calReminder.enabled
                    )
                    Divider().opacity(0.35)
                    scopeRow(
                        symbol: "music.note",
                        title: "Apple Music",
                        detail: L("Статус, пауза, плей и следующий трек в открытом Music.app", "Status, play, pause, next track in already-open Music.app"),
                        active: snap.musicEnabled
                    )
                    Divider().opacity(0.35)
                    scopeRow(
                        symbol: "waveform.path.ecg",
                        title: LT("Диагностика Mac"),
                        detail: L("Класс аудиовыхода и агрегированные счётчики событий", "Audio output class and aggregated event counters"),
                        active: snap.diagnosticsEnabled
                    )
                    Divider().opacity(0.35)
                    scopeRow(
                        symbol: "sparkles",
                        title: "Dots Companion MCP",
                        detail: L("Полный набор 18 команд Пикси (карточки, голос, пир-чат, питомцы, полка)", "Full 18-tool Dots Companion set (cards, voice, PetLink, pets, shelf)"),
                        active: snap.companionEnabled
                    )
                }
            }

            // Interactive Reminders lists (when TCC granted)
            if !snap.calendars.isEmpty {
                SectionCard(title: LT("Списки Apple Напоминаний")) {
                    VStack(spacing: 6) {
                        ForEach(snap.calendars) { cal in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(cal.title)
                                        .font(.system(size: 13, weight: .medium))
                                    if !cal.source.isEmpty {
                                        Text(cal.source)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Toggle(LT("Чтение"), isOn: Binding(
                                    get: { cal.readAllowed },
                                    set: { gateway.toggleCalendarAccess(cal.id, writable: false, enabled: $0) }
                                ))
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                                if cal.allowsModifications {
                                    Toggle(LT("Запись"), isOn: Binding(
                                        get: { cal.writeAllowed },
                                        set: { gateway.toggleCalendarAccess(cal.id, writable: true, enabled: $0) }
                                    ))
                                    .toggleStyle(.switch)
                                    .controlSize(.mini)
                                }
                            }
                            if cal.id != snap.calendars.last?.id {
                                Divider().opacity(0.3)
                            }
                        }
                    }
                }
            }

            // Read-only folders
            if snap.filesEnabled {
                SectionCard(title: LT("Папки для чтения")) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(MacGatewayStore.allFileAliases, id: \.key) { item in
                            HStack(spacing: 10) {
                                Text(L(item.ru, item.en))
                                    .font(.system(size: 13, weight: .medium))
                                Text(item.key)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 12)
                                Toggle("", isOn: Binding(
                                    get: { snap.enabledFileAliases.contains(item.key) },
                                    set: { gateway.toggleFileAlias(item.key, enabled: $0) }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                            }
                            if item.key != MacGatewayStore.allFileAliases.last?.key {
                                Divider().opacity(0.3)
                            }
                        }
                    }
                }
            }

            // Permissions & Runtime
            SectionCard(title: LT("Права macOS и рантайм")) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L(
                        "DotsGateway.app работает как отдельный нативный Swift-демон в ~/.config/dots-companion/gateway — обновления Пикси не сбрасывают его разрешения macOS.",
                        "DotsGateway.app runs as a separate native Swift daemon in ~/.config/dots-companion/gateway so updating Dots Companion never resets its macOS permissions."
                    ))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                    ChipFlowLayout(spacing: 8, lineSpacing: 8) {
                        PillButton(title: LT("Доступ к Напоминаниям"), symbol: "checklist", active: !remindersGranted, compact: true) {
                            gateway.requestRemindersAccess()
                        }
                        PillButton(title: LT("Доступ к Календарю"), symbol: "calendar", active: !calendarGranted, compact: true) {
                            gateway.requestCalendarAccess()
                        }
                        PillButton(title: LT("Доступ к Music"), symbol: "music.note", compact: true) {
                            gateway.requestMusicAutomation()
                        }
                        PillButton(title: LT("Открыть папку"), symbol: "folder", compact: true) {
                            gateway.openRuntimeFolder()
                        }
                    }
                }
            }
        }
        .onAppear {
            gateway.refresh()
        }
    }

    private func scopeRow(symbol: String, title: String, detail: String, active: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(active ? Color.accentColor : .secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Circle()
                .fill(active ? Color.green : Color.secondary.opacity(0.35))
                .frame(width: 8, height: 8)
        }
    }
}
