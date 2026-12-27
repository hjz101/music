import Foundation

public struct PlaybackResolutionAttempt: Equatable, Sendable {
    public let resolverId: String
    public let resolverDisplayName: String?
    public let quality: AudioQuality
    public let errorDescription: String

    public init(
        resolverId: String,
        resolverDisplayName: String? = nil,
        quality: AudioQuality,
        errorDescription: String
    ) {
        self.resolverId = resolverId
        self.resolverDisplayName = resolverDisplayName
        self.quality = quality
        self.errorDescription = errorDescription
    }
}

public enum PlaybackResolutionError: Error, LocalizedError, Sendable {
    case allSourcesFailed([PlaybackResolutionAttempt])

    public var errorDescription: String? {
        switch self {
        case .allSourcesFailed(let attempts):
            if attempts.isEmpty {
                return "没有可用的音源或解析器来播放此曲目"
            }
            let summary = attempts
                .prefix(3)
                .map { "\($0.resolverDisplayName ?? $0.resolverId)(\($0.quality.rawValue)): \($0.errorDescription)" }
                .joined(separator: "; ")
            return "所有可用音源均解析失败：\(summary)"
        }
    }
}

public struct PlaybackResolver: Sendable {
    public var preferExternalResolvers: Bool
    public var healthTracker: ResolverHealthTracker

    public init(
        preferExternalResolvers: Bool = true,
        healthTracker: ResolverHealthTracker = .shared
    ) {
        self.preferExternalResolvers = preferExternalResolvers
        self.healthTracker = healthTracker
    }

    public func resolve(
        track: Track,
        preferredQuality: AudioQuality,
        resolvers: [any MediaURLResolver],
        originProvider: (any MusicSourceProvider)?,
        preferredResolverId: String? = nil
    ) async throws -> ResolvedMediaSource {
        try Task.checkCancellation()
        guard !AppExperienceModesStore.isOffline else { throw URLError(.notConnectedToInternet) }
        var attempts: [PlaybackResolutionAttempt] = []

        let originSourceId = originProvider?.sourceId
        var filteredExternalResolvers = healthTracker.prioritize(resolvers.filter { resolver in
            guard let originSourceId else { return true }
            return resolver.resolverId != originSourceId && !originSourceId.hasPrefix("\(resolver.resolverId)::")
        })
        if let preferredResolverId, !preferredResolverId.isEmpty,
           let idx = filteredExternalResolvers.firstIndex(where: {
               $0.resolverId == preferredResolverId || preferredResolverId.hasPrefix("\($0.resolverId)::")
           }),
           idx > 0 {
            let preferred = filteredExternalResolvers.remove(at: idx)
            filteredExternalResolvers.insert(preferred, at: 0)
        }

        if preferExternalResolvers {
            if let hit = try await tryExternalResolvers(
                track: track,
                preferredQuality: preferredQuality,
                resolvers: filteredExternalResolvers,
                attempts: &attempts
            ) {
                return hit
            }
            if let hit = try await tryOriginProvider(
                track: track,
                preferredQuality: preferredQuality,
                originProvider: originProvider,
                attempts: &attempts
            ) {
                return hit
            }
        } else {
            if let hit = try await tryOriginProvider(
                track: track,
                preferredQuality: preferredQuality,
                originProvider: originProvider,
                attempts: &attempts
            ) {
                return hit
            }
            if let hit = try await tryExternalResolvers(
                track: track,
                preferredQuality: preferredQuality,
                resolvers: filteredExternalResolvers,
                attempts: &attempts
            ) {
                return hit
            }
        }

        throw PlaybackResolutionError.allSourcesFailed(attempts)
    }

    private struct ResolverOutcome: Sendable {
        let priorityIndex: Int
        let source: ResolvedMediaSource?
        let attempts: [PlaybackResolutionAttempt]
    }

    private func tryExternalResolvers(
        track: Track,
        preferredQuality: AudioQuality,
        resolvers: [any MediaURLResolver],
        attempts: inout [PlaybackResolutionAttempt]
    ) async throws -> ResolvedMediaSource? {
        guard let platform = track.platformCode else { return nil }
        let chain = preferredQuality.fallbackChain()

        var eligible: [(index: Int, resolver: any MediaURLResolver, candidates: [AudioQuality])] = []
        for resolver in resolvers {
            guard let supported = resolver.supportedQualitiesByPlatform[platform], !supported.isEmpty else {
                continue
            }
            let supportedSet = Set(supported)
            var candidates = chain.filter { supportedSet.contains($0) }
            if candidates.isEmpty, let highest = supported.max() {
                candidates = [highest]
            }
            eligible.append((eligible.count, resolver, candidates))
        }

        guard !eligible.isEmpty else { return nil }

        // Single resolver fast path
        if eligible.count == 1 {
            let entry = eligible[0]
            let outcome = try await runSingleExternalResolver(
                priorityIndex: 0,
                resolver: entry.resolver,
                platform: platform,
                track: track,
                candidates: entry.candidates
            )
            attempts.append(contentsOf: outcome.attempts)
            return outcome.source
        }

        // Race all eligible external resolvers concurrently while preserving strict priority order:
        // lower priorityIndex always wins if it succeeds, and lower-priority tasks are cancelled once a winner is certain.
        return try await withThrowingTaskGroup(of: ResolverOutcome.self) { group in
            for entry in eligible {
                group.addTask {
                    try await self.runSingleExternalResolver(
                        priorityIndex: entry.index,
                        resolver: entry.resolver,
                        platform: platform,
                        track: track,
                        candidates: entry.candidates
                    )
                }
            }

            var completed: [Int: ResolverOutcome] = [:]
            var nextPriority = 0

            while let outcome = try await group.next() {
                completed[outcome.priorityIndex] = outcome
                while let ready = completed[nextPriority] {
                    attempts.append(contentsOf: ready.attempts)
                    if let hit = ready.source {
                        group.cancelAll()
                        return hit
                    }
                    nextPriority += 1
                }
            }
            return nil
        }
    }

    private func runSingleExternalResolver(
        priorityIndex: Int,
        resolver: any MediaURLResolver,
        platform: PlatformCode,
        track: Track,
        candidates: [AudioQuality]
    ) async throws -> ResolverOutcome {
        var localAttempts: [PlaybackResolutionAttempt] = []
        let startedAt = Date()
        for quality in candidates {
            try Task.checkCancellation()
            do {
                let hit = try await resolver.resolveURL(platform: platform, track: track, quality: quality)
                let latencyMs = Date().timeIntervalSince(startedAt) * 1000.0
                healthTracker.recordSuccess(resolverId: resolver.resolverId, latencyMs: latencyMs)
                return ResolverOutcome(priorityIndex: priorityIndex, source: hit, attempts: localAttempts)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                localAttempts.append(
                    PlaybackResolutionAttempt(
                        resolverId: resolver.resolverId,
                        resolverDisplayName: resolver.displayName,
                        quality: quality,
                        errorDescription: LogRedactor.redact(error.localizedDescription)
                    )
                )
            }
        }
        if !localAttempts.isEmpty {
            healthTracker.recordFailure(resolverId: resolver.resolverId)
        }
        return ResolverOutcome(priorityIndex: priorityIndex, source: nil, attempts: localAttempts)
    }

    private func tryOriginProvider(
        track: Track,
        preferredQuality: AudioQuality,
        originProvider: (any MusicSourceProvider)?,
        attempts: inout [PlaybackResolutionAttempt]
    ) async throws -> ResolvedMediaSource? {
        guard let originProvider, originProvider.capabilities.contains(.resolveMedia) else {
            return nil
        }

        // Deduplicate by musicFreeKey to avoid redundant calls for higher tiers mapping to the same key
        var seenKeys: Set<String> = []
        var candidates: [AudioQuality] = []
        for q in preferredQuality.fallbackChain() {
            if seenKeys.insert(q.musicFreeKey).inserted {
                candidates.append(q)
            }
        }

        for quality in candidates {
            try Task.checkCancellation()
            do {
                return try await originProvider.resolveMedia(track: track, quality: quality)
            } catch is CancellationError {
                throw CancellationError()
            } catch PluginError.unsupportedCapability {
                break
            } catch {
                attempts.append(
                    PlaybackResolutionAttempt(
                        resolverId: originProvider.sourceId,
                        resolverDisplayName: originProvider.displayName,
                        quality: quality,
                        errorDescription: LogRedactor.redact(error.localizedDescription)
                    )
                )
            }
        }
        return nil
    }
}
