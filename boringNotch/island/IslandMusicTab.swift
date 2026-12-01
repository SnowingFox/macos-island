//
//  IslandMusicTab.swift
//  Island
//
//  Now playing in CodeIsland's style: one card, art, title, a progress bar
//  that only ticks while the tab is on screen and music plays, controls.
//

import AppKit
import CodeIsland
import SwiftUI

struct IslandMusicTab: View {
    @ObservedObject private var music = MusicManager.shared

    private var hasTrack: Bool { !music.isPlayerIdle || music.isPlaying }

    var body: some View {
        VStack(spacing: 6) {
            if hasTrack {
                nowPlayingCard
            } else {
                IslandCard {
                    HStack(spacing: 10) {
                        IslandChip("IDLE", color: IslandStyle.inactive)
                        Text("Nothing playing")
                            .font(IslandStyle.mono(12))
                            .foregroundStyle(IslandStyle.secondaryText)
                        Spacer()
                        IslandButton("Open player", role: .secondary, systemImage: "arrow.up.forward.app") {
                            music.openMusicApp()
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var nowPlayingCard: some View {
        IslandCard(padding: EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 14)) {
            HStack(alignment: .top, spacing: 14) {
                Image(nsImage: music.albumArt)
                    .resizable()
                    .interpolation(.medium)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 78, height: 78)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.08), lineWidth: 1))
                    .overlay(alignment: .bottomTrailing) {
                        IslandSourceAppBadge(
                            icon: music.usingAppIconForArtwork ? nil : IslandNowPlaying.shared.icon(for: music.bundleIdentifier),
                            size: 18, inset: 4
                        )
                    }
                    .onTapGesture { music.openMusicApp() }
                    .help("Open player")

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        IslandChip(music.isPlaying ? "PLAYING" : "PAUSED",
                                   color: music.isPlaying ? IslandStyle.accent : IslandStyle.inactive)
                        Text(music.songTitle)
                            .font(.system(size: 14, weight: .bold, design: .monospaced))
                            .foregroundStyle(IslandStyle.primaryText)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Text([music.artistName, music.album].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(IslandStyle.mono(11.5))
                        .foregroundStyle(IslandStyle.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    IslandMusicProgress(music: music)

                    HStack(spacing: 6) {
                        IslandIconButton(music.isShuffled ? "shuffle.circle.fill" : "shuffle", size: 11,
                                         tint: music.isShuffled ? IslandStyle.accent : .white,
                                         help: "Shuffle") { music.toggleShuffle() }
                        IslandIconButton("backward.fill", size: 12, help: "Previous") { music.previousTrack() }
                        IslandButton(music.isPlaying ? "Pause" : "Play", role: .primary,
                                     systemImage: music.isPlaying ? "pause.fill" : "play.fill") {
                            music.togglePlay()
                        }
                        IslandIconButton("forward.fill", size: 12, help: "Next") { music.nextTrack() }
                        IslandIconButton(repeatSymbol, size: 11,
                                         tint: music.repeatMode == .off ? .white : IslandStyle.accent,
                                         help: "Repeat") { music.toggleRepeat() }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private var repeatSymbol: String {
        switch music.repeatMode {
        case .one: return "repeat.1"
        case .all: return "repeat.circle.fill"
        case .off: return "repeat"
        }
    }
}

/// Elapsed / duration with a thin bar. Redraws once a second, and only
/// while playing; a paused track draws once.
private struct IslandMusicProgress: View {
    @ObservedObject var music: MusicManager

    var body: some View {
        if music.isPlaying {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                bar(at: music.estimatedPlaybackPosition(at: context.date))
            }
        } else {
            bar(at: music.elapsedTime)
        }
    }

    private func bar(at position: TimeInterval) -> some View {
        let duration = max(music.songDuration, 0)
        let fraction = duration > 0 ? min(max(position / duration, 0), 1) : 0
        return HStack(spacing: 8) {
            Text(Self.format(position))
                .font(IslandStyle.mono(10))
                .foregroundStyle(IslandStyle.tertiaryText)
                .monospacedDigit()
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.12))
                    Capsule().fill(IslandStyle.accent.opacity(0.85))
                        .frame(width: geo.size.width * fraction)
                }
            }
            .frame(height: 3)
            Text(Self.format(duration))
                .font(IslandStyle.mono(10))
                .foregroundStyle(IslandStyle.tertiaryText)
                .monospacedDigit()
        }
        .frame(height: 14)
    }

    private static func format(_ t: TimeInterval) -> String {
        guard t.isFinite, t > 0 else { return "0:00" }
        let s = Int(t)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
