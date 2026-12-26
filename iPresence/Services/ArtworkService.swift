import Foundation

actor ArtworkService {
    private var artworkCache: [String: URL] = [:]
    private var albumPageCache: [String: URL] = [:]
    private var animatedArtworkCache: [String: URL] = [:]
    private var animatedNegativeCache: [String: Date] = [:]
    private var negativeCache: [String: Date] = [:]
    private let negativeCacheTTL: TimeInterval = 45.0
    private let animatedNegativeTTL: TimeInterval = 600.0

    private struct ITunesSearchResponse: Decodable {
        let results: [ITunesTrack]
    }

    private struct ITunesTrack: Decodable {
        let trackName: String?
        let artistName: String?
        let collectionName: String?
        let trackTimeMillis: Int?
        let artworkUrl100: String?
        let collectionViewUrl: String?
    }

    private struct DeezerSearchResponse: Decodable {
        let data: [DeezerTrack]
    }

    private struct DeezerTrack: Decodable {
        struct Artist: Decodable {
            let name: String?
        }
        struct Album: Decodable {
            let title: String?
            let cover_xl: String?
            let cover_big: String?
            let cover_medium: String?
        }
        let title: String?
        let duration: Int?
        let artist: Artist?
        let album: Album?
    }

    private struct NormalizedCandidate {
        let title: String
        let artist: String
        let album: String
        let durationSeconds: TimeInterval?
        let artworkURL: URL
        let source: String
    }

    private static var storefrontCountry: String {
        if #available(iOS 16, *) {
            if let region = Locale.current.region?.identifier, region.count == 2 {
                return region.uppercased()
            }
        } else if let region = Locale.current.regionCode, region.count == 2 {
            return region.uppercased()
        }
        return "US"
    }

    /// Resolves accurate, high-res album artwork using a 3-tier verified pipeline:
    /// 1. Exact ID lookup via Apple Music's `playbackStoreID` (local storefront → US → global)
    /// 2. Storefront-aware scored iTunes Search (song + album fallback, US fallback)
    /// 3. Free, no-auth Deezer public API (`cover_xl` 1000×1000) with identical strict scoring
    func fetchArtworkURL(for track: TrackInfo) async -> URL? {
        let key = track.cacheKey
        if let cached = artworkCache[key] {
            return cached
        }
        if let missedAt = negativeCache[key], Date().timeIntervalSince(missedAt) < negativeCacheTTL {
            return nil
        }

        // Tier 1: Exact lookup using Apple Music's playbackStoreID (100% accurate)
        if !track.playbackStoreID.isEmpty && track.playbackStoreID != "0" {
            let country = Self.storefrontCountry
            var exactMatch = await lookupITunesByID(track.playbackStoreID, country: country)
            if exactMatch == nil && country != "US" {
                exactMatch = await lookupITunesByID(track.playbackStoreID, country: "US")
            }
            if exactMatch == nil {
                exactMatch = await lookupITunesByID(track.playbackStoreID, country: nil)
            }
            if let exact = exactMatch,
               let raw = exact.artworkUrl100,
               let artURL = Self.highResITunesURL(from: raw) {
                artworkCache[key] = artURL
                negativeCache.removeValue(forKey: key)
                if let pageStr = exact.collectionViewUrl, let pageURL = URL(string: pageStr) {
                    albumPageCache[key] = pageURL
                }
                let album = exact.collectionName ?? track.album
                await MainActor.run {
                    Logger.shared.success("Artwork", "Exact ID match (\(track.playbackStoreID)): \"\(album)\"")
                }
                return artURL
            }
        }

        // Tier 2: Scored iTunes Search (song entity, then album entity fallback)
        if let itunesMatch = await findBestITunesMatch(for: track) {
            artworkCache[key] = itunesMatch.artworkURL
            negativeCache.removeValue(forKey: key)
            await MainActor.run {
                Logger.shared.info("Artwork", "Matched iTunes \"\(itunesMatch.album)\" (score \(itunesMatch.score)) for \"\(track.title)\"")
            }
            return itunesMatch.artworkURL
        }

        // Tier 3: Free Deezer public API fallback (1000x1000 cover_xl, no key required)
        if let deezerMatch = await findBestDeezerMatch(for: track) {
            artworkCache[key] = deezerMatch.artworkURL
            negativeCache.removeValue(forKey: key)
            await MainActor.run {
                Logger.shared.info("Artwork", "Matched Deezer \"\(deezerMatch.album)\" (score \(deezerMatch.score)) for \"\(track.title)\"")
            }
            return deezerMatch.artworkURL
        }

        negativeCache[key] = Date()
        await MainActor.run {
            Logger.shared.info("Artwork", "No confident artwork match for \"\(track.title)\" across iTunes/Deezer")
        }
        return nil
    }

    // MARK: - Tier 1 & 2: iTunes Lookup & Search

    private func findBestITunesMatch(for track: TrackInfo) async -> (artworkURL: URL, album: String, score: Int)? {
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
            let simplified = "\(cleanArtist) \(cleanTitle)"
            if !queries.contains(simplified) {
                queries.append(simplified)
            }
        }

        let country = Self.storefrontCountry
        let countries: [String] = country == "US" ? ["US"] : [country, "US"]
        var bestMatch: (candidate: NormalizedCandidate, score: Int)?

        for searchCountry in countries {
            for term in queries {
                let results = await searchITunes(term: term, country: searchCountry, entity: "song", limit: 25)
                for item in results {
                    guard let raw = item.artworkUrl100, let artURL = Self.highResITunesURL(from: raw) else { continue }
                    let candidate = NormalizedCandidate(
                        title: item.trackName ?? "",
                        artist: item.artistName ?? "",
                        album: item.collectionName ?? "",
                        durationSeconds: item.trackTimeMillis.map { TimeInterval($0) / 1000.0 },
                        artworkURL: artURL,
                        source: "iTunes"
                    )
                    let score = Self.score(candidate: candidate, against: track)
                    if bestMatch == nil || score > bestMatch!.score {
                        bestMatch = (candidate, score)
                    }
                }
                if let bestMatch, bestMatch.score >= 115 {
                    return (bestMatch.candidate.artworkURL, bestMatch.candidate.album, bestMatch.score)
                }
            }
            if let bestMatch, bestMatch.score >= 85 {
                return (bestMatch.candidate.artworkURL, bestMatch.candidate.album, bestMatch.score)
            }
        }

        // Album-entity fallback for tracks where album art matches strongly
        if !cleanArtist.isEmpty && !cleanAlbum.isEmpty {
            let albumResults = await searchITunes(term: "\(cleanArtist) \(cleanAlbum)", country: country, entity: "album", limit: 15)
            for item in albumResults {
                guard let raw = item.artworkUrl100, let artURL = Self.highResITunesURL(from: raw) else { continue }
                let candidate = NormalizedCandidate(
                    title: track.title,
                    artist: item.artistName ?? "",
                    album: item.collectionName ?? "",
                    durationSeconds: nil,
                    artworkURL: artURL,
                    source: "iTunes Album"
                )
                let albumScore = Self.scoreAlbumOnly(candidate: candidate, against: track)
                if albumScore >= 85 {
                    return (candidate.artworkURL, candidate.album, albumScore)
                }
            }
        }

        if let bestMatch, bestMatch.score >= 70 {
            return (bestMatch.candidate.artworkURL, bestMatch.candidate.album, bestMatch.score)
        }
        return nil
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

    private func searchITunes(term: String, country: String, entity: String, limit: Int) async -> [ITunesTrack] {
        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: entity),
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

    // MARK: - Tier 3: Deezer Public API Fallback

    private func findBestDeezerMatch(for track: TrackInfo) async -> (artworkURL: URL, album: String, score: Int)? {
        let cleanTitle = Self.cleanSearchTerm(track.title)
        let cleanArtist = Self.cleanSearchTerm(track.artist)
        guard !cleanTitle.isEmpty, !cleanArtist.isEmpty else { return nil }

        let strictQuery = "artist:\"\(cleanArtist)\" track:\"\(cleanTitle)\""
        let broadQuery = "\(cleanArtist) \(cleanTitle)"
        var bestMatch: (candidate: NormalizedCandidate, score: Int)?

        for query in [strictQuery, broadQuery] {
            let results = await searchDeezer(query: query, limit: 15)
            for item in results {
                guard let rawURL = item.album?.cover_xl ?? item.album?.cover_big ?? item.album?.cover_medium,
                      let artURL = URL(string: rawURL) else { continue }
                let candidate = NormalizedCandidate(
                    title: item.title ?? "",
                    artist: item.artist?.name ?? "",
                    album: item.album?.title ?? "",
                    durationSeconds: item.duration.map { TimeInterval($0) },
                    artworkURL: artURL,
                    source: "Deezer"
                )
                let score = Self.score(candidate: candidate, against: track)
                if bestMatch == nil || score > bestMatch!.score {
                    bestMatch = (candidate, score)
                }
            }
            if let bestMatch, bestMatch.score >= 100 {
                return (bestMatch.candidate.artworkURL, bestMatch.candidate.album, bestMatch.score)
            }
        }

        if let bestMatch, bestMatch.score >= 70 {
            return (bestMatch.candidate.artworkURL, bestMatch.candidate.album, bestMatch.score)
        }
        return nil
    }

    private func searchDeezer(query: String, limit: Int) async -> [DeezerTrack] {
        var components = URLComponents(string: "https://api.deezer.com/search/track")
        components?.queryItems = [
            URLQueryItem(name: "q", value: query),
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

            let decoded = try JSONDecoder().decode(DeezerSearchResponse.self, from: data)
            return decoded.data
        } catch {
            await MainActor.run {
                Logger.shared.warn("Artwork", "Deezer search failed: \(error.localizedDescription)")
            }
            return []
        }
    }

    // MARK: - Scoring & Normalization

    private static func highResITunesURL(from raw: String) -> URL? {
        let upgraded = raw
            .replacingOccurrences(of: "100x100bb", with: "1000x1000bb")
            .replacingOccurrences(of: "100x100", with: "1000x1000")
        return URL(string: upgraded)
    }

    private static func score(candidate: NormalizedCandidate, against track: TrackInfo) -> Int {
        var total = 0

        let targetTitle = normalize(track.title)
        let targetArtist = normalize(track.artist)
        let targetAlbum = normalize(track.album)

        let candTitle = normalize(candidate.title)
        let candArtist = normalize(candidate.artist)
        let candAlbum = normalize(candidate.album)

        if !targetTitle.isEmpty && !candTitle.isEmpty {
            if candTitle == targetTitle {
                total += 55
            } else if candTitle.contains(targetTitle) || targetTitle.contains(candTitle) {
                total += 25
            } else {
                total -= 35
            }
        }

        if !targetArtist.isEmpty && !candArtist.isEmpty {
            if candArtist == targetArtist {
                total += 45
            } else if candArtist.contains(targetArtist) || targetArtist.contains(candArtist) {
                total += 25
            } else {
                total -= 45
            }
        }

        if !targetAlbum.isEmpty && !candAlbum.isEmpty {
            if candAlbum == targetAlbum {
                total += 50
            } else if candAlbum.contains(targetAlbum) || targetAlbum.contains(candAlbum) {
                total += 25
            }
        }

        if track.duration > 0, let seconds = candidate.durationSeconds, seconds > 0 {
            let diff = abs(seconds - track.duration)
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
        let unwantedTags = ["karaoke", "tribute", "cover", "instrumental", "remix", "live", "acoustic", "sped up", "slowed", "nightcore", "lullaby", "8-bit", "demo"]
        let rawTarget = "\(track.title) \(track.album) \(track.artist)".lowercased()
        let rawCandidate = "\(candidate.title) \(candidate.album) \(candidate.artist)".lowercased()

        for tag in unwantedTags {
            if rawCandidate.contains(tag) && !rawTarget.contains(tag) {
                total -= 45
            }
        }

        return total
    }

    private static func scoreAlbumOnly(candidate: NormalizedCandidate, against track: TrackInfo) -> Int {
        var total = 0
        let targetArtist = normalize(track.artist)
        let targetAlbum = normalize(track.album)
        let candArtist = normalize(candidate.artist)
        let candAlbum = normalize(candidate.album)

        if !targetArtist.isEmpty && !candArtist.isEmpty {
            if candArtist == targetArtist {
                total += 45
            } else if candArtist.contains(targetArtist) || targetArtist.contains(candArtist) {
                total += 20
            } else {
                return -100
            }
        }

        if !targetAlbum.isEmpty && !candAlbum.isEmpty {
            if candAlbum == targetAlbum {
                total += 55
            } else if candAlbum.contains(targetAlbum) || targetAlbum.contains(candAlbum) {
                total += 25
            } else {
                return -100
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
            "\\((deluxe|expanded|remastered|special|explicit|clean|bonus|anniversary)[^)]*\\)",
            "\\[[^\\]]*(deluxe|expanded|remastered|special|explicit|clean|bonus|anniversary)[^\\]]*\\]"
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

    // MARK: - Animated Album Artwork (Apple Music Motion Covers)

    /// Looks up Apple Music's public looping motion cover (HLS .m3u8) for a track.
    /// Returns nil silently when the album only has a static cover.
    func fetchAnimatedArtworkURL(for track: TrackInfo) async -> URL? {
        let key = track.cacheKey
        if let cached = animatedArtworkCache[key] {
            return cached
        }
        if let missedAt = animatedNegativeCache[key], Date().timeIntervalSince(missedAt) < animatedNegativeTTL {
            return nil
        }

        // Resolve the Apple Music album page URL from cache or iTunes lookup/search
        var albumPageURL = albumPageCache[key]
        if albumPageURL == nil && !track.playbackStoreID.isEmpty && track.playbackStoreID != "0" {
            let country = Self.storefrontCountry
            var exactMatch = await lookupITunesByID(track.playbackStoreID, country: country)
            if exactMatch == nil && country != "US" {
                exactMatch = await lookupITunesByID(track.playbackStoreID, country: "US")
            }
            if let exact = exactMatch,
               let pageStr = exact.collectionViewUrl,
               let url = URL(string: pageStr) {
                albumPageURL = url
                albumPageCache[key] = url
            }
        }
        if albumPageURL == nil {
            albumPageURL = await findAppleMusicAlbumPageURL(for: track)
            if let albumPageURL {
                albumPageCache[key] = albumPageURL
            }
        }

        guard let pageURL = albumPageURL,
              let m3u8URL = await scrapeMotionArtworkURL(from: pageURL) else {
            animatedNegativeCache[key] = Date()
            return nil
        }

        animatedArtworkCache[key] = m3u8URL
        animatedNegativeCache.removeValue(forKey: key)
        await MainActor.run {
            Logger.shared.info("Artwork", "Found animated cover for \(track.album.isEmpty ? track.title : track.album)")
        }
        return m3u8URL
    }

    private func findAppleMusicAlbumPageURL(for track: TrackInfo) async -> URL? {
        let query = [track.artist, track.album.isEmpty ? track.title : track.album]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !query.isEmpty,
              let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://itunes.apple.com/search?term=\(encoded)&entity=album&country=\(Self.storefrontCountry)&limit=3") else {
            return nil
        }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
            let decoded = try JSONDecoder().decode(ITunesSearchResponse.self, from: data)
            if let first = decoded.results.first(where: { $0.collectionViewUrl != nil }),
               let pageStr = first.collectionViewUrl {
                return URL(string: pageStr)
            }
        } catch {
            return nil
        }
        return nil
    }

    private func scrapeMotionArtworkURL(from albumPageURL: URL) async -> URL? {
        // Ensure we request the Apple Music web page (music.apple.com)
        var components = URLComponents(url: albumPageURL, resolvingAgainstBaseURL: false)
        if components?.host?.contains("itunes.apple.com") == true {
            components?.host = "music.apple.com"
        }
        components?.queryItems = nil
        guard let musicURL = components?.url else { return nil }

        var request = URLRequest(url: musicURL, timeoutInterval: 8)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 15_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let html = String(data: data, encoding: .utf8) else {
                return nil
            }
            // Prefer 1x1 square editorial motion video stream
            let patterns = [
                #"https://mvod\.itunes\.apple\.com/[^"'\s<>]+?\.m3u8"#,
                #"https://[a-z0-9.-]*apple\.com/[^"'\s<>]+?motionSquareVideo[^"'\s<>]*?\.m3u8"#
            ]
            for pattern in patterns {
                if let range = html.range(of: pattern, options: .regularExpression) {
                    let rawMatch = String(html[range]).replacingOccurrences(of: "\\/", with: "/")
                    if let videoURL = URL(string: rawMatch) {
                        return videoURL
                    }
                }
            }
        } catch {
            return nil
        }
        return nil
    }

    func clearCache() {
        artworkCache.removeAll()
        albumPageCache.removeAll()
        animatedArtworkCache.removeAll()
        animatedNegativeCache.removeAll()
        negativeCache.removeAll()
    }
}
