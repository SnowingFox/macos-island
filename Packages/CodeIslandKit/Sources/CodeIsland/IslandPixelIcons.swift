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

    /// A terminal window with a `>_` prompt.
    static let agents = [
        "XXXXXXXXXXX",
        "XXXXXXXXXXX",
        "X.........X",
        "X.X.......X",
        "X..X......X",
        "X...X.....X",
        "X..X......X",
        "X.X..XXX..X",
        "X.........X",
        "X.........X",
        "XXXXXXXXXXX",
    ]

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
struct PixelIconShape: Shape {
    let rows: [String]

    func path(in rect: CGRect) -> Path {
        let unit = PixelIconPathCache.unitPath(rows)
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
    nonisolated(unsafe) private static var paths: [[String]: Path] = [:]

    /// The bitmap's filled cells as 1×1 rects, merged per row run.
    static func unitPath(_ rows: [String]) -> Path {
        lock.lock()
        defer { lock.unlock() }
        if let hit = paths[rows] { return hit }
        var path = Path()
        for (y, row) in rows.enumerated() {
            var runStart: Int?
            let chars = Array(row)
            for x in 0...chars.count {
                let filled = x < chars.count && chars[x] != "." && chars[x] != " "
                if filled, runStart == nil { runStart = x }
                if !filled, let start = runStart {
                    path.addRect(CGRect(x: CGFloat(start), y: CGFloat(y), width: CGFloat(x - start), height: 1))
                    runStart = nil
                }
            }
        }
        paths[rows] = path
        return path
    }
}

/// A tab icon: the pixel bitmap when there is one, the SF Symbol otherwise.
struct IslandTabIcon: View {
    let pixelRows: [String]?
    let systemImage: String
    let color: Color
    /// Points per cell. 1.5 is three device pixels at 2×, so cells land on
    /// whole pixels and adjacent cells don't seam.
    var cell: CGFloat = 1.5

    var body: some View {
        if let pixelRows {
            let side = cell * CGFloat(IslandPixelIcons.gridSize)
            PixelIconShape(rows: pixelRows)
                .fill(color)
                .frame(width: side, height: side)
        } else {
            Image(systemName: systemImage)
                .font(.system(size: 11))
                .foregroundStyle(color)
        }
    }
}
