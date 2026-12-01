//
//  IslandTranslateTab.swift
//  Island
//
//  The Translate tab in CodeIsland's style: source box, provider and target
//  pickers, result card, dictionary entry and magpie's explanation.
//

import CodeIsland
import SwiftUI

struct IslandTranslateTab: View {
    @ObservedObject private var translator = IslandTranslator.shared
    @FocusState private var fieldFocused: Bool

    private static let resultMaxHeight: CGFloat = 240

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            controlsRow
            inputBox
            if translator.needsAccessibility {
                accessibilityCard
            }
            resultArea
        }
        .padding(.vertical, 4)
        .onChange(of: fieldFocused) { _, focused in
            IslandHostFocus.shared.isEditing = focused
        }
        .onDisappear { IslandHostFocus.shared.isEditing = false }
    }

    // MARK: Controls

    private var controlsRow: some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(TranslateProviderID.allCases) { p in
                    Button {
                        translator.provider = p
                        if !translator.sourceText.isEmpty { translator.translate() }
                    } label: {
                        if p == translator.provider { Label(p.title, systemImage: "checkmark") } else { Text(p.title) }
                    }
                }
            } label: {
                pickerLabel(translator.provider.title.uppercased(), systemImage: "server.rack")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Translation service")

            Image(systemName: "arrow.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(IslandStyle.tertiaryText)

            Menu {
                ForEach(TranslateLanguage.all) { lang in
                    Button {
                        translator.target = lang
                        if !translator.sourceText.isEmpty { translator.translate() }
                    } label: {
                        if lang == translator.target { Label(lang.name, systemImage: "checkmark") } else { Text(lang.name) }
                    }
                }
            } label: {
                pickerLabel(translator.target.name, systemImage: "globe")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Target language")

            Spacer(minLength: 0)

            if !translator.sourceText.isEmpty {
                IslandButton("", role: .quiet, systemImage: "xmark", fontSize: 11) { translator.clear() }
                    .help("Clear")
            }
            IslandButton("Translate", role: .primary, systemImage: "character.bubble", fontSize: 11.5) {
                translator.translate()
            }
            .disabled(translator.sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func pickerLabel(_ text: String, systemImage: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage).font(.system(size: 10, weight: .semibold))
            Text(text).font(IslandStyle.mono(11, weight: .semibold)).lineLimit(1)
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
        }
        .foregroundStyle(.white.opacity(0.85))
        .padding(.horizontal, 9)
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
    }

    private var inputBox: some View {
        TextField("Type or paste text, or select text anywhere and press the shortcut", text: $translator.sourceText, axis: .vertical)
            .textFieldStyle(.plain)
            .font(IslandStyle.mono(12.5))
            .foregroundStyle(IslandStyle.primaryText)
            .lineLimit(1...4)
            .focused($fieldFocused)
            .onSubmit { translator.translate() }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.white.opacity(fieldFocused ? 0.09 : 0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(fieldFocused ? IslandStyle.accent.opacity(0.6) : .white.opacity(0.1), lineWidth: 1)
            )
    }

    private var accessibilityCard: some View {
        IslandCard {
            HStack(spacing: 8) {
                IslandChip("ACCESS", color: IslandStyle.warning)
                Text("Allow Accessibility so Island can read the selected text.")
                    .font(IslandStyle.mono(11.5))
                    .foregroundStyle(IslandStyle.secondaryText)
                    .lineLimit(2)
                Spacer(minLength: 0)
                IslandButton("Allow", role: .primary, fontSize: 11.5) { translator.openAccessibilitySettings() }
            }
        }
    }

    // MARK: Result

    @ViewBuilder
    private var resultArea: some View {
        switch translator.phase {
        case .idle:
            EmptyView()
        case .loading:
            IslandCard {
                HStack(spacing: 8) {
                    IslandLanguageChips(source: translator.sourceLabel, target: translator.targetLabel)
                    IslandChip("TRANSLATING", color: IslandStyle.link)
                    ProgressView().controlSize(.small).scaleEffect(0.7)
                    Spacer(minLength: 0)
                }
            }
        case .failed(let message):
            IslandCard {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        IslandChip("ERROR", color: IslandStyle.danger)
                        IslandChip(translator.usedProvider.title.uppercased(), color: IslandStyle.inactive)
                        Spacer(minLength: 0)
                        IslandButton("Retry", role: .secondary, systemImage: "arrow.clockwise", fontSize: 11) {
                            translator.translate()
                        }
                    }
                    Text(message)
                        .font(IslandStyle.mono(11.5))
                        .foregroundStyle(IslandStyle.secondaryText)
                        .lineLimit(3)
                        .textSelection(.enabled)
                }
            }
        case .done:
            ScrollView(.vertical, showsIndicators: false) {
                IslandTranslateResults()
            }
            .frame(maxHeight: Self.resultMaxHeight)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The translation, dictionary entry and explanation cards.
struct IslandTranslateResults: View {
    @ObservedObject private var translator = IslandTranslator.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if case .done(let text) = translator.phase { resultCard(text) }
            if let entry = translator.dictionary { dictionaryCard(entry) }
            if !translator.explanations.isEmpty || translator.explaining { explainCard }
        }
    }


    private func resultCard(_ text: String) -> some View {
        IslandCard {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    IslandLanguageChips(source: translator.sourceLabel, target: translator.targetLabel)
                    IslandChip(translator.usedProvider.title.uppercased(), color: IslandStyle.inactive)
                    Spacer(minLength: 0)
                    IslandIconButton("doc.on.doc", size: 11, help: "Copy translation") { translator.copyResult() }
                }
                Text(text)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(IslandStyle.primaryText)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func dictionaryCard(_ entry: DictionaryEntry) -> some View {
        IslandCard {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    IslandChip("DICT", color: IslandStyle.link)
                    Text(entry.word)
                        .font(IslandStyle.mono(13, weight: .bold))
                        .foregroundStyle(IslandStyle.primaryText)
                    ForEach(entry.phonetics, id: \.self) { p in
                        Text((p.region.isEmpty ? "" : p.region + " ") + p.text)
                            .font(IslandStyle.mono(11))
                            .foregroundStyle(IslandStyle.secondaryText)
                    }
                    Spacer(minLength: 0)
                }
                ForEach(entry.senses) { sense in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(sense.pos)
                            .font(IslandStyle.mono(11, weight: .bold))
                            .foregroundStyle(IslandStyle.warning)
                            .frame(width: 38, alignment: .leading)
                        VStack(alignment: .leading, spacing: 1) {
                            ForEach(Array(sense.definitions.enumerated()), id: \.offset) { i, def in
                                Text(i < sense.translated.count ? sense.translated[i] : def)
                                    .font(.system(size: 12))
                                    .foregroundStyle(IslandStyle.primaryText.opacity(0.9))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
            .textSelection(.enabled)
        }
    }

    private var explainCard: some View {
        IslandCard {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    IslandChip("EXPLAIN", color: IslandStyle.accent)
                    if translator.explaining {
                        ProgressView().controlSize(.small).scaleEffect(0.6)
                    }
                    Spacer(minLength: 0)
                }
                ForEach(translator.explanations) { item in
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(item.term)
                                .font(IslandStyle.mono(12, weight: .bold))
                                .foregroundStyle(IslandStyle.primaryText)
                            if !item.reading.isEmpty {
                                Text(item.reading)
                                    .font(IslandStyle.mono(11))
                                    .foregroundStyle(IslandStyle.secondaryText)
                            }
                        }
                        Text(item.meaning)
                            .font(.system(size: 12))
                            .foregroundStyle(IslandStyle.primaryText.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .textSelection(.enabled)
        }
    }
}

/// "EN → ZH".
struct IslandLanguageChips: View {
    let source: String
    let target: String
    var body: some View {
        HStack(spacing: 4) {
            IslandChip(source, color: IslandStyle.inactive)
            Image(systemName: "arrow.right")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(IslandStyle.tertiaryText)
            IslandChip(target, color: IslandStyle.accent)
        }
    }
}
