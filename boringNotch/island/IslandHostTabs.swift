//
//  IslandHostTabs.swift
//  Island
//
//  Registers Island's own tabs (music, todo, calendar) in CodeIsland's
//  expanded panel and the now-playing accessory on the collapsed bar.
//

import AppKit
import CodeIsland
import Combine
import Defaults
import KeyboardShortcuts
import SwiftUI

@MainActor
enum IslandHostTabs {
    /// Call once, before `CodeIslandHost.start()`.
    static func install() {
        CodeIslandHost.hostTabs = [
            IslandHostTab(id: "music", title: "Music", systemImage: "music.note") {
                AnyView(IslandMusicTab())
            },
            IslandHostTab(id: "todo", title: "Todo", systemImage: "checklist") {
                AnyView(IslandTodoTab())
            },
            IslandHostTab(id: "today", title: "Today", systemImage: "calendar") {
                AnyView(IslandTodayTab())
            },
            IslandHostTab(id: IslandTranslator.tabID, title: "Translate", systemImage: "character.bubble") {
                AnyView(IslandTranslateTab())
            },
        ]
        let state = CodeIslandHost.state
        state.shouldHoldOpen = { IslandHostFocus.shared.isEditing }
        state.accessoryLeading = { AnyView(IslandNowPlayingArt()) }
        state.accessoryTrailing = { AnyView(IslandNowPlayingIndicator()) }
        IslandNowPlaying.shared.start()
        // A disabled translation must not keep the hotkey (⌘T by default)
        // registered: it would still be taken from every other app.
        translateToggle = Defaults.publisher(.enableTranslation, options: [.initial])
            .map(\.newValue)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { enabled in
                if enabled { KeyboardShortcuts.enable(.translateSelection) } else { KeyboardShortcuts.disable(.translateSelection) }
            }
    }

    private static var translateToggle: AnyCancellable?
}

/// Whether a text field in a host tab has focus; keeps the panel open.
@MainActor
final class IslandHostFocus {
    static let shared = IslandHostFocus()
    var isEditing = false
}

/// The few now-playing facts the collapsed bar needs, republished only when
/// they change. MusicManager publishes elapsed time and more on every
/// playback update; observing it directly would redraw the bar each time.
@MainActor
final class IslandNowPlaying: ObservableObject {
    static let shared = IslandNowPlaying()

    @Published private(set) var isPlaying = false
    @Published private(set) var art: NSImage?
    @Published private(set) var title = ""
    @Published private(set) var tint: Color = .white

    private var cancellables: Set<AnyCancellable> = []

    func start() {
        guard cancellables.isEmpty else { return }
        let music = MusicManager.shared
        music.$isPlaying
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] playing in
                self?.isPlaying = playing
                CodeIslandHost.state.accessoryActive = playing
            }
            .store(in: &cancellables)
        music.$albumArt
            .removeDuplicates { $0 === $1 }
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.art = $0 }
            .store(in: &cancellables)
        music.$songTitle
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.title = $0 }
            .store(in: &cancellables)
        music.$avgColor
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.tint = Color(nsColor: $0) }
            .store(in: &cancellables)
    }
}

/// Collapsed bar, left of the notch: the album art.
struct IslandNowPlayingArt: View {
    @ObservedObject private var nowPlaying = IslandNowPlaying.shared

    var body: some View {
        Group {
            if let art = nowPlaying.art {
                Image(nsImage: art)
                    .resizable()
                    .interpolation(.medium)
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.white.opacity(0.1))
            }
        }
        .frame(width: 22, height: 22)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .help(nowPlaying.title)
    }
}

/// Collapsed bar, right of the notch: a still waveform in the art's colour.
/// Deliberately not animated: a repeating symbol effect lays the bar out on
/// every display frame.
struct IslandNowPlayingIndicator: View {
    @ObservedObject private var nowPlaying = IslandNowPlaying.shared

    var body: some View {
        Image(systemName: "waveform")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(nowPlaying.tint.opacity(0.9))
            .frame(width: 22, height: 22)
    }
}
