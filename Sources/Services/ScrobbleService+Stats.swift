import Foundation

// Charts, the artist map and artist affinity.
@MainActor
extension ScrobbleService {
    func refreshListenBrainzStats(range: ListenBrainzStatsRange? = nil) async {
        let range = range ?? selectedStatsRange
        selectedStatsRange = range
        let requestID = UUID()
        statsRequestID = requestID
        refreshListenBrainzState()
        guard listenBrainzEnabled, let username = listenBrainzUsername?.nilIfBlank else {
            listenBrainzStats = nil
            listenBrainzStatsStatus = AppLocalization.string("Connect ListenBrainz to load charts")
            return
        }
        let previousStatus = listenBrainzStatsStatus
        listenBrainzStatsStatus = AppLocalization.localizedStringWithFormat(
            AppLocalization.string("Loading %@ charts..."),
            range.title.lowercased()
        )
        do {
            let stats = try await listenBrainz.fetchStatsSnapshot(
                username: username,
                range: range,
                count: 30
            )
            guard statsRequestID == requestID else { return }
            listenBrainzStats = stats
            listenBrainzStatsStatus = AppLocalization.localizedStringWithFormat(
                AppLocalization.string("Loaded %@ charts"),
                range.title.lowercased()
            )
        } catch {
            guard statsRequestID == requestID else { return }
            guard !isCancellation(error) else {
                listenBrainzStatsStatus = previousStatus
                return
            }
            handleListenBrainz(error: error)
            listenBrainzStatsStatus = AppLocalization.string("Failed to load ListenBrainz charts")
        }
    }

    func refreshListenBrainzArtistMap(range: ListenBrainzStatsRange? = nil) async {
        // The charts load one after another, starting with the stats. If another
        // range was chosen in the meantime, the rest of the old round is void.
        guard range == nil || range == selectedStatsRange else { return }
        let range = selectedStatsRange
        let requestID = UUID()
        artistMapRequestID = requestID
        refreshListenBrainzState()
        guard listenBrainzEnabled, let username = listenBrainzUsername?.nilIfBlank else {
            listenBrainzArtistMap = []
            listenBrainzArtistMapStatus = AppLocalization.string("Connect ListenBrainz to load artist origins")
            return
        }

        let previousStatus = listenBrainzArtistMapStatus
        listenBrainzArtistMapStatus = AppLocalization.string("Loading artist origins...")
        do {
            let artistMap = try await listenBrainz.fetchArtistMap(username: username, range: range)
            guard artistMapRequestID == requestID else { return }
            listenBrainzArtistMap = artistMap
            listenBrainzArtistMapStatus = listenBrainzArtistMap.isEmpty
                ? AppLocalization.string("No artist origin data available")
                : AppLocalization.string("Loaded \(listenBrainzArtistMap.count) countries")
        } catch {
            guard artistMapRequestID == requestID else { return }
            guard !isCancellation(error) else {
                listenBrainzArtistMapStatus = previousStatus
                return
            }
            handleListenBrainz(error: error)
            listenBrainzArtistMapStatus = AppLocalization.string("Failed to load artist origins")
        }
    }

    func refreshListenBrainzArtistAffinity(range: ListenBrainzStatsRange? = nil) async {
        // The charts load one after another, starting with the stats. If another
        // range was chosen in the meantime, the rest of the old round is void.
        guard range == nil || range == selectedStatsRange else { return }
        let range = selectedStatsRange
        let requestID = UUID()
        artistAffinityRequestID = requestID
        refreshListenBrainzState()
        guard listenBrainzEnabled, let username = listenBrainzUsername?.nilIfBlank else {
            listenBrainzArtistAffinityGraph = nil
            listenBrainzArtistAffinityStatus = AppLocalization.string("Connect ListenBrainz to load artist affinity")
            return
        }

        let previousStatus = listenBrainzArtistAffinityStatus
        listenBrainzArtistAffinityStatus = AppLocalization.string("Loading artist affinity...")
        do {
            let topArtists: [ListenBrainzArtistStat]
            if let snapshot = listenBrainzStats, snapshot.range == range, !snapshot.topArtists.isEmpty {
                topArtists = snapshot.topArtists
            } else {
                topArtists = try await listenBrainz.fetchTopArtists(username: username, range: range, count: 6)
                guard artistAffinityRequestID == requestID else { return }
            }

            let seeds = Array(topArtists.filter { ($0.mbid?.isEmpty == false) }.prefix(4))
            guard !seeds.isEmpty else {
                listenBrainzArtistAffinityGraph = nil
                listenBrainzArtistAffinityStatus = AppLocalization.string("Top artists need MusicBrainz IDs before we can draw affinity")
                return
            }

            var neighborLists: [(seed: ListenBrainzArtistStat, neighbors: [ListenBrainzSimilarArtist])] = []
            for seed in seeds {
                let neighbors = try await listenBrainz.fetchSimilarArtists(
                    seedArtistMBID: seed.mbid ?? "",
                    mode: .easy,
                    maxSimilarArtists: 8,
                    maxRecordingsPerArtist: 3
                )
                guard artistAffinityRequestID == requestID else { return }
                neighborLists.append((seed, neighbors))
            }

            var nodeStrengths: [String: Int] = [:]
            var nodeNames: [String: String] = [:]
            var seedIDs = Set<String>()
            var connectionCounts: [String: Int] = [:]
            var edges: [ArtistAffinityEdge] = []

            for seed in seeds {
                guard let seedID = seed.mbid else { continue }
                seedIDs.insert(seedID)
                nodeNames[seedID] = seed.name
                nodeStrengths[seedID] = max(nodeStrengths[seedID] ?? 0, seed.listenCount)
            }

            for result in neighborLists {
                guard let seedID = result.seed.mbid else { continue }
                for neighbor in result.neighbors where !neighbor.isSeedArtist {
                    nodeNames[neighbor.artistMbid] = neighbor.name
                    nodeStrengths[neighbor.artistMbid] = max(nodeStrengths[neighbor.artistMbid] ?? 0, neighbor.totalListenCount)
                    connectionCounts[neighbor.artistMbid, default: 0] += 1
                    edges.append(
                        ArtistAffinityEdge(
                            id: "\(seedID)->\(neighbor.artistMbid)",
                            from: seedID,
                            to: neighbor.artistMbid,
                            weight: neighbor.totalListenCount
                        )
                    )
                }
            }

            let allowedNeighborIDs = Set(
                nodeStrengths
                    .filter { !seedIDs.contains($0.key) }
                    .sorted { lhs, rhs in
                        if lhs.value == rhs.value {
                            return (nodeNames[lhs.key] ?? lhs.key) < (nodeNames[rhs.key] ?? rhs.key)
                        }
                        return lhs.value > rhs.value
                    }
                    .prefix(16)
                    .map(\.key)
            )

            let allowedNodeIDs = seedIDs.union(allowedNeighborIDs)
            let filteredEdges = edges.filter { allowedNodeIDs.contains($0.from) && allowedNodeIDs.contains($0.to) }
            let nodes = allowedNodeIDs.compactMap { id -> ArtistAffinityNode? in
                guard let displayName = nodeNames[id] else { return nil }
                return ArtistAffinityNode(
                    id: id,
                    displayName: displayName,
                    strength: nodeStrengths[id] ?? 0,
                    isSeed: seedIDs.contains(id),
                    connectionCount: connectionCounts[id, default: 0]
                )
            }
            .sorted { lhs, rhs in
                if lhs.isSeed != rhs.isSeed {
                    return lhs.isSeed && !rhs.isSeed
                }
                if lhs.strength == rhs.strength {
                    return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
                }
                return lhs.strength > rhs.strength
            }

            listenBrainzArtistAffinityGraph = ArtistAffinityGraphSnapshot(
                range: range,
                nodes: nodes,
                edges: filteredEdges,
                generatedAt: .now
            )
            listenBrainzArtistAffinityStatus = filteredEdges.isEmpty
                ? AppLocalization.string("No artist affinity edges available yet")
                : AppLocalization.string("Loaded \(filteredEdges.count) affinity connections")
        } catch {
            guard artistAffinityRequestID == requestID else { return }
            guard !isCancellation(error) else {
                listenBrainzArtistAffinityStatus = previousStatus
                return
            }
            handleListenBrainz(error: error)
            listenBrainzArtistAffinityGraph = nil
            listenBrainzArtistAffinityStatus = AppLocalization.string("Failed to load artist affinity")
        }
    }
}
