//
//  IslandTranslateSettings.swift
//  Island
//
//  Settings → Translate: service, target, the shortcut, and magpie.
//

import Defaults
import KeyboardShortcuts
import SwiftUI

struct IslandTranslateSettings: View {
    @ObservedObject private var translator = IslandTranslator.shared
    @Default(.enableTranslation) private var enabled
    @Default(.islandTranslateProvider) private var provider
    @Default(.islandTranslateTarget) private var target
    @Default(.islandTranslateSmartSwap) private var smartSwap
    @Default(.islandTranslateDictionary) private var dictionary
    @Default(.islandTranslateExplain) private var explain
    @Default(.islandMagpieBaseURL) private var baseURL
    @Default(.islandMagpieModel) private var model
    @Default(.islandMagpieEffort) private var effort
    @Default(.islandMagpiePrompt) private var prompt
    @State private var apiKey = ""
    @State private var apiKeyLoaded = false

    private static let effortLabels: [String: String] = [
        "none": "Off", "minimal": "Minimal", "low": "Low (recommended, faster)", "medium": "Medium",
        "high": "High", "xhigh": "Extra high", "max": "Max", "ultra": "Ultra",
    ]

    private var selectedModel: MagpieModel? { translator.models.first { $0.id == model } }

    var body: some View {
        Form {
            Section {
                Toggle("Translate selection with a shortcut", isOn: $enabled)
                KeyboardShortcuts.Recorder("Shortcut:", name: .translateSelection)
            } header: {
                Text("Shortcut")
            } footer: {
                Text("Select text in any app and press the shortcut: Island opens on the Translate tab with the translation. "
                     + "⌘T is also \"New Tab\" in browsers, terminals and Finder; while Island holds it, those apps don't get it. "
                     + "Record another shortcut here if you need ⌘T back.")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }

            Section {
                Picker("Service", selection: $provider) {
                    ForEach(TranslateProviderID.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Picker("Translate into", selection: $target) {
                    ForEach(TranslateLanguage.all) { Text($0.name).tag($0.code) }
                }
                Toggle("Text already in that language goes to English (or Chinese)", isOn: $smartSwap)
                Toggle("Dictionary entry for a single English word", isOn: $dictionary)
                Toggle("magpie explains terms in the selection", isOn: $explain)
            } header: {
                Text("Translation")
            } footer: {
                Text("Google and Microsoft use the free endpoints behind their web translators: no key, no guarantees, and heavy use may be rate limited. "
                     + "Explanations need a magpie model.")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }

            Section {
                TextField("Gateway", text: $baseURL, prompt: Text(MagpieConfig.defaultBaseURL))
                SecureField("API key", text: $apiKey, prompt: Text("optional"))
                    .onSubmit { IslandMagpieKeychain.write(apiKey) }
                    .onChange(of: apiKey) { _, value in
                        if apiKeyLoaded { IslandMagpieKeychain.write(value) }
                    }
                HStack {
                    Picker("Model", selection: $model) {
                        Text("None").tag("")
                        if !model.isEmpty && selectedModel == nil {
                            Text("\(model) (not in magpie's list)").tag(model)
                        }
                        ForEach(groupedModels, id: \.owner) { group in
                            Section(group.owner) {
                                ForEach(group.models) { Text($0.label).tag($0.id) }
                            }
                        }
                    }
                    Button {
                        translator.refreshModels()
                    } label: {
                        if translator.loadingModels { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.clockwise") }
                    }
                    .help("Load models from magpie")
                }
                if let error = translator.modelsError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
                Picker("Reasoning effort", selection: $effort) {
                    Text("Model default").tag("")
                    ForEach(effortLevels, id: \.self) { Text(Self.effortLabels[$0] ?? $0).tag($0) }
                }
                .disabled(effortLevels.isEmpty)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Prompt")
                        Spacer()
                        Button("Reset") { prompt = MagpieConfig.defaultSystemPrompt }
                            .disabled(prompt == MagpieConfig.defaultSystemPrompt)
                    }
                    TextEditor(text: $prompt)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(minHeight: 80)
                    Text("{{to}} is replaced by the target language.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("magpie")
            } footer: {
                Text("A local magpie gateway (usemagpie.ai), OpenAI-compatible. The API key is kept in your keychain.")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Translate")
        .onAppear {
            apiKey = IslandMagpieKeychain.read()
            apiKeyLoaded = true
            if translator.models.isEmpty { translator.refreshModels() }
        }
    }

    /// Levels the chosen model lists, plus the stored one so it stays visible.
    private var effortLevels: [String] {
        var levels = selectedModel?.reasoning_levels ?? []
        if !effort.isEmpty, !levels.contains(effort), selectedModel == nil { levels.append(effort) }
        return levels
    }

    private var groupedModels: [(owner: String, models: [MagpieModel])] {
        var order: [String] = []
        var groups: [String: [MagpieModel]] = [:]
        for m in translator.models {
            if groups[m.owner] == nil { order.append(m.owner) }
            groups[m.owner, default: []].append(m)
        }
        return order.map { ($0, groups[$0] ?? []) }
    }
}
