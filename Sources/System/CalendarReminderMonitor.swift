import AppKit
import Foundation
import SwiftUI

struct UpcomingCalendarEvent: Equatable {
    let id: String
    let title: String
    let calendar: String
    let startEpoch: TimeInterval
    let endEpoch: TimeInterval
    let isAllDay: Bool
    let location: String?
}

@MainActor
final class CalendarReminderMonitor: ObservableObject {
    static let shared = CalendarReminderMonitor()
    static let enabledKey = "calendar-5min-reminders-enabled"
    private static let notifiedStorageKey = "calendar-5min-notified-v1"

    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
            syncTimer()
        }
    }

    private weak var delegate: CompanionDelegate?
    private var timer: Timer?
    private var notified: [String: TimeInterval] = [:]
    private var pollInFlight = false

    private static let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private init() {
        let ud = UserDefaults.standard
        self.enabled = ud.object(forKey: Self.enabledKey) == nil ? true : ud.bool(forKey: Self.enabledKey)
        loadNotified()
    }

    func start(delegate: CompanionDelegate) {
        self.delegate = delegate
        syncTimer()
    }

    private func syncTimer() {
        if enabled && delegate != nil {
            guard timer == nil else { return }
            let t = Timer(timeInterval: 45.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    await self?.checkUpcomingEvents()
                }
            }
            t.tolerance = 8.0
            RunLoop.main.add(t, forMode: .default)
            timer = t
            DispatchQueue.main.asyncAfter(deadline: .now() + 6.0) { [weak self] in
                Task { @MainActor [weak self] in
                    await self?.checkUpcomingEvents()
                }
            }
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    private func checkUpcomingEvents() async {
        guard enabled, CompanionModulePrefs.macGatewayEnabled, let delegate, !pollInFlight else { return }
        pollInFlight = true
        defer { pollInFlight = false }

        let events = await MacGatewayToolBridge.shared.fetchUpcomingEvents(withinMinutes: 15)
        guard !events.isEmpty else { return }

        let now = Date().timeIntervalSince1970
        pruneNotified(now: now)

        for ev in events {
            guard !ev.isAllDay else { continue }
            let delta = ev.startEpoch - now
            guard delta > 10 && delta <= 330 else { continue } // within ~5.5 min before start
            let key = "\(ev.id)_\(Int(ev.startEpoch))"
            guard notified[key] == nil else { continue }

            notified[key] = now
            saveNotified()

            let minsLeft = max(1, Int(round(delta / 60.0)))
            let startStr = Self.timeFmt.string(from: Date(timeIntervalSince1970: ev.startEpoch))
            var cardText = L(
                "Через \(minsLeft) мин: \(ev.title) (\(startStr))",
                "In \(minsLeft) min: \(ev.title) (\(startStr))"
            )
            if let loc = ev.location?.trimmingCharacters(in: .whitespacesAndNewlines), !loc.isEmpty {
                cardText += "\n\(loc)"
            }
            if cardText.count > 235 {
                cardText = String(cardText.prefix(234)) + "…"
            }

            if !delegate.isDNDCurrentlyActive() {
                delegate.figure.act(Command(
                    id: UUID(),
                    kind: .card,
                    text: cardText,
                    expiresAt: now + 35,
                    style: .reminder
                ))
                let chime = CardChime.selected()
                if chime != .silent {
                    delegate.playCardChime(chime, volume: 0.35)
                }
            }
            break // Show one gentle reminder card per tick to avoid flooding
        }
    }

    private func loadNotified() {
        guard let data = UserDefaults.standard.data(forKey: Self.notifiedStorageKey),
              let decoded = try? JSONDecoder().decode([String: TimeInterval].self, from: data) else {
            notified = [:]
            return
        }
        notified = decoded
        pruneNotified(now: Date().timeIntervalSince1970)
    }

    private func pruneNotified(now: TimeInterval) {
        let cutoff = now - 86_400
        let filtered = notified.filter { $0.value >= cutoff }
        if filtered.count != notified.count {
            notified = filtered
            saveNotified()
        }
    }

    private func saveNotified() {
        if let data = try? JSONEncoder().encode(notified) {
            UserDefaults.standard.set(data, forKey: Self.notifiedStorageKey)
        }
    }
}
