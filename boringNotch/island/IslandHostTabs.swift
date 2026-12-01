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
    /// Icon of the app that is playing (汽水音乐, Spotify, Music, a browser…),
    /// or nil when the artwork already is that icon.
    @Published private(set) var sourceIcon: NSImage?

    private var cancellables: Set<AnyCancellable> = []
    private var iconCache: [String: NSImage] = [:]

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
        music.$bundleIdentifier
            .combineLatest(music.$usingAppIconForArtwork)
            .removeDuplicates { $0 == $1 }
            .receive(on: RunLoop.main)
            .sink { [weak self] bundleID, artIsAppIcon in
                self?.sourceIcon = artIsAppIcon ? nil : self?.icon(for: bundleID)
            }
            .store(in: &cancellables)
    }

    func icon(for bundleID: String?) -> NSImage? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        if let cached = iconCache[bundleID] { return cached }
        let icon = AppIconAsNSImage(for: bundleID)
        iconCache[bundleID] = icon
        return icon
    }
}

/// The playing app's icon in the bottom-right corner of the artwork, as
/// boringNotch's home view shows it.
struct IslandSourceAppBadge: View {
    let icon: NSImage?
    var size: CGFloat
    var inset: CGFloat

    var body: some View {
        if let icon {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
                .shadow(color: .black.opacity(0.5), radius: 1.5, y: 0.5)
                .padding(inset)
                .accessibilityHidden(true)
        }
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
        // Overlaid after the clip so the badge can sit on the corner.
        .overlay(alignment: .bottomTrailing) {
            IslandSourceAppBadge(icon: nowPlaying.sourceIcon, size: 10, inset: -2)
        }
        .help(nowPlaying.title)
    }
}

/// Collapsed bar, right of the notch: boringNotch's bouncing spectrum,
/// filled with the artwork's average colour (Settings › Media › colored
/// spectrogram), white otherwise. The bars are Core Animation layers, so
/// they move without SwiftUI laying the bar out each frame.
struct IslandNowPlayingIndicator: View {
    @ObservedObject private var nowPlaying = IslandNowPlaying.shared
    @Default(.coloredSpectrogram) private var coloredSpectrogram

    var body: some View {
        Rectangle()
            .fill(coloredSpectrogram ? AnyShapeStyle(nowPlaying.tint.gradient) : AnyShapeStyle(Color.white))
            .frame(width: 22, height: 22)
            .mask {
                AudioSpectrumView(isPlaying: .constant(nowPlaying.isPlaying))
                    .frame(width: 16, height: 12)
            }
            .accessibilityLabel(nowPlaying.isPlaying ? "Playing" : "Paused")
    }
}
