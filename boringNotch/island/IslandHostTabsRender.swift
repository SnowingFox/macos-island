//
//  IslandHostTabsRender.swift
//  Island
//
//  `Island --render-host-tabs <dir>` writes PNGs of the host tabs inside the
//  expanded panel's chrome and exits, without starting the island. For
//  checking the look without launching a second island next to a running one.
//

import AppKit
import CodeIsland
import SwiftUI

@MainActor
enum IslandHostTabsRender {
    /// Renders and exits when the launch argument is present.
    static func runIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "--render-host-tabs"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        IslandHostTabs.install()

        // Sample now-playing state (in memory only).
        let music = MusicManager.shared
        music.songTitle = "Dreams"
        music.artistName = "Fleetwood Mac"
        music.album = "Rumours"
        music.isPlayerIdle = false
        music.isPlaying = true
        music.songDuration = 257
        music.elapsedTime = 96

        write(CodeIslandHost.previewPanel(selecting: "music"), to: dir.appendingPathComponent("tab-music.png"))
        write(CodeIslandHost.previewPanel(selecting: "todo"), to: dir.appendingPathComponent("tab-todo.png"))
        write(CodeIslandHost.previewPanel(selecting: "today"), to: dir.appendingPathComponent("tab-today.png"))
        write(CodeIslandHost.previewPanel(selecting: "agents"), to: dir.appendingPathComponent("tab-strip-agents.png"))

        // Translate tab states (in memory only).
        let translator = IslandTranslator.shared
        for sample in ["empty", "loading", "result", "error", "accessibility"] {
            translator.applyRenderSample(sample)
            write(CodeIslandHost.previewPanel(selecting: IslandTranslator.tabID),
                  to: dir.appendingPathComponent("tab-translate-\(sample).png"))
        }
        // Scroll views render blank offscreen: the result cards on their own.
        translator.applyRenderSample("result")
        write(IslandTranslateResults().padding(10).frame(width: 580).background(Color.black)
                .environment(\.colorScheme, .dark),
              to: dir.appendingPathComponent("translate-results.png"))
        translator.needsAccessibility = false
        translator.clear()

        // Sample todo rows (not saved).
        let now = Date()
        func item(_ text: String, done: Bool = false, due: Date) -> TodoItem {
            var t = TodoItem(text: text, dueDate: due)
            t.isCompleted = done
            return t
        }
        let rows = VStack(alignment: .leading, spacing: 4) {
            IslandSectionHeader("Overdue (1)")
            IslandTodoRow(item: item("Reply to the design review", due: now.addingTimeInterval(-86_400)), overdue: true)
            IslandSectionHeader("Today (2)")
            IslandTodoRow(item: item("Ship Island 0.1 to goofy", due: now), overdue: false)
            IslandTodoRow(item: item("Rename module to Island", done: true, due: now), overdue: false)
        }
        .padding(10)
        .frame(width: 568)
        .background(Color.black)
        .environment(\.colorScheme, .dark)
        write(rows, to: dir.appendingPathComponent("todo-rows.png"))

        // Collapsed accessory, left and right wings around a notch gap.
        let bar = HStack(spacing: 0) {
            IslandNowPlayingArt().padding(.leading, 6)
            Spacer()
            IslandNowPlayingIndicator().padding(.trailing, 6)
        }
        .frame(width: 270, height: 32)
        .background(UnevenRoundedRectangle(bottomLeadingRadius: 12, bottomTrailingRadius: 12).fill(.black))
        write(bar, to: dir.appendingPathComponent("collapsed-now-playing.png"))

        print("rendered host tabs to \(dir.path)")
        exit(0)
    }

    private static func write<V: View>(_ view: V, to url: URL) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            print("render failed: \(url.lastPathComponent)")
            return
        }
        try? png.write(to: url)
    }
}
