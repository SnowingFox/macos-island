//
//  IslandTranslator.swift
//  Island
//
//  State behind the Translate tab and the "Translate selection" shortcut:
//  settings, the selection capture, and the current request.
//

import AppKit
import ApplicationServices
import CodeIsland
import Defaults
import NaturalLanguage
import Security
import SwiftUI

extension Defaults.Keys {
    static let islandTranslateProvider = Key<String>("islandTranslateProvider", default: TranslateProviderID.google.rawValue)
    static let islandTranslateTarget = Key<String>(
        "islandTranslateTarget",
        default: TranslateLanguage.defaultTarget(uiLanguage: Locale.preferredLanguages.first ?? "zh-CN"))
    /// Text already in the target language goes to English instead (or to
    /// Chinese when the target is English).
    static let islandTranslateSmartSwap = Key<Bool>("islandTranslateSmartSwap", default: true)
    /// Dictionary entry for a single English word.
    static let islandTranslateDictionary = Key<Bool>("islandTranslateDictionary", default: true)
    /// magpie explains terms in the selection (needs a magpie model).
    static let islandTranslateExplain = Key<Bool>("islandTranslateExplain", default: true)
    static let islandMagpieBaseURL = Key<String>("islandMagpieBaseURL", default: MagpieConfig.defaultBaseURL)
    static let islandMagpieModel = Key<String>("islandMagpieModel", default: "")
    static let islandMagpieEffort = Key<String>("islandMagpieEffort", default: MagpieConfig.defaultEffort)
    static let islandMagpiePrompt = Key<String>("islandMagpiePrompt", default: MagpieConfig.defaultSystemPrompt)
}

/// The magpie API key, in the login keychain.
enum IslandMagpieKeychain {
    private static let service = "tiktok.code.island.magpie"
    private static let account = "apiKey"

    static func read() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func write(_ value: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// Reads the selected text of the frontmost app: Accessibility first, then a
/// simulated ⌘C whose clipboard change is undone afterwards.
@MainActor
enum IslandSelectionCapture {
    enum Outcome {
        case text(String)
        case nothingSelected
        case needsAccessibility
    }

    static func capture() async -> Outcome {
        guard AXIsProcessTrusted() else { return .needsAccessibility }
        if let text = selectedTextViaAX(), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .text(text)
        }
        let pasteboard = NSPasteboard.general
        let saved = snapshot(pasteboard)
        let before = pasteboard.changeCount
        postCopy()
        // Apps answer ⌘C on their own schedule; poll up to ~400 ms.
        for _ in 0..<20 {
            try? await Task.sleep(nanoseconds: 20_000_000)
            if pasteboard.changeCount != before { break }
        }
        guard pasteboard.changeCount != before else { return .nothingSelected }
        let copied = pasteboard.string(forType: .string)
        restore(saved, to: pasteboard)
        guard let copied, !copied.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .nothingSelected
        }
        return .text(copied)
    }

    private static func selectedTextViaAX() -> String? {
        let system = AXUIElementCreateSystemWide()
        var focused: AnyObject?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let element = focused, CFGetTypeID(element) == AXUIElementGetTypeID() else { return nil }
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element as! AXUIElement, kAXSelectedTextAttribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }

    private static func postCopy() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: 0x08, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: 0x08, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    private static func snapshot(_ pasteboard: NSPasteboard) -> [[(NSPasteboard.PasteboardType, Data)]] {
        (pasteboard.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
    }

    private static func restore(_ saved: [[(NSPasteboard.PasteboardType, Data)]], to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        let items = saved.map { pairs -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in pairs { item.setData(data, forType: type) }
            return item
        }
        if !items.isEmpty { pasteboard.writeObjects(items) }
    }
}

@MainActor
final class IslandTranslator: ObservableObject {
    static let shared = IslandTranslator()
    static let tabID = "translate"

    enum Phase: Equatable {
        case idle
        case loading
        case done(String)
        case failed(String)
    }

    @Published var sourceText = ""
    @Published private(set) var phase: Phase = .idle
    /// Short labels for the chips, e.g. "EN" → "ZH".
    @Published private(set) var sourceLabel = ""
    @Published private(set) var targetLabel = ""
    @Published private(set) var usedProvider: TranslateProviderID = .google
    @Published private(set) var dictionary: DictionaryEntry?
    @Published private(set) var explanations: [IslandTranslateService.Explanation] = []
    @Published private(set) var explaining = false
    /// The last shortcut press found no permission to read the selection.
    @Published var needsAccessibility = false

    @Published private(set) var models: [MagpieModel] = []
    @Published private(set) var modelsError: String?
    @Published private(set) var loadingModels = false

    private var task: Task<Void, Never>?
    private var extrasTask: Task<Void, Never>?

    private init() {}

    var provider: TranslateProviderID {
        get { TranslateProviderID(rawValue: Defaults[.islandTranslateProvider]) ?? .google }
        set { Defaults[.islandTranslateProvider] = newValue.rawValue; objectWillChange.send() }
    }

    var target: TranslateLanguage {
        get { .named(Defaults[.islandTranslateTarget]) }
        set { Defaults[.islandTranslateTarget] = newValue.code; objectWillChange.send() }
    }

    func magpieConfig() -> MagpieConfig {
        MagpieConfig(
            baseURL: Defaults[.islandMagpieBaseURL],
            apiKey: IslandMagpieKeychain.read(),
            model: Defaults[.islandMagpieModel],
            reasoningEffort: Defaults[.islandMagpieEffort],
            systemPrompt: Defaults[.islandMagpiePrompt].isEmpty ? MagpieConfig.defaultSystemPrompt : Defaults[.islandMagpiePrompt]
        )
    }

    // MARK: Shortcut

    /// "Translate selection": read the selection, open the island on the
    /// Translate tab, translate.
    func translateSelection() async {
        switch await IslandSelectionCapture.capture() {
        case .text(let text):
            needsAccessibility = false
            sourceText = text.trimmingCharacters(in: .whitespacesAndNewlines)
            CodeIslandHost.show(tab: Self.tabID)
            translate()
        case .nothingSelected:
            needsAccessibility = false
            CodeIslandHost.show(tab: Self.tabID)
        case .needsAccessibility:
            needsAccessibility = true
            CodeIslandHost.show(tab: Self.tabID)
        }
    }

    func openAccessibilitySettings() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Translate

    func translate() {
        let text = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        task?.cancel()
        extrasTask?.cancel()
        dictionary = nil
        explanations = []
        explaining = false
        guard !text.isEmpty else {
            phase = .idle
            return
        }

        let provider = self.provider
        let detected = Self.detect(text)
        let to = Self.resolveTarget(detected: detected, target: target, smartSwap: Defaults[.islandTranslateSmartSwap])
        let config = TranslateConfig(provider: provider, target: to, magpie: magpieConfig())
        usedProvider = provider
        sourceLabel = detected?.short ?? "AUTO"
        targetLabel = to.short
        phase = .loading

        task = Task { [weak self] in
            do {
                let output = try await IslandTranslateService.shared.translate(text, config: config)
                guard !Task.isCancelled, let self else { return }
                if let code = output.detected, let lang = TranslateLanguage.matching(detected: code) {
                    self.sourceLabel = lang.short
                }
                self.phase = .done(output.text)
                self.loadExtras(for: text, config: config)
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.phase = .failed(error.localizedDescription)
            }
        }
    }

    /// Dictionary entry for one English word; magpie's explanation of terms.
    private func loadExtras(for text: String, config: TranslateConfig) {
        let wantsDictionary = Defaults[.islandTranslateDictionary] && IslandDictionary.isLookupWord(text)
        let wantsExplain = Defaults[.islandTranslateExplain] && !config.magpie.model.isEmpty && text.count <= 400
        guard wantsDictionary || wantsExplain else { return }
        explaining = wantsExplain
        extrasTask = Task { [weak self] in
            if wantsDictionary, var entry = await IslandDictionary.shared.lookup(text) {
                // Definitions in the reader's language when it isn't English.
                if !config.target.code.hasPrefix("en") {
                    let all = entry.senses.flatMap(\.definitions)
                    if let out = try? await IslandTranslateService.shared.translateBatch(all, config: config),
                       out.count == all.count {
                        var k = 0
                        for i in entry.senses.indices {
                            entry.senses[i].translated = entry.senses[i].definitions.map { _ in defer { k += 1 }; return out[k] }
                        }
                    }
                }
                guard !Task.isCancelled else { return }
                self?.dictionary = entry
            }
            if wantsExplain {
                let items = (try? await IslandTranslateService.shared.explain(text, to: config.target, config: config.magpie)) ?? []
                guard !Task.isCancelled else { return }
                self?.explanations = items
                self?.explaining = false
            }
        }
    }

    func copyResult() {
        guard case .done(let text) = phase else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func clear() {
        task?.cancel()
        extrasTask?.cancel()
        sourceText = ""
        phase = .idle
        dictionary = nil
        explanations = []
        explaining = false
    }

    // MARK: magpie models

    func refreshModels() {
        loadingModels = true
        modelsError = nil
        let base = Defaults[.islandMagpieBaseURL]
        let key = IslandMagpieKeychain.read()
        Task { [weak self] in
            do {
                let list = try await IslandTranslateService.shared.listModels(baseURL: base, apiKey: key)
                self?.models = list
                self?.modelsError = list.isEmpty ? "magpie listed no models" : nil
            } catch {
                self?.modelsError = error.localizedDescription
            }
            self?.loadingModels = false
        }
    }

    // MARK: Language

    static func detect(_ text: String) -> TranslateLanguage? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(500)))
        guard let code = recognizer.dominantLanguage?.rawValue else { return nil }
        return TranslateLanguage.matching(detected: code)
    }

    /// The target, or — with smart swap — English for text already in the
    /// target language (Chinese when the target is English).
    static func resolveTarget(detected: TranslateLanguage?, target: TranslateLanguage, smartSwap: Bool) -> TranslateLanguage {
        guard smartSwap, let detected, detected.code.prefix(2) == target.code.prefix(2) else { return target }
        return target.code.hasPrefix("en") ? .named("zh-CN") : .named("en")
    }

    // MARK: Render samples

    /// Puts the tab in a given state for the offscreen render.
    func applyRenderSample(_ sample: String) {
        clear()
        switch sample {
        case "loading":
            sourceText = "Ship it when the tests are green."
            sourceLabel = "EN"; targetLabel = "ZH"; phase = .loading
        case "result":
            sourceText = "serendipity"
            sourceLabel = "EN"; targetLabel = "ZH"; usedProvider = .magpie
            phase = .done("机缘巧合；意外发现美好事物的运气")
            dictionary = DictionaryEntry(
                word: "serendipity",
                phonetics: [.init(region: "UK", text: "/ˌsɛɹ.ənˈdɪp.ɪ.ti/"), .init(region: "US", text: "/ˌsɛɹ.ənˈdɪp.ə.ti/")],
                senses: [.init(pos: "n.", definitions: ["An unsought, unintended, and/or unexpected discovery made by happy accident."],
                               translated: ["偶然发现的、意料之外的幸运发现。"])])
            explanations = [.init(term: "serendipity", reading: "/ˌserənˈdɪpəti/", meaning: "n. 意外发现美好事物的运气；机缘巧合")]
        case "error":
            sourceText = "Ship it when the tests are green."
            sourceLabel = "EN"; targetLabel = "ZH"; usedProvider = .magpie
            phase = .failed("No magpie model chosen. Pick one in Settings → Translate.")
        case "accessibility":
            needsAccessibility = true
        default:
            break
        }
    }
}
