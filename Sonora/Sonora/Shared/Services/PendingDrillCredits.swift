//
//  PendingDrillCredits.swift
//  Sonora
//
//  Lets a drill finish offline. The drill document itself is a plain Firestore write,
//  which lands in the local cache at once and syncs when the phone is back online. The
//  XP and streak updates are transactions, which need the server, so when the phone is
//  offline they're queued here and applied once the network returns.
//

import Foundation
import Network
import OSLog
import FirebaseFirestore

@MainActor
enum PendingDrillCredits {

    /// A drill whose XP/streak/skill-profile update is still owed.
    private struct Item: Codable, Equatable {
        let userId: String
        let drillId: String
        let date: Date
    }

    private static let storageKey = "pendingDrillCredits"
    private static let log = Logger(subsystem: "Sonora", category: "Drills")
    private static let monitor = NWPathMonitor()
    private static var started = false
    /// The flush in progress, if any, so concurrent callers share it.
    private static var flushTask: Task<Void, Never>?

    /// Whether the phone has a usable network path, as of the last update. Assumed
    /// online until the monitor reports, so a slow first update never blocks a save.
    private(set) static var isOnline = true

    // MARK: Lifecycle

    /// Starts watching the network and applies anything queued as soon as it's online.
    /// Call once at launch.
    static func start() {
        guard !started else { return }
        started = true
        monitor.pathUpdateHandler = { path in
            let online = path.status == .satisfied
            Task { @MainActor in
                let cameOnline = online && !isOnline
                isOnline = online
                if online, cameOnline || !items.isEmpty { await flush() }
            }
        }
        monitor.start(queue: DispatchQueue(label: "Sonora.PendingDrillCredits"))
    }

    // MARK: Queue

    static var hasPending: Bool { !items.isEmpty }

    static func add(_ drill: Drill) {
        let item = Item(userId: drill.userId, drillId: drill.id, date: drill.date)
        guard !items.contains(item) else { return }
        items.append(item)
        log.notice("Queued XP/streak for drill \(drill.id, privacy: .public) until the phone is back online")
    }

    /// Applies every queued drill's XP, streak and skill-profile update, oldest first.
    /// Stops at the first connection problem and keeps the rest for next time.
    /// If a flush is already running, waits for that one instead of returning early, so
    /// a caller can count on the queue having been worked through when this returns.
    static func flush() async {
        if let flushTask { return await flushTask.value }
        guard isOnline, !items.isEmpty else { return }
        let task = Task {
            await drain()
            flushTask = nil
        }
        flushTask = task
        await task.value
    }

    /// The flush loop. Re-reads the queue each pass, so a drill queued while it runs
    /// (e.g. one saved behind a slow flush) is applied in the same run, in date order.
    private static func drain() async {
        while isOnline, let item = items.min(by: { $0.date < $1.date }) {
            do {
                try await withDeadline(seconds: 20) { try await credit(item) }
                items.removeAll { $0 == item }
                log.notice("Applied queued XP/streak for drill \(item.drillId, privacy: .public)")
            } catch where isConnectionError(error) {
                return
            } catch {
                // Not a network problem (e.g. the drill doc is gone): drop it rather than retry forever.
                log.error("Dropped queued drill \(item.drillId, privacy: .public): \(error.localizedDescription, privacy: .public)")
                items.removeAll { $0 == item }
            }
        }
    }

    private static func credit(_ item: Item) async throws {
        let db = Firestore.firestore()
        let drill = try await db.collection("Users").document(item.userId)
            .collection("Drills").document(item.drillId)
            .getDocument(as: Drill.self)

        // Idempotent: a marker doc stops the same drill's XP counting twice.
        try await UserProgressService.recordDrillCompletion(drill)

        // Only move the streak forward: if a later drill already reached the server,
        // recording this older one would set lastDrillDate back in time.
        let user = try await db.collection("Users").document(item.userId).getDocument(source: .server)
        let last = (user.get("lastDrillDate") as? Timestamp)?.dateValue()
        if last.map({ $0 < item.date }) ?? true {
            try await StreakService.recordDrill(userId: item.userId, at: item.date)
        }

        try? await SkillProfileService.refresh(for: item.userId, includingDrill: drill)
    }

    private static var items: [Item] {
        get {
            guard let data = UserDefaults.standard.data(forKey: storageKey) else { return [] }
            return (try? JSONDecoder().decode([Item].self, from: data)) ?? []
        }
        set {
            UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: storageKey)
        }
    }

    // MARK: Helpers

    struct DeadlineExceeded: LocalizedError {
        var errorDescription: String? { "The server took too long to respond." }
    }

    /// Runs `operation`, but stops waiting after `seconds`. Unlike a task group this
    /// returns on time even if the operation never does (an offline Firestore await can
    /// hang until the network returns); the operation keeps running in the background.
    static func withDeadline<T>(seconds: Double, _ operation: @escaping () async throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            var finished = false
            func finish(_ result: Result<T, Error>) {
                guard !finished else { return }
                finished = true
                continuation.resume(with: result)
            }
            Task { @MainActor in
                do { finish(.success(try await operation())) } catch { finish(.failure(error)) }
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(seconds))
                finish(.failure(DeadlineExceeded()))
            }
        }
    }

    /// A failure that means "couldn't reach the server" rather than a real error.
    static func isConnectionError(_ error: Error) -> Bool {
        if error is DeadlineExceeded || error is URLError { return true }
        let ns = error as NSError
        guard ns.domain == FirestoreErrorDomain else { return false }
        return ns.code == FirestoreErrorCode.unavailable.rawValue
            || ns.code == FirestoreErrorCode.deadlineExceeded.rawValue
    }
}

extension StreakService {
    /// The streak a drill at `date` gives, worked out from the cached user doc without
    /// the server. Shown when the drill finishes offline; the real update is queued.
    static func offlineEstimate(userId: String, at date: Date) async -> Result {
        let snap = try? await Firestore.firestore().collection("Users").document(userId)
            .getDocument(source: .cache)
        let next = next(
            streak: snap?.get("streak") as? Int ?? 0,
            lastDrillDate: (snap?.get("lastDrillDate") as? Timestamp)?.dateValue(),
            freezes: snap?.get("streakFreezes") as? Int ?? 0,
            now: date
        )
        return Result(streak: next.streak, usedFreeze: next.usedFreeze, alreadyCountedToday: next.alreadyToday)
    }
}
