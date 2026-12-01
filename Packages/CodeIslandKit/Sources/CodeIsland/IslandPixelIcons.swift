import SwiftUI

// island: pixel-art icons for the panel's top-level tabs, drawn like the
// mascots and PixelText. Each icon is 11×11 cells, `X` filled, `.` empty.
// Edit the rows to change an icon; a host tab can bring its own
// (`IslandHostTab.pixelIcon`), and any tab without one falls back to its
// SF Symbol.

enum IslandPixelIcons {
    static let gridSize = 11

    /// Built-in icons by tab id.
    static let byTabId: [String: [String]] = [
        IslandHostState.agentsTabId: agents,
        "music": music,
        "todo": todo,
        "today": today,
        "translate": translate,
    ]

    /// Clawd, Claude Code's mascot (PixelCharacterView), standing still:
    /// `O` body, `K` eyes. Drawn in colour; the other icons are one colour.
    static let agents = [
        "...........",
        "...........",
        ".OOOOOOOOO.",
        ".OOOOOOOOO.",
        "OOOKOOOKOOO",
        "OOOKOOOKOOO",
        ".OOOOOOOOO.",
        ".OOOOOOOOO.",
        "..O.O.O.O..",
        "..O.O.O.O..",
        "...........",
    ]

    /// Clawd's colours (ClawdView).
    static let clawdBody = Color(red: 0xDE / 255.0, green: 0x88 / 255.0, blue: 0x6D / 255.0)
    static let clawdEyes = Color.black

    /// An eighth note.
    static let music = [
        ".....XX....",
        ".....XXX...",
        ".....X.XX..",
        ".....X..XX.",
        ".....X...X.",
        ".....X.....",
        ".....X.....",
        "..XXXX.....",
        ".XXXXX.....",
        ".XXXXX.....",
        "..XXX......",
    ]

    /// Two checkboxes with lines, the first one ticked.
    static let todo = [
        "XXXXX......",
        "X...X......",
        "X.X.X.XXXXX",
        "X...X......",
        "XXXXX......",
        "...........",
        "XXXXX......",
        "X...X......",
        "X...X.XXXXX",
        "X...X......",
        "XXXXX......",
    ]

    /// A calendar page: rings, header bar, a grid of dates, today marked.
    static let today = [
        ".XX.....XX.",
        "XXXXXXXXXXX",
        "XXXXXXXXXXX",
        "X.........X",
        "X.X.X.X.X.X",
        "X.........X",
        "X.X.X.X.X.X",
        "X.........X",
        "X.X.X.XXX.X",
        "X.........X",
        "XXXXXXXXXXX",
    ]

    /// "文A".
    static let translate = [
        "..X........",
        "XXXXX......",
        ".X.X.......",
        ".X.X....X..",
        "..X....X.X.",
        ".X.X..X...X",
        "X...X.XXXXX",
        "......X...X",
        "......X...X",
        "...........",
        "...........",
    ]
}

/// A pixel bitmap as one path of whole cells, scaled to the frame.
/// `only`: just the cells drawn with that character (multi-colour icons).
/// island: public so host tabs can draw their own pixel icons the same way.
public struct PixelIconShape: Shape {
    public let rows: [String]
    public var only: Character? = nil

    public init(rows: [String], only: Character? = nil) {
        self.rows = rows
        self.only = only
    }

    public func path(in rect: CGRect) -> Path {
        let unit = PixelIconPathCache.unitPath(rows, only: only)
        let cols = CGFloat(rows.map(\.count).max() ?? 1)
        let count = CGFloat(max(rows.count, 1))
        let cell = min(rect.width / cols, rect.height / count)
        let size = CGSize(width: cell * cols, height: cell * count)
        let origin = CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2)
        return unit.applying(
            CGAffineTransform(translationX: origin.x, y: origin.y).scaledBy(x: cell, y: cell)
        )
    }
}

enum PixelIconPathCache {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var paths: [String: Path] = [:]

    /// The bitmap's filled cells (or only those drawn with `only`) as 1×1
    /// rects, merged per row run.
    static func unitPath(_ rows: [String], only: Character? = nil) -> Path {
        lock.lock()
        defer { lock.unlock() }
        let key = String(only ?? "*") + rows.joined(separator: "/")
        if let hit = paths[key] { return hit }
        var path = Path()
        for (y, row) in rows.enumerated() {
            var runStart: Int?
            let chars = Array(row)
            for x in 0...chars.count {
                let filled = x < chars.count && chars[x] != "." && chars[x] != " "
                    && (only == nil || chars[x] == only)
                if filled, runStart == nil { runStart = x }
                if !filled, let start = runStart {
                    path.addRect(CGRect(x: CGFloat(start), y: CGFloat(y), width: CGFloat(x - start), height: 1))
                    runStart = nil
                }
            }
        }
        paths[key] = path
        return path
    }
}

/// A tab icon: the pixel bitmap when there is one, the SF Symbol otherwise.
struct IslandTabIcon: View {
    let pixelRows: [String]?
    let systemImage: String
    let color: Color
    /// Colour icons (Clawd) keep their colours, dimmed when not selected.
    var selected = false
    /// Points per cell: 1 is two device pixels at 2×, so cells land on whole
    /// pixels and adjacent cells don't seam.
    var cell: CGFloat = 1

    var body: some View {
        if let pixelRows {
            let side = cell * CGFloat(IslandPixelIcons.gridSize)
            Group {
                if pixelRows.contains(where: { $0.contains("O") }) {
                    ZStack {
                        PixelIconShape(rows: pixelRows, only: "O").fill(IslandPixelIcons.clawdBody)
                        PixelIconShape(rows: pixelRows, only: "K").fill(IslandPixelIcons.clawdEyes)
                    }
                    .opacity(selected ? 1 : 0.55)
                } else {
                    PixelIconShape(rows: pixelRows).fill(color)
                }
            }
            .frame(width: side, height: side)
        } else {
            Image(systemName: systemImage)
                .font(.system(size: 11))
                .foregroundStyle(color)
        }
    }
}
