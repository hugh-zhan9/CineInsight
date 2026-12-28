import Foundation

/// Signature identifying a libmpv subtitle track across replays even if container track IDs shift.
public struct MPVTrackSignature: Codable, Hashable, Sendable {
    public let trackID: Int
    public let lang: String
    public let title: String
    public let codec: String
    public let isExternal: Bool
    public let isForced: Bool

    public init(
        trackID: Int,
        lang: String = "",
        title: String = "",
        codec: String = "",
        isExternal: Bool = false,
        isForced: Bool = false
    ) {
        self.trackID = trackID
        self.lang = lang
        self.title = title
        self.codec = codec
        self.isExternal = isExternal
        self.isForced = isForced
    }

    public init(track: MPVTrack) {
        self.init(
            trackID: track.id,
            lang: track.lang,
            title: track.title,
            codec: track.codec,
            isExternal: track.isExternal,
            isForced: track.isForced
        )
    }

    enum CodingKeys: String, CodingKey {
        case trackID
        case lang
        case title
        case codec
        case isExternal
        case isForced
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trackID = try c.decode(Int.self, forKey: .trackID)
        lang = try c.decodeIfPresent(String.self, forKey: .lang) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        codec = try c.decodeIfPresent(String.self, forKey: .codec) ?? ""
        isExternal = try c.decodeIfPresent(Bool.self, forKey: .isExternal) ?? false
        isForced = try c.decodeIfPresent(Bool.self, forKey: .isForced) ?? false
    }
}

/// Exact subtitle choice saved per video.
public enum SavedSubtitleSelection: Codable, Equatable, Sendable {
    case off
    case externalOverlay
    case mpvTrack(MPVTrackSignature)
}

/// Cross-video fallback preference inferred from the user's explicit subtitle picks.
public struct GlobalSubtitlePreference: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, Sendable {
        case off
        case externalOverlay
        case language
    }

    public let mode: Mode
    public let languageFamily: String?
    public let chineseScript: String?
    public let preferForced: Bool
    public let titleHint: String

    public init(
        mode: Mode,
        languageFamily: String? = nil,
        chineseScript: String? = nil,
        preferForced: Bool = false,
        titleHint: String = ""
    ) {
        self.mode = mode
        self.languageFamily = languageFamily
        self.chineseScript = chineseScript
        self.preferForced = preferForced
        self.titleHint = titleHint
    }
}

/// Resolved action to apply once a video's subtitle tracks are available.
public enum ResolvedSubtitleAction: Equatable, Sendable {
    case off
    case externalOverlay
    case mpvTrack(Int)
    case keepCurrent
}

/// Normalized language & script descriptor extracted from ISO codes and track titles.
public struct SubtitleLanguageDescriptor: Equatable, Sendable {
    public let family: String?
    public let chineseScript: String? // "hans" | "hant" | nil
    public let isForced: Bool

    public static func parse(lang: String, title: String = "", isForced: Bool = false) -> SubtitleLanguageDescriptor {
        let normLang = lang
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "-")
        let normTitle = title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        let family = detectFamily(normLang: normLang, normTitle: normTitle)
        let script = (family == "zh") ? detectChineseScript(normLang: normLang, normTitle: normTitle) : nil
        let forced = isForced || isForcedTrack(normLang: normLang, normTitle: normTitle)
        return SubtitleLanguageDescriptor(family: family, chineseScript: script, isForced: forced)
    }

    private static func detectFamily(normLang: String, normTitle: String) -> String? {
        if !normLang.isEmpty && normLang != "und" && normLang != "unknown" {
            if normLang == "zh" || normLang.hasPrefix("zh-") || normLang == "chi" || normLang == "zho"
                || normLang == "chs" || normLang == "cht" || normLang == "cmn" || normLang == "yue" {
                return "zh"
            }
            if normLang == "en" || normLang.hasPrefix("en-") || normLang == "eng" {
                return "en"
            }
            if normLang == "ja" || normLang.hasPrefix("ja-") || normLang == "jpn" {
                return "ja"
            }
            if normLang == "ko" || normLang.hasPrefix("ko-") || normLang == "kor" {
                return "ko"
            }
            if normLang == "fr" || normLang.hasPrefix("fr-") || normLang == "fra" || normLang == "fre" {
                return "fr"
            }
            if normLang == "de" || normLang.hasPrefix("de-") || normLang == "deu" || normLang == "ger" {
                return "de"
            }
            if normLang == "es" || normLang.hasPrefix("es-") || normLang == "spa" {
                return "es"
            }
            if normLang == "pt" || normLang.hasPrefix("pt-") || normLang == "por" {
                return "pt"
            }
            if normLang == "ru" || normLang.hasPrefix("ru-") || normLang == "rus" {
                return "ru"
            }
            if normLang == "it" || normLang.hasPrefix("it-") || normLang == "ita" {
                return "it"
            }
            if normLang == "ar" || normLang.hasPrefix("ar-") || normLang == "ara" {
                return "ar"
            }
            if normLang == "th" || normLang.hasPrefix("th-") || normLang == "tha" {
                return "th"
            }
            if normLang == "vi" || normLang.hasPrefix("vi-") || normLang == "vie" {
                return "vi"
            }
            return normLang.split(separator: "-").first.map(String.init) ?? normLang
        }

        if normTitle.contains("中文") || normTitle.contains("简体") || normTitle.contains("简中")
            || normTitle.contains("繁体") || normTitle.contains("繁體") || normTitle.contains("繁中")
            || normTitle.contains("国语") || normTitle.contains("汉语") || normTitle.contains("双语")
            || normTitle.contains("chinese") || normTitle.contains("mandarin") || normTitle.contains("cantonese")
            || containsToken(normTitle, "chs") || containsToken(normTitle, "cht")
            || containsToken(normTitle, "sc") || containsToken(normTitle, "tc") {
            return "zh"
        }
        if normTitle.contains("english") || normTitle.contains("英文") || normTitle.contains("英语") {
            return "en"
        }
        if normTitle.contains("japanese") || normTitle.contains("日本語") || normTitle.contains("日语") || normTitle.contains("日文") {
            return "ja"
        }
        if normTitle.contains("korean") || normTitle.contains("한국어") || normTitle.contains("韩语") || normTitle.contains("韩文") {
            return "ko"
        }
        return nil
    }

    private static func detectChineseScript(normLang: String, normTitle: String) -> String? {
        let isHantLang = normLang == "cht" || normLang == "yue"
            || normLang.hasPrefix("zh-hant") || normLang.hasPrefix("zh-tw")
            || normLang.hasPrefix("zh-hk") || normLang.hasPrefix("zh-mo")
        let isHansLang = normLang == "chs"
            || normLang.hasPrefix("zh-hans") || normLang.hasPrefix("zh-cn")
            || normLang.hasPrefix("zh-sg")

        if isHantLang { return "hant" }
        if isHansLang { return "hans" }

        let isHantTitle = normTitle.contains("traditional") || normTitle.contains("繁体")
            || normTitle.contains("繁體") || normTitle.contains("繁中") || normTitle.contains("繁英")
            || normTitle.contains("big5") || normTitle.contains("zh-tw") || normTitle.contains("zh-hk")
            || normTitle.contains("zh-hant") || normTitle.contains("cantonese")
            || normTitle.contains("台湾") || normTitle.contains("台灣") || normTitle.contains("香港")
            || containsToken(normTitle, "cht") || containsToken(normTitle, "tc")

        let isHansTitle = normTitle.contains("simplified") || normTitle.contains("简体")
            || normTitle.contains("简中") || normTitle.contains("简英") || normTitle.contains("zh-cn")
            || normTitle.contains("zh-hans") || normTitle.contains("gbk")
            || containsToken(normTitle, "chs") || containsToken(normTitle, "sc") || containsToken(normTitle, "gb")

        if isHansTitle && !isHantTitle { return "hans" }
        if isHantTitle && !isHansTitle { return "hant" }
        return nil
    }

    private static func isForcedTrack(normLang: String, normTitle: String) -> Bool {
        normTitle.contains("forced") || normTitle.contains("强制") || normLang.contains("forced")
    }

    private static func containsToken(_ haystack: String, _ token: String) -> Bool {
        let parts = haystack.split { !$0.isLetter && !$0.isNumber }
        return parts.contains { $0 == token }
    }
}

/// Persists per-video subtitle track choices (scoped by Mac ID) and cross-video preferred language/state.
public final class SubtitlePreferenceStore: @unchecked Sendable {
    public static let shared = SubtitlePreferenceStore()

    private struct StoredVideoRecord: Codable {
        let selection: SavedSubtitleSelection
        let updatedAt: TimeInterval
    }

    private static let perVideoKeyPrefix = "com.cineinsight.ios.subtitleSelection.v1."
    private static let globalPreferenceKey = "com.cineinsight.ios.subtitleGlobalPreference.v1"
    private static let maxRecordsPerMac = 500

    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let lock = NSLock()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private static func perVideoKey(for macID: String) -> String {
        let normalized = macID.trimmingCharacters(in: .whitespacesAndNewlines)
        return perVideoKeyPrefix + (normalized.isEmpty ? "default" : normalized)
    }

    public func savedSelection(macID: String, videoID: Int) -> SavedSubtitleSelection? {
        guard videoID > 0 else { return nil }
        return lock.withLock {
            let map = loadVideoMapLocked(macID: macID)
            return map[String(videoID)]?.selection
        }
    }

    public func globalPreference() -> GlobalSubtitlePreference? {
        lock.withLock {
            guard let data = defaults.data(forKey: Self.globalPreferenceKey) else { return nil }
            return try? decoder.decode(GlobalSubtitlePreference.self, from: data)
        }
    }

    public func saveSelection(
        _ selection: SavedSubtitleSelection,
        macID: String,
        videoID: Int,
        externalLanguage: String = "",
        now: Date = Date()
    ) {
        lock.withLock {
            if videoID > 0 {
                var map = loadVideoMapLocked(macID: macID)
                map[String(videoID)] = StoredVideoRecord(selection: selection, updatedAt: now.timeIntervalSince1970)
                if map.count > Self.maxRecordsPerMac {
                    let trimmed = map.sorted { $0.value.updatedAt > $1.value.updatedAt }.prefix(Self.maxRecordsPerMac)
                    map = Dictionary(uniqueKeysWithValues: trimmed.map { ($0.key, $0.value) })
                }
                if let encoded = try? encoder.encode(map) {
                    defaults.set(encoded, forKey: Self.perVideoKey(for: macID))
                }
            }

            let nextGlobal = deriveGlobalPreference(from: selection, externalLanguage: externalLanguage)
            if let encoded = try? encoder.encode(nextGlobal) {
                defaults.set(encoded, forKey: Self.globalPreferenceKey)
            }
        }
    }

    public func clearSelections(forMacID macID: String) {
        guard !macID.isEmpty else { return }
        lock.withLock {
            defaults.removeObject(forKey: Self.perVideoKey(for: macID))
        }
    }

    /// Resolves which subtitle track/overlay to activate for a newly loaded video.
    public func resolveSelection(
        macID: String,
        videoID: Int,
        availableTracks: [MPVTrack],
        hasExternalCues: Bool,
        externalCueLanguage: String = ""
    ) -> ResolvedSubtitleAction {
        let perVideo = savedSelection(macID: macID, videoID: videoID)
        let global = globalPreference()
        return Self.resolve(
            perVideo: perVideo,
            global: global,
            availableTracks: availableTracks,
            hasExternalCues: hasExternalCues,
            externalCueLanguage: externalCueLanguage
        )
    }

    public static func resolve(
        perVideo: SavedSubtitleSelection?,
        global: GlobalSubtitlePreference?,
        availableTracks: [MPVTrack],
        hasExternalCues: Bool,
        externalCueLanguage: String = ""
    ) -> ResolvedSubtitleAction {
        // 1. Exact per-video saved choice takes highest priority.
        if let perVideo {
            switch perVideo {
            case .off:
                return .off
            case .externalOverlay:
                if hasExternalCues {
                    return .externalOverlay
                }
                if let extTrack = availableTracks.first(where: { $0.isExternal }) {
                    return .mpvTrack(extTrack.id)
                }
            case .mpvTrack(let sig):
                if let matched = matchSavedTrack(sig, in: availableTracks) {
                    return .mpvTrack(matched.id)
                }
            }
        }

        // 2. Cross-video preferred language / state fallback.
        if let global {
            switch global.mode {
            case .off:
                return .off
            case .externalOverlay:
                if hasExternalCues {
                    return .externalOverlay
                }
                if let family = global.languageFamily,
                   let matched = bestTrackMatching(
                       family: family,
                       chineseScript: global.chineseScript,
                       preferForced: global.preferForced,
                       titleHint: global.titleHint,
                       in: availableTracks
                   ) {
                    return .mpvTrack(matched.id)
                }
                return .keepCurrent
            case .language:
                if let family = global.languageFamily {
                    if hasExternalCues {
                        let extDesc = SubtitleLanguageDescriptor.parse(lang: externalCueLanguage)
                        if extDesc.family == family {
                            return .externalOverlay
                        }
                    }
                    if let matched = bestTrackMatching(
                        family: family,
                        chineseScript: global.chineseScript,
                        preferForced: global.preferForced,
                        titleHint: global.titleHint,
                        in: availableTracks
                    ) {
                        return .mpvTrack(matched.id)
                    }
                }
                if hasExternalCues {
                    return .externalOverlay
                }
                return .keepCurrent
            }
        }

        // 3. First-time default behavior: prefer external sidecar bilingual cues when available.
        if hasExternalCues {
            return .externalOverlay
        }
        return .keepCurrent
    }

    private func deriveGlobalPreference(
        from selection: SavedSubtitleSelection,
        externalLanguage: String
    ) -> GlobalSubtitlePreference {
        switch selection {
        case .off:
            return GlobalSubtitlePreference(mode: .off)
        case .externalOverlay:
            let desc = SubtitleLanguageDescriptor.parse(lang: externalLanguage)
            return GlobalSubtitlePreference(
                mode: .externalOverlay,
                languageFamily: desc.family,
                chineseScript: desc.chineseScript,
                preferForced: false,
                titleHint: ""
            )
        case .mpvTrack(let sig):
            let desc = SubtitleLanguageDescriptor.parse(lang: sig.lang, title: sig.title, isForced: sig.isForced)
            return GlobalSubtitlePreference(
                mode: .language,
                languageFamily: desc.family,
                chineseScript: desc.chineseScript,
                preferForced: desc.isForced,
                titleHint: sig.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            )
        }
    }

    private static func matchSavedTrack(_ sig: MPVTrackSignature, in tracks: [MPVTrack]) -> MPVTrack? {
        guard !tracks.isEmpty else { return nil }

        // 1) Same ID and compatible metadata.
        if let byID = tracks.first(where: { $0.id == sig.trackID }) {
            let langMatches = sig.lang.isEmpty || byID.lang.isEmpty
                || byID.lang.caseInsensitiveCompare(sig.lang) == .orderedSame
            let titleMatches = sig.title.isEmpty || byID.title.isEmpty
                || byID.title.caseInsensitiveCompare(sig.title) == .orderedSame
            let forcedMatches = sig.isForced == byID.isForced
            if byID.isExternal == sig.isExternal && langMatches && titleMatches && forcedMatches {
                return byID
            }
        }

        // 2) Exact metadata match even if track ID shifted.
        if !sig.lang.isEmpty || !sig.title.isEmpty {
            if let exactMeta = tracks.first(where: {
                $0.isExternal == sig.isExternal
                    && $0.isForced == sig.isForced
                    && $0.lang.caseInsensitiveCompare(sig.lang) == .orderedSame
                    && $0.title.caseInsensitiveCompare(sig.title) == .orderedSame
                    && ($0.codec.caseInsensitiveCompare(sig.codec) == .orderedSame || sig.codec.isEmpty)
            }) {
                return exactMeta
            }
        }

        // 3) Language + script + forced similarity match (handles remuxes where both IDs and tags/titles changed).
        let desc = SubtitleLanguageDescriptor.parse(lang: sig.lang, title: sig.title, isForced: sig.isForced)
        if let family = desc.family,
           let byLang = bestTrackMatching(
               family: family,
               chineseScript: desc.chineseScript,
               preferForced: desc.isForced,
               titleHint: sig.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               in: tracks
           ) {
            return byLang
        }

        // 4) ID-only fallback strictly when the saved track carried no distinguishing language/title metadata.
        let sigHasDistinguishingMeta = !sig.lang.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !sig.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if !sigHasDistinguishingMeta,
           let byID = tracks.first(where: { $0.id == sig.trackID && $0.isExternal == sig.isExternal }) {
            return byID
        }

        return nil
    }

    private static func bestTrackMatching(
        family: String,
        chineseScript: String?,
        preferForced: Bool,
        titleHint: String,
        in tracks: [MPVTrack]
    ) -> MPVTrack? {
        var bestTrack: MPVTrack?
        var bestScore = Int.min

        for track in tracks {
            let desc = SubtitleLanguageDescriptor.parse(lang: track.lang, title: track.title, isForced: track.isForced)
            guard desc.family == family else { continue }

            var score = 100
            if let wantedScript = chineseScript {
                if desc.chineseScript == wantedScript {
                    score += 80
                } else if desc.chineseScript != nil {
                    score -= 40
                }
            } else if family == "zh", desc.chineseScript == "hans" {
                // Mild preference for Simplified when unspecified.
                score += 5
            }

            if desc.isForced == preferForced {
                score += 30
            } else {
                score -= 30
            }

            let trackTitle = track.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !titleHint.isEmpty && !trackTitle.isEmpty {
                if trackTitle == titleHint {
                    score += 25
                } else if trackTitle.contains(titleHint) || titleHint.contains(trackTitle) {
                    score += 12
                }
            }

            if !track.isBitmapSubtitle {
                score += 10
            }
            if track.isDefault {
                score += 5
            }

            if score > bestScore {
                bestScore = score
                bestTrack = track
            }
        }

        return bestTrack
    }

    private func loadVideoMapLocked(macID: String) -> [String: StoredVideoRecord] {
        guard let data = defaults.data(forKey: Self.perVideoKey(for: macID)),
              let decoded = try? decoder.decode([String: StoredVideoRecord].self, from: data)
        else {
            return [:]
        }
        return decoded
    }
}
