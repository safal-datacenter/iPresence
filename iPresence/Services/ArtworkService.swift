import Foundation

actor ArtworkService {
    private var itunesCache: [String: URL] = [:]
    private var discordAssetCache: [String: String] = [:]

    private struct ITunesSearchResponse: Decodable {
        let results: [ITunesTrack]
    }

    private struct ITunesTrack: Decodable {
        let trackName: String?
        let artistName: String?
        let collectionName: String?
        let trackTimeMillis: Int?
        let artworkUrl100: String?
    }

    private struct ExternalAssetResponse: Decodable {
        let url: String?
        let external_asset_path: String?
    }

    private static var storefrontCountry: String {
        if let region = Locale.current.region?.identifier, region.count == 2 {
            return region.uppercased()
        }
        return "US"
    }

    /// Resolves high-res album artwork from Apple Music / iTunes:
    /// 1. Exact ID lookup via `playbackStoreID` (100% accurate for Apple Music catalog tracks)
    /// 2. Storefront-aware scored search fallback for local/synced tracks
    func fetchArtworkURL(for track: TrackInfo) async -> URL? {
        let key = track.cacheKey
        if let cached = itunesCache[key] {
            return cached
        }

        // Step 1: Exact lookup using Apple Music's playbackStoreID (no guessing!)
        if !track.playbackStoreID.isEmpty && track.playbackStoreID != "0" {
            let country = Self.storefrontCountry
            var exactMatch = await lookupITunesByID(track.playbackStoreID, country: country)
            if exactMatch == nil && country != "US" {
                exactMatch = await lookupITunesByID(track.playbackStoreID, country: nil)
            }
            if let exact = exactMatch,
               let raw = exact.artworkUrl100,
               let artURL = Self.highResArtworkURL(from: raw) {
                itunesCache[key] = artURL
                let album = exact.collectionName ?? track.album
                await MainActor.run {
                    Logger.shared.success("Artwork", "Exact ID match (\(track.playbackStoreID)): \"\(album)\"")
                }
                return artURL
            }
        }

        // Step 2: Storefront-aware scored search fallback
        let cleanTitle = Self.cleanSearchTerm(track.title)
        let cleanArtist = Self.cleanSearchTerm(track.artist)
        let cleanAlbum = Self.cleanSearchTerm(track.album)

        var queries: [String] = []
        if !track.artist.isEmpty && !track.title.isEmpty {
            queries.append("\(track.artist) \(track.title)")
        }
        if !cleanArtist.isEmpty && !cleanAlbum.isEmpty && !cleanTitle.isEmpty {
            queries.append("\(cleanArtist) \(cleanAlbum) \(cleanTitle)")
        }
        if !cleanArtist.isEmpty && !cleanTitle.isEmpty {
            queries.append("\(cleanArtist) \(cleanTitle)")
        }

        var bestMatch: (track: ITunesTrack, score: Int)?
        let country = Self.storefrontCountry

        for term in queries {
            let candidates = await searchITunes(term: term, country: country, limit: 25)
            guard !candidates.isEmpty else { continue }

            for candidate in candidates {
                guard candidate.artworkUrl100 != nil else { continue }
                let score = Self.score(candidate: candidate, against: track)
                if bestMatch == nil || score > bestMatch!.score {
                    bestMatch = (candidate, score)
                }
            }

            if let bestMatch, bestMatch.score >= 110 {
                break
            }
        }

        // Require a strong match so wrong album covers are never silently displayed
        guard let match = bestMatch,
              match.score >= 70,
              let raw = match.track.artworkUrl100,
              let artURL = Self.highResArtworkURL(from: raw) else {
            let bestScore = bestMatch?.score ?? 0
            await MainActor.run {
                Logger.shared.info("Artwork", "No confident iTunes artwork match for \"\(track.title)\" (best score \(bestScore))")
            }
            return nil
        }

        itunesCache[key] = artURL
        let matchedAlbum = match.track.collectionName ?? "Unknown Album"
        let matchedScore = match.score
        await MainActor.run {
            Logger.shared.info("Artwork", "Matched \"\(matchedAlbum)\" (score \(matchedScore)) for \"\(track.title)\"")
        }
        return artURL
    }

    private func lookupITunesByID(_ storeID: String, country: String?) async -> ITunesTrack? {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")
        var items = [URLQueryItem(name: "id", value: storeID)]
        if let country, !country.isEmpty {
            items.append(URLQueryItem(name: "country", value: country))
        }
        components?.queryItems = items

        guard let url = components?.url else { return nil }

        do {
            var request = URLRequest(url: url, timeoutInterval: 8)
            request.setValue("iPresence-iOS/1.0", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                return nil
            }

            let decoded = try JSONDecoder().decode(ITunesSearchResponse.self, from: data)
            return decoded.results.first
        } catch {
            await MainActor.run {
                Logger.shared.warn("Artwork", "iTunes ID lookup failed: \(error.localizedDescription)")
            }
            return nil
        }
    }

    private func searchITunes(term: String, country: String, limit: Int) async -> [ITunesTrack] {
        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: String(limit))
        ]

        guard let url = components?.url else { return [] }

        do {
            var request = URLRequest(url: url, timeoutInterval: 8)
            request.setValue("iPresence-iOS/1.0", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                return []
            }

            let decoded = try JSONDecoder().decode(ITunesSearchResponse.self, from: data)
            return decoded.results
        } catch {
            await MainActor.run {
                Logger.shared.warn("Artwork", "iTunes search failed: \(error.localizedDescription)")
            }
            return []
        }
    }

    private static func highResArtworkURL(from raw: String) -> URL? {
        let upgraded = raw
            .replacingOccurrences(of: "100x100bb", with: "600x600bb")
            .replacingOccurrences(of: "100x100", with: "600x600")
        return URL(string: upgraded)
    }

    private static func score(candidate: ITunesTrack, against track: TrackInfo) -> Int {
        var total = 0

        let targetTitle = normalize(track.title)
        let targetArtist = normalize(track.artist)
        let targetAlbum = normalize(track.album)

        let candTitle = normalize(candidate.trackName ?? "")
        let candArtist = normalize(candidate.artistName ?? "")
        let candAlbum = normalize(candidate.collectionName ?? "")

        // Exact title match is required for high confidence
        if !targetTitle.isEmpty && !candTitle.isEmpty {
            if candTitle == targetTitle {
                total += 55
            } else if candTitle.contains(targetTitle) || targetTitle.contains(candTitle) {
                total += 25
            } else {
                total -= 30
            }
        }

        // Strict artist match prevents grabbing a different artist's song/single
        if !targetArtist.isEmpty && !candArtist.isEmpty {
            if candArtist == targetArtist {
                total += 45
            } else if candArtist.contains(targetArtist) || targetArtist.contains(candArtist) {
                total += 25
            } else {
                total -= 45
            }
        }

        // Album similarity
        if !targetAlbum.isEmpty && !candAlbum.isEmpty {
            if candAlbum == targetAlbum {
                total += 50
            } else if candAlbum.contains(targetAlbum) || targetAlbum.contains(candAlbum) {
                total += 25
            }
        }

        // Duration similarity
        if track.duration > 0, let millis = candidate.trackTimeMillis, millis > 0 {
            let diff = abs(TimeInterval(millis) / 1000.0 - track.duration)
            if diff <= 1.5 {
                total += 30
            } else if diff <= 3.5 {
                total += 20
            } else if diff <= 8.0 {
                total += 5
            } else if diff > 15.0 {
                total -= 25
            }
        }

        // Penalize mismatched cover/remix/karaoke/live/instrumental/sped-up versions
        let unwantedTags = ["karaoke", "tribute", "cover", "instrumental", "remix", "live", "acoustic", "sped up", "slowed", "nightcore", "lullaby", "8-bit"]
        let rawTarget = "\(track.title) \(track.album) \(track.artist)".lowercased()
        let rawCandidate = "\(candidate.trackName ?? "") \(candidate.collectionName ?? "") \(candidate.artistName ?? "")".lowercased()

        for tag in unwantedTags {
            if rawCandidate.contains(tag) && !rawTarget.contains(tag) {
                total -= 45
            }
        }

        return total
    }

    private static func cleanSearchTerm(_ raw: String) -> String {
        var value = raw
        let patterns = [
            "\\((feat|ft|with)\\.?[^)]*\\)",
            "\\[(feat|ft|with)\\.?[^\\]]*\\]",
            "\\s*-\\s*(single|ep)\\s*$",
            "\\((deluxe|expanded|remastered|special)[^)]*\\)"
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(value.startIndex..., in: value)
                value = regex.stringByReplacingMatches(in: value, options: [], range: range, withTemplate: "")
            }
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalize(_ raw: String) -> String {
        let cleaned = cleanSearchTerm(raw)
            .lowercased()
            .replacingOccurrences(of: "&", with: "and")
        let filtered = cleaned.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) || CharacterSet.whitespaces.contains(scalar) {
                return Character(scalar)
            }
            return " "
        }
        return String(filtered)
            .components(separatedBy: .whitespaces)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Converts a public artwork URL into a Discord `mp:external/...` asset path
    /// via the application's external-assets endpoint so album covers display in RPC.
    func resolveDiscordExternalAsset(
        imageURL: URL,
        applicationID: String,
        token: String
    ) async -> String? {
        let appID = applicationID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !appID.isEmpty, !token.isEmpty else { return nil }

        let cacheKey = "\(appID)|\(imageURL.absoluteString)"
        if let cached = discordAssetCache[cacheKey] {
            return cached
        }

        guard let endpoint = URL(string: "https://discord.com/api/v9/applications/\(appID)/external-assets") else {
            return nil
        }

        do {
            var request = URLRequest(url: endpoint, timeoutInterval: 10)
            request.httpMethod = "POST"
            request.setValue(token, forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(DiscordClientProfile.userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue(DiscordClientProfile.origin, forHTTPHeaderField: "Origin")
            request.setValue(DiscordClientProfile.referer, forHTTPHeaderField: "Referer")
            request.setValue(DiscordClientProfile.systemLocale, forHTTPHeaderField: "X-Discord-Locale")
            if let superProps = DiscordClientProfile.superPropertiesBase64 {
                request.setValue(superProps, forHTTPHeaderField: "X-Super-Properties")
            }
            request.httpBody = try JSONSerialization.data(withJSONObject: ["urls": [imageURL.absoluteString]])

            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                let bodySnippet = String(data: data.prefix(200), encoding: .utf8) ?? ""
                await MainActor.run {
                    Logger.shared.warn("Artwork", "Discord external-assets HTTP \(code): \(bodySnippet)")
                }
                return nil
            }

            let items = try JSONDecoder().decode([ExternalAssetResponse].self, from: data)
            if let path = items.first?.external_asset_path, !path.isEmpty {
                let normalized = path.hasPrefix("mp:") ? path : "mp:\(path)"
                discordAssetCache[cacheKey] = normalized
                await MainActor.run {
                    Logger.shared.info("Artwork", "Resolved Discord external asset: \(normalized)")
                }
                return normalized
            }
            let bodySnippet = String(data: data.prefix(200), encoding: .utf8) ?? ""
            await MainActor.run {
                Logger.shared.warn("Artwork", "Discord external-assets returned no asset path: \(bodySnippet)")
            }
            return nil
        } catch {
            await MainActor.run {
                Logger.shared.warn("Artwork", "External asset resolve failed: \(error.localizedDescription)")
            }
            return nil
        }
    }

    func clearCache() {
        itunesCache.removeAll()
        discordAssetCache.removeAll()
    }
}
