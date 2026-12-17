import Foundation

public struct ResolverHealthSnapshot: Equatable, Sendable {
    public let resolverId: String
    public let successCount: Int
    public let failureCount: Int
    public let consecutiveFailures: Int
    public let averageLatencyMs: Double
    public let cooldownUntil: Date?

    public var totalAttempts: Int { successCount + failureCount }

    public var successRate: Double {
        guard totalAttempts > 0 else { return 1.0 }
        return Double(successCount) / Double(totalAttempts)
    }

    public func isCoolingDown(at now: Date = Date()) -> Bool {
        guard let cooldownUntil else { return false }
        return now < cooldownUntil
    }
}

/// Tracks resolver latency and failure streaks, temporarily demoting repeatedly failing resolvers
/// (circuit-breaker cooldown) so broken sources don't stall track startup.
public final class ResolverHealthTracker: @unchecked Sendable {
    public static let shared = ResolverHealthTracker()

    private struct MutableStats {
        var successCount: Int = 0
        var failureCount: Int = 0
        var consecutiveFailures: Int = 0
        var averageLatencyMs: Double = 0
        var cooldownUntil: Date?
    }

    private let lock = NSLock()
    private var statsById: [String: MutableStats] = [:]
    private let failureThreshold: Int
    private let cooldownDuration: TimeInterval

    public init(failureThreshold: Int = 3, cooldownDuration: TimeInterval = 180.0) {
        self.failureThreshold = max(1, failureThreshold)
        self.cooldownDuration = max(1.0, cooldownDuration)
    }

    public func recordSuccess(resolverId: String, latencyMs: Double) {
        let clampedLatency = max(0, latencyMs.isFinite ? latencyMs : 0)
        lock.lock()
        defer { lock.unlock() }
        var entry = statsById[resolverId] ?? MutableStats()
        entry.successCount += 1
        entry.consecutiveFailures = 0
        entry.cooldownUntil = nil
        if entry.averageLatencyMs <= 0 {
            entry.averageLatencyMs = clampedLatency
        } else {
            entry.averageLatencyMs = entry.averageLatencyMs * 0.7 + clampedLatency * 0.3
        }
        statsById[resolverId] = entry
    }

    public func recordFailure(resolverId: String, now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        var entry = statsById[resolverId] ?? MutableStats()
        entry.failureCount += 1
        entry.consecutiveFailures += 1
        if entry.consecutiveFailures >= failureThreshold {
            entry.cooldownUntil = now.addingTimeInterval(cooldownDuration)
        }
        statsById[resolverId] = entry
    }

    public func isCoolingDown(resolverId: String, now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let until = statsById[resolverId]?.cooldownUntil else { return false }
        return now < until
    }

    public func snapshot(for resolverId: String) -> ResolverHealthSnapshot {
        lock.lock()
        defer { lock.unlock() }
        let entry = statsById[resolverId] ?? MutableStats()
        return ResolverHealthSnapshot(
            resolverId: resolverId,
            successCount: entry.successCount,
            failureCount: entry.failureCount,
            consecutiveFailures: entry.consecutiveFailures,
            averageLatencyMs: entry.averageLatencyMs,
            cooldownUntil: entry.cooldownUntil
        )
    }

    public func allSnapshots() -> [ResolverHealthSnapshot] {
        lock.lock()
        defer { lock.unlock() }
        return statsById.map { id, entry in
            ResolverHealthSnapshot(
                resolverId: id,
                successCount: entry.successCount,
                failureCount: entry.failureCount,
                consecutiveFailures: entry.consecutiveFailures,
                averageLatencyMs: entry.averageLatencyMs,
                cooldownUntil: entry.cooldownUntil
            )
        }
    }

    /// Preserves user-defined priority order for healthy resolvers while demoting
    /// cooling-down resolvers to the back as last-resort fallbacks.
    public func prioritize(_ resolvers: [any MediaURLResolver], now: Date = Date()) -> [any MediaURLResolver] {
        guard resolvers.count > 1 else { return resolvers }
        lock.lock()
        let coolingIds: Set<String> = Set(statsById.compactMap { id, entry in
            if let until = entry.cooldownUntil, now < until {
                return id
            }
            return nil
        })
        lock.unlock()

        guard !coolingIds.isEmpty else { return resolvers }
        var healthy: [any MediaURLResolver] = []
        var demoted: [any MediaURLResolver] = []
        healthy.reserveCapacity(resolvers.count)
        for resolver in resolvers {
            if coolingIds.contains(resolver.resolverId) {
                demoted.append(resolver)
            } else {
                healthy.append(resolver)
            }
        }
        return healthy + demoted
    }

    public func reset(resolverId: String) {
        lock.lock()
        defer { lock.unlock() }
        statsById.removeValue(forKey: resolverId)
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        statsById.removeAll()
    }
}
