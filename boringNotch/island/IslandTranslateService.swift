//
//  IslandTranslateService.swift
//  Island
//
//  Translation services for the Translate tab, ported from the Magpie
//  translator Chrome extension (~/dev/translator): Google and Microsoft's free
//  web endpoints, and a local magpie gateway (OpenAI-compatible). Foundation
//  only, so it can be compiled into a standalone test.
//

import Foundation

enum TranslateProviderID: String, CaseIterable, Identifiable, Sendable {
    case google, microsoft, magpie

    var id: String { rawValue }

    var title: String {
        switch self {
        case .google: return "Google"
        case .microsoft: return "Microsoft"
        case .magpie: return "magpie"
        }
    }
}

struct TranslateLanguage: Identifiable, Hashable, Sendable {
    let code: String
    /// Name in the language itself.
    let name: String
    /// Name sent to the model in prompts.
    let english: String
    let google: String
    let microsoft: String
    /// Short chip label.
    let short: String

    var id: String { code }

    static let all: [TranslateLanguage] = [
        .init(code: "zh-CN", name: "简体中文", english: "Simplified Chinese", google: "zh-CN", microsoft: "zh-Hans", short: "ZH"),
        .init(code: "zh-TW", name: "繁體中文", english: "Traditional Chinese", google: "zh-TW", microsoft: "zh-Hant", short: "ZH-TW"),
        .init(code: "en", name: "English", english: "English", google: "en", microsoft: "en", short: "EN"),
        .init(code: "ja", name: "日本語", english: "Japanese", google: "ja", microsoft: "ja", short: "JA"),
        .init(code: "ko", name: "한국어", english: "Korean", google: "ko", microsoft: "ko", short: "KO"),
        .init(code: "fr", name: "Français", english: "French", google: "fr", microsoft: "fr", short: "FR"),
        .init(code: "de", name: "Deutsch", english: "German", google: "de", microsoft: "de", short: "DE"),
        .init(code: "es", name: "Español", english: "Spanish", google: "es", microsoft: "es", short: "ES"),
        .init(code: "pt", name: "Português", english: "Portuguese", google: "pt", microsoft: "pt", short: "PT"),
        .init(code: "it", name: "Italiano", english: "Italian", google: "it", microsoft: "it", short: "IT"),
        .init(code: "ru", name: "Русский", english: "Russian", google: "ru", microsoft: "ru", short: "RU"),
        .init(code: "vi", name: "Tiếng Việt", english: "Vietnamese", google: "vi", microsoft: "vi", short: "VI"),
        .init(code: "th", name: "ไทย", english: "Thai", google: "th", microsoft: "th", short: "TH"),
        .init(code: "ar", name: "العربية", english: "Arabic", google: "ar", microsoft: "ar", short: "AR"),
    ]

    static func named(_ code: String) -> TranslateLanguage {
        all.first { $0.code == code } ?? all[0]
    }

    /// The language a detected code (BCP-47 from NaturalLanguage or a
    /// service, e.g. "zh-Hans", "en", "zh-CN") belongs to, if listed.
    static func matching(detected code: String) -> TranslateLanguage? {
        let c = code.lowercased()
        if c == "zh-hant" || c == "zh-tw" || c == "zh-hk" { return named("zh-TW") }
        if c.hasPrefix("zh") { return named("zh-CN") }
        return all.first { c == $0.code.lowercased() || c.hasPrefix($0.code.lowercased() + "-") }
    }

    /// Picks a target from the UI language, like the extension.
    static func defaultTarget(uiLanguage: String) -> String {
        let ui = uiLanguage.lowercased()
        if ui.hasPrefix("zh") {
            return ["tw", "hk", "mo", "hant"].contains(where: ui.contains) ? "zh-TW" : "zh-CN"
        }
        return all.first { ui.hasPrefix($0.code.lowercased()) }?.code ?? "en"
    }
}

/// What a translation request needs from the settings.
struct TranslateConfig: Sendable, Equatable {
    var provider: TranslateProviderID
    var target: TranslateLanguage
    var magpie: MagpieConfig
}

struct MagpieConfig: Sendable, Equatable {
    var baseURL: String
    /// Sent as the bearer token. The gateway accepts any value by default.
    var apiKey: String
    var model: String
    /// Empty leaves it to the model. Sent only to models that list the level.
    var reasoningEffort: String
    var systemPrompt: String

    static let defaultBaseURL = "http://127.0.0.1:3425"
    static let defaultAPIKey = "magpie-translator"
    static let defaultEffort = "low"
    static let defaultSystemPrompt =
        "You are a professional translator. Translate each item of the JSON array the user sends into {{to}}. " +
        "Keep the meaning, tone and formatting; keep code, URLs, names and numbers as they are. " +
        "Reply with only a JSON array of strings, one translation per item, in the same order and with the same length."
}

struct MagpieModel: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let display_name: String?
    let magpie_label: String?
    let owned_by: String?
    let reasoning_levels: [String]?

    var label: String { display_name ?? magpie_label ?? id }
    var owner: String { owned_by ?? id.split(separator: "/").first.map(String.init) ?? "other" }
}

enum TranslateError: LocalizedError {
    case http(Int, String)
    case badReply(String)
    case noModel
    case network(String)

    var errorDescription: String? {
        switch self {
        case .http(let status, let body): return "HTTP \(status): \(body.prefix(160))"
        case .badReply(let what): return what
        case .noModel: return "No magpie model chosen. Pick one in Settings → Translate."
        case .network(let message): return message
        }
    }

    /// Worth one more try: rate limits, server errors, a dropped connection.
    var isRetryable: Bool {
        switch self {
        case .http(let status, _): return status == 429 || status >= 500
        case .network: return true
        default: return false
        }
    }
}

struct TranslationOutput: Sendable, Equatable {
    let text: String
    /// Source language the service reported, if any (service codes).
    let detected: String?
}

// MARK: - Service

/// Translates through the chosen provider, with an in-memory LRU cache keyed
/// like the extension's (`provider|model|target|text`) and one retry on
/// rate limits, server errors and network failures.
actor IslandTranslateService {
    static let shared = IslandTranslateService()

    private let session: URLSession
    private var cache: [String: TranslationOutput] = [:]
    private var cacheOrder: [String] = []
    private let cacheLimit = 500
    private var modelsCache: (baseURL: String, at: Date, models: [MagpieModel])?

    init(session: URLSession = .shared) {
        self.session = session
    }

    func translate(_ text: String, config: TranslateConfig) async throws -> TranslationOutput {
        let model = config.provider == .magpie ? config.magpie.model : ""
        let key = "\(config.provider.rawValue)|\(model)|\(config.target.code)|\(text)"
        if let hit = cache[key] {
            touch(key)
            return hit
        }
        let output = try await withRetry { try await self.translateUncached([text], config: config) }[0]
        remember(key, output)
        return output
    }

    /// Several texts in one request where the provider allows it (dictionary
    /// definitions). Not cached.
    func translateBatch(_ texts: [String], config: TranslateConfig) async throws -> [String] {
        guard !texts.isEmpty else { return [] }
        return try await withRetry { try await self.translateUncached(texts, config: config) }.map(\.text)
    }

    private func translateUncached(_ texts: [String], config: TranslateConfig) async throws -> [TranslationOutput] {
        switch config.provider {
        case .google: return try await google(texts, to: config.target)
        case .microsoft: return try await microsoft(texts, to: config.target)
        case .magpie: return try await magpie(texts, to: config.target, config: config.magpie)
        }
    }

    private func touch(_ key: String) {
        if let i = cacheOrder.firstIndex(of: key) { cacheOrder.remove(at: i) }
        cacheOrder.append(key)
    }

    private func remember(_ key: String, _ value: TranslationOutput) {
        cache[key] = value
        touch(key)
        if cacheOrder.count > cacheLimit {
            let oldest = cacheOrder.removeFirst()
            cache[oldest] = nil
        }
    }

    private func withRetry<T>(_ task: () async throws -> T) async throws -> T {
        do {
            return try await task()
        } catch let error as TranslateError where error.isRetryable {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            return try await task()
        }
    }

    // MARK: HTTP

    private func data(_ request: URLRequest) async throws -> Data {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw TranslateError.network(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw TranslateError.http(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        return data
    }

    // MARK: Google

    /// The free endpoint behind Google's web widget. With sl=auto each item
    /// is [translation, detectedLanguage].
    private func google(_ texts: [String], to: TranslateLanguage) async throws -> [TranslationOutput] {
        var components = URLComponents(string: "https://translate.googleapis.com/translate_a/t")!
        components.queryItems = [
            .init(name: "client", value: "gtx"), .init(name: "sl", value: "auto"),
            .init(name: "tl", value: to.google), .init(name: "dt", value: "t"),
        ]
        var request = URLRequest(url: components.url!, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = texts.map { "q=" + Self.formEncode($0) }.joined(separator: "&").data(using: .utf8)
        let json = try JSONSerialization.jsonObject(with: try await data(request))
        guard let items = json as? [Any], items.count == texts.count else {
            throw TranslateError.badReply("Google returned the wrong number of items")
        }
        return items.map { item in
            if let s = item as? String { return TranslationOutput(text: s, detected: nil) }
            let pair = item as? [Any]
            return TranslationOutput(text: pair?.first as? String ?? "", detected: pair?.dropFirst().first as? String)
        }
    }

    private static func formEncode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._*")
        return (s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s)
    }

    // MARK: Microsoft

    private struct MicrosoftItem: Decodable {
        struct Detected: Decodable { let language: String? }
        struct Translation: Decodable { let text: String }
        let detectedLanguage: Detected?
        let translations: [Translation]
    }

    /// The free endpoint Edge's built-in page translator uses. No token.
    private func microsoft(_ texts: [String], to: TranslateLanguage) async throws -> [TranslationOutput] {
        var components = URLComponents(string: "https://edge.microsoft.com/translate/translatetext")!
        components.queryItems = [
            .init(name: "from", value: ""), .init(name: "to", value: to.microsoft),
            .init(name: "isEnterpriseClient", value: "false"),
        ]
        var request = URLRequest(url: components.url!, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: texts)
        let items: [MicrosoftItem]
        do {
            items = try JSONDecoder().decode([MicrosoftItem].self, from: try await data(request))
        } catch let error as TranslateError {
            throw error
        } catch {
            throw TranslateError.badReply("Microsoft returned something unexpected")
        }
        guard items.count == texts.count else {
            throw TranslateError.badReply("Microsoft returned the wrong number of items")
        }
        return items.map { TranslationOutput(text: $0.translations.first?.text ?? "", detected: $0.detectedLanguage?.language) }
    }

    // MARK: magpie

    private static func endpoint(_ baseURL: String, _ path: String) -> URL? {
        var base = baseURL.trimmingCharacters(in: .whitespaces)
        while base.hasSuffix("/") { base.removeLast() }
        if base.hasSuffix("/v1") { base.removeLast(3) }
        return URL(string: base + path)
    }

    private static func authorize(_ request: inout URLRequest, apiKey: String) {
        request.setValue("Bearer \(apiKey.isEmpty ? MagpieConfig.defaultAPIKey : apiKey)", forHTTPHeaderField: "Authorization")
    }

    func listModels(baseURL: String, apiKey: String) async throws -> [MagpieModel] {
        guard let url = Self.endpoint(baseURL, "/v1/models") else {
            throw TranslateError.badReply("Invalid magpie address")
        }
        var request = URLRequest(url: url, timeoutInterval: 10)
        Self.authorize(&request, apiKey: apiKey)
        struct Reply: Decodable { let data: [MagpieModel]? }
        let models = (try? JSONDecoder().decode(Reply.self, from: try await data(request)))?.data ?? []
        modelsCache = (baseURL, Date(), models)
        return models
    }

    private func supportsEffort(_ config: MagpieConfig) async -> Bool {
        guard !config.reasoningEffort.isEmpty else { return false }
        var models: [MagpieModel]?
        if let c = modelsCache, c.baseURL == config.baseURL, Date().timeIntervalSince(c.at) < 300 { models = c.models }
        if models == nil { models = try? await listModels(baseURL: config.baseURL, apiKey: config.apiKey) }
        return models?.first { $0.id == config.model }?.reasoning_levels?.contains(config.reasoningEffort) ?? false
    }

    /// One chat completion. A reply with U+FFFD (a multi-byte character cut
    /// apart by some gateway routes) is asked again once.
    func chat(_ config: MagpieConfig, system: String, user: String) async throws -> String {
        let reply = try await chatOnce(config, system: system, user: user)
        let clean = { (s: String) in s.replacingOccurrences(of: "\u{200B}", with: "") }
        if !reply.contains("\u{FFFD}") || user.contains("\u{FFFD}") { return clean(reply) }
        return clean(try await chatOnce(config, system: system, user: user))
    }

    private func chatOnce(_ config: MagpieConfig, system: String, user: String) async throws -> String {
        guard !config.model.isEmpty else { throw TranslateError.noModel }
        guard let url = Self.endpoint(config.baseURL, "/v1/chat/completions") else {
            throw TranslateError.badReply("Invalid magpie address")
        }
        var body: [String: Any] = [
            "model": config.model,
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
        ]
        if await supportsEffort(config) { body["reasoning_effort"] = config.reasoningEffort }
        var request = URLRequest(url: url, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        Self.authorize(&request, apiKey: config.apiKey)
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let json = try JSONSerialization.jsonObject(with: try await data(request)) as? [String: Any]
        let choices = json?["choices"] as? [[String: Any]]
        let message = choices?.first?["message"] as? [String: Any]
        guard let content = message?["content"] as? String else {
            let error = (json?["error"] as? [String: Any])?["message"] as? String
            throw TranslateError.badReply(error ?? "magpie returned no content")
        }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The JSON array in a reply that may be wrapped in a code fence or prose.
    static func parseJSONArray(_ reply: String, count: Int) -> [String]? {
        guard let start = reply.firstIndex(of: "["), let end = reply.lastIndex(of: "]"), start < end,
              let data = String(reply[start...end]).data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [Any],
              array.count == count else { return nil }
        return array.map { ($0 as? String) ?? String(describing: $0) }
    }

    private func magpie(_ texts: [String], to: TranslateLanguage, config: MagpieConfig) async throws -> [TranslationOutput] {
        let system = config.systemPrompt.replacingOccurrences(of: "{{to}}", with: to.english)
        func one(_ text: String) async throws -> String {
            let reply = try await chat(config, system: system, user: Self.jsonArray([text]))
            return Self.parseJSONArray(reply, count: 1)?.first ?? reply
        }
        if texts.count == 1 { return [TranslationOutput(text: try await one(texts[0]), detected: nil)] }
        let reply = try await chat(config, system: system, user: Self.jsonArray(texts))
        if let parsed = Self.parseJSONArray(reply, count: texts.count) {
            return parsed.map { TranslationOutput(text: $0, detected: nil) }
        }
        // The model merged or split items: one request per item.
        var out: [TranslationOutput] = []
        for text in texts { out.append(TranslationOutput(text: try await one(text), detected: nil)) }
        return out
    }

    private static func jsonArray(_ texts: [String]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: texts, options: [.withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Explain (magpie)

    struct Explanation: Sendable, Equatable, Identifiable {
        let term: String
        let reading: String
        let meaning: String
        var id: String { term }
    }

    static let explainPrompt = """
    You are a reading assistant. The user selected text on a web page.
    Reply with only a JSON array, written in {{to}}, of objects {"term": string, "reading": string, "meaning": string}.
    - If the selection is one word or a short phrase, give one entry for it: "reading" is its IPA or pronunciation, and "meaning" lists its common senses by part of speech, such as "adj. 重要的；重大的；有影响的".
    - Otherwise pick at most 5 terms, names, abbreviations or idioms a general reader may not know and explain each in one sentence; leave "reading" empty unless pronunciation is unusual.
    - Reply [] when nothing needs explaining.
    """

    func explain(_ text: String, to: TranslateLanguage, config: MagpieConfig) async throws -> [Explanation] {
        let reply = try await chat(config, system: Self.explainPrompt.replacingOccurrences(of: "{{to}}", with: to.english), user: text)
        guard let start = reply.firstIndex(of: "["), let end = reply.lastIndex(of: "]"), start < end,
              let data = String(reply[start...end]).data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return array.compactMap { item -> Explanation? in
            let term = "\(item["term"] ?? "")", meaning = "\(item["meaning"] ?? "")"
            guard !term.isEmpty, !meaning.isEmpty else { return nil }
            return Explanation(term: term, reading: "\(item["reading"] ?? "")", meaning: meaning)
        }.prefix(5).map { $0 }
    }
}

// MARK: - Dictionary (dictionaryapi.dev, English words)

struct DictionaryEntry: Sendable, Equatable {
    struct Phonetic: Sendable, Equatable, Hashable {
        /// "UK" / "US" from the audio file name, or empty.
        let region: String
        let text: String
    }
    struct Sense: Sendable, Equatable, Identifiable {
        let pos: String
        var definitions: [String]
        var translated: [String] = []
        var id: String { pos }
    }
    let word: String
    let phonetics: [Phonetic]
    var senses: [Sense]
}

actor IslandDictionary {
    static let shared = IslandDictionary()

    private struct Entry: Decodable {
        struct Phonetic: Decodable { let text: String?; let audio: String? }
        struct Meaning: Decodable {
            struct Definition: Decodable { let definition: String? }
            let partOfSpeech: String?
            let definitions: [Definition]?
        }
        let phonetic: String?
        let phonetics: [Phonetic]?
        let meanings: [Meaning]?
    }

    private static let posShort: [String: String] = [
        "noun": "n.", "verb": "v.", "adjective": "adj.", "adverb": "adv.", "pronoun": "pron.",
        "preposition": "prep.", "conjunction": "conj.", "interjection": "int.", "determiner": "det.",
        "article": "art.", "numeral": "num.",
    ]

    private var cache: [String: [Entry]?] = [:]

    /// One English word, letters with an inner apostrophe or hyphen.
    static func isLookupWord(_ text: String) -> Bool {
        text.range(of: #"^[A-Za-z][A-Za-z'\-]{0,30}$"#, options: .regularExpression) != nil
    }

    private func fetch(_ word: String) async -> [Entry]? {
        if let hit = cache[word] { return hit }
        guard let url = URL(string: "https://api.dictionaryapi.dev/api/v2/entries/en/" +
                            (word.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? word)) else { return nil }
        do {
            let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 10))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 404 { cache[word] = .some(nil); return nil }
            guard (200..<300).contains(status) else { return nil }
            let entries = try JSONDecoder().decode([Entry].self, from: data)
            cache[word] = entries
            return entries
        } catch {
            return nil
        }
    }

    /// Plain forms to try when an inflected word has no entry or no phonetics.
    private static func baseForms(_ w: String) -> [String] {
        var forms: [String] = []
        func strip(_ suffix: String, _ add: String = "") {
            if w.hasSuffix(suffix), w.count > suffix.count + 1 { forms.append(String(w.dropLast(suffix.count)) + add) }
        }
        strip("ies", "y")
        if w.range(of: "(s|x|z|ch|sh)es$", options: .regularExpression) != nil { strip("es") }
        if w.range(of: "[^s]s$", options: .regularExpression) != nil { strip("s") }
        strip("ed"); strip("d")
        strip("ing"); strip("ing", "e")
        return forms
    }

    private static func hasPhonetics(_ entries: [Entry]) -> Bool {
        entries.contains { $0.phonetic != nil || ($0.phonetics ?? []).contains { $0.text != nil } }
    }

    func lookup(_ input: String) async -> DictionaryEntry? {
        var word = input.lowercased()
        var entries = await fetch(word)
        if entries == nil || !Self.hasPhonetics(entries!) {
            for form in Self.baseForms(word) {
                if let found = await fetch(form), Self.hasPhonetics(found) {
                    entries = found
                    word = form
                    break
                }
            }
        }
        guard let entries else { return nil }
        var phonetics: [DictionaryEntry.Phonetic] = []
        for entry in entries {
            for p in entry.phonetics ?? [] {
                guard let text = p.text, !text.isEmpty else { continue }
                let audio = p.audio ?? ""
                let region = audio.hasSuffix("-uk.mp3") ? "UK" : audio.hasSuffix("-us.mp3") ? "US" : ""
                let item = DictionaryEntry.Phonetic(region: region, text: text)
                if !phonetics.contains(item) { phonetics.append(item) }
            }
            if phonetics.isEmpty, let p = entry.phonetic { phonetics.append(.init(region: "", text: p)) }
        }
        var senses: [DictionaryEntry.Sense] = []
        for entry in entries {
            for m in entry.meanings ?? [] where senses.count < 4 {
                let pos = Self.posShort[m.partOfSpeech ?? ""] ?? m.partOfSpeech ?? ""
                let defs = (m.definitions ?? []).prefix(2).compactMap(\.definition).filter { !$0.isEmpty }
                if let i = senses.firstIndex(where: { $0.pos == pos }) {
                    senses[i].definitions += defs.prefix(max(0, 2 - senses[i].definitions.count))
                } else if !defs.isEmpty {
                    senses.append(.init(pos: pos, definitions: Array(defs)))
                }
            }
        }
        return DictionaryEntry(word: word, phonetics: Array(phonetics.prefix(3)), senses: senses)
    }
}
