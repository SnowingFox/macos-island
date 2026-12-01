import AppKit
import SwiftUI

// island: host tabs (music, todo, …) inside CodeIsland's expanded panel, and
// the CodeIsland look exported for the host's views. Kept in its own file so
// the vendored sources need only a few `// island:` hook points.

/// What the host shows in the panel besides the agents: which tab is
/// selected, whether a collapsed-bar accessory (now playing) is live, and
/// whether something in a tab (a focused text field) must keep the panel open.
@MainActor
public final class IslandHostState: ObservableObject {
    /// `IslandHostState.agentsTabId`, or the id of one of `CodeIslandHost.hostTabs`.
    @Published public var selectedTabId: String = IslandHostState.agentsTabId
    /// The host's collapsed-bar accessory has something to show. It only
    /// replaces the wings while no agent is working.
    @Published public var accessoryActive = false
    /// Which way the last tab change went (1: to the right), for the content
    /// slide. Set before `selectedTabId` changes.
    var tabDirection: CGFloat = 1
    /// True for the length of a tab change, so the content slides sideways
    /// then and keeps the panel's own open transition otherwise.
    var isSwitchingTabs = false
    /// True while the panel must not collapse on mouse-out or an outside click.
    public var shouldHoldOpen: () -> Bool = { false }
    /// Collapsed-bar accessory views, left and right of the notch.
    public var accessoryLeading: (() -> AnyView)?
    public var accessoryTrailing: (() -> AnyView)?

    public nonisolated static let agentsTabId = "agents"

    init() {}

    var hasHostTabs: Bool { !CodeIslandHost.hostTabs.isEmpty }

    var selectedHostTab: IslandHostTab? {
        guard selectedTabId != Self.agentsTabId else { return nil }
        return CodeIslandHost.hostTabs.first { $0.id == selectedTabId }
    }
}

extension CodeIslandHost {
    /// Shared host state. Configure it before `start()`.
    public static let state = IslandHostState()

    /// island: expands the panel on a host tab, the way the toggle shortcut
    /// opens it (e.g. "Translate selection"). An approval or question card on
    /// screen keeps priority; the tab is selected for when it is answered.
    /// The panel isn't made key: keystrokes stay with the frontmost app until
    /// the user clicks into the island.
    public static func show(tab id: String) {
        state.selectedTabId = id
        guard let delegate = AppDelegate.current else { return }
        let appState = delegate.appState
        switch appState.surface {
        case .approvalCard, .questionCard:
            break
        case .sessionList:
            break
        case .collapsed, .completionCard:
            withAnimation(NotchAnimation.open) {
                appState.cancelCompletionQueue()
                appState.surface = .sessionList
            }
        }
        delegate.panelController?.bringIslandIntoSight()
    }
}

// MARK: - Tab strip (expanded panel header)

/// AGENTS | MUSIC | TODO … in the expanded header, beside the logo, where
/// CodeIsland's session grouping tabs sit without host tabs. Icons, with a
/// highlight that slides to the selected tab; names in the tooltips.
struct IslandHostTabStrip: View {
    @ObservedObject var state: IslandHostState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered: String?
    @Namespace private var selection

    private struct Item: Identifiable { let id: String; let icon: String; let pixels: [String]?; let help: String }

    private var items: [Item] {
        [Item(id: IslandHostState.agentsTabId, icon: "terminal",
              pixels: IslandPixelIcons.agents, help: "Agents")]
            + CodeIslandHost.hostTabs.map {
                Item(id: $0.id, icon: $0.systemImage,
                     pixels: $0.pixelIcon ?? IslandPixelIcons.byTabId[$0.id], help: $0.title)
            }
    }

    static let tabSpring = Animation.spring(response: 0.32, dampingFraction: 0.86)

    var body: some View {
        let layout = SessionGroupingTabsLayout.self
        HStack(spacing: 1) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let selected = state.selectedTabId == item.id
                Button {
                    guard !selected else { return }
                    let from = items.firstIndex { $0.id == state.selectedTabId } ?? 0
                    state.tabDirection = index >= from ? 1 : -1
                    state.isSwitchingTabs = true
                    withAnimation(reduceMotion ? nil : Self.tabSpring) {
                        state.selectedTabId = item.id
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        state.isSwitchingTabs = false
                    }
                } label: {
                    IslandTabIcon(
                        pixelRows: item.pixels,
                        systemImage: item.icon,
                        color: selected ? IslandStyle.accent
                            : .white.opacity(hovered == item.id ? 0.7 : 0.45),
                        selected: selected || hovered == item.id
                    )
                        .frame(width: 19, height: layout.stripHeight)
                        .background {
                            if selected {
                                // Square, like the pixel strips around it.
                                Rectangle()
                                    .fill(.white.opacity(0.12))
                                    .matchedGeometryEffect(id: "selected", in: selection)
                            }
                        }
                        .frame(height: layout.hitHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 ? item.id : (hovered == item.id ? nil : hovered) }
                .help(item.help)
                .accessibilityLabel(item.help)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .background(Rectangle().fill(.white.opacity(0.05)).frame(height: layout.stripHeight))
        .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 1).frame(height: layout.stripHeight))
    }
}

/// Slides a tab's content in from the side it was picked on, cross-fading.
struct IslandTabSwitchTransition {
    /// The tab slide during a tab change, CodeIsland's own transition otherwise.
    @MainActor
    static func transition(for state: IslandHostState) -> AnyTransition {
        state.isSwitchingTabs
            ? transition(direction: state.tabDirection)
            : .blurFade.combined(with: .move(edge: .top))
    }

    static func transition(direction: CGFloat) -> AnyTransition {
        .asymmetric(
            insertion: .offset(x: 14 * direction).combined(with: .opacity),
            removal: .offset(x: -14 * direction).combined(with: .opacity)
        )
    }
}

/// The selected host tab's content at the panel's content width. Built only
/// while its tab is selected and the panel is expanded.
struct IslandHostTabContent: View {
    let tab: IslandHostTab
    var body: some View {
        tab.content()
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .top)
            .environment(\.colorScheme, .dark)
            .id(tab.id)
    }
}

// MARK: - CodeIsland look, for host views

/// Colours and fonts of CodeIsland's panel.
public enum IslandStyle {
    /// Selected tab, working status.
    public static let accent = Color(red: 0.3, green: 0.85, blue: 0.4)
    /// ≈7:1 on black.
    public static let inactive = Color.white.opacity(0.62)
    public static let primaryText = Color.white.opacity(0.9)
    public static let secondaryText = Color.white.opacity(0.55)
    public static let tertiaryText = Color.white.opacity(0.4)
    public static let link = NotchCardPalette.link
    public static let warning = Color(red: 1.0, green: 0.7, blue: 0.28)
    public static let danger = NotchCardPalette.deny
    public static let cardFill = Color.white.opacity(0.05)
    public static let cardFillHover = Color.white.opacity(0.10)
    /// Content width inside the expanded panel (620pt window, 12pt margins).
    public static let contentWidth: CGFloat = 596

    public static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

/// The 5×7 pixel font of CodeIsland's tabs. Latin capitals, digits, `/ -`.
public struct IslandPixelText: View {
    let text: String
    let color: Color
    let pixelSize: CGFloat
    public init(_ text: String, color: Color = IslandStyle.inactive, pixelSize: CGFloat = 1.3) {
        self.text = text
        self.color = color
        self.pixelSize = pixelSize
    }
    public var body: some View { PixelText(text: text, color: color, pixelSize: pixelSize) }
}

/// A session-card-like container: 5% white, 10pt corners, hover lift.
public struct IslandCard<Content: View>: View {
    let content: Content
    var padding: EdgeInsets
    var hoverable: Bool
    @State private var hovering = false

    public init(padding: EdgeInsets = EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14),
                hoverable: Bool = false,
                @ViewBuilder content: () -> Content) {
        self.content = content()
        self.padding = padding
        self.hoverable = hoverable
    }

    public var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(hovering ? IslandStyle.cardFillHover : IslandStyle.cardFill)
            )
            .onHover { h in
                guard hoverable else { return }
                withAnimation(NotchAnimation.micro) { hovering = h }
            }
    }
}

/// Small coloured caps chip, like a session's WORKING / DONE status.
public struct IslandChip: View {
    let text: String
    let color: Color
    public init(_ text: String, color: Color) {
        self.text = text
        self.color = color
    }
    public var body: some View {
        Text(text)
            .font(IslandStyle.mono(9.5, weight: .bold))
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4).fill(color.opacity(0.15)))
    }
}

/// Section header like the session list's group headers ("Claude (3)").
public struct IslandSectionHeader: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text)
            .font(IslandStyle.mono(11, weight: .medium))
            .foregroundStyle(.white.opacity(0.5))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.top, 4)
    }
}

/// Card buttons with the approval card's roles and colours.
public struct IslandButton: View {
    public enum Role { case primary, destructive, secondary, quiet }

    let label: String
    let role: Role
    var systemImage: String?
    var fontSize: CGFloat
    let action: () -> Void
    @State private var hovering = false

    public init(_ label: String, role: Role = .secondary, systemImage: String? = nil,
                fontSize: CGFloat = 12, action: @escaping () -> Void) {
        self.label = label
        self.role = role
        self.systemImage = systemImage
        self.fontSize = fontSize
        self.action = action
    }

    private var foreground: Color {
        switch role {
        case .primary: return .white
        case .destructive: return NotchCardPalette.deny
        case .secondary: return .white.opacity(0.85)
        case .quiet: return .white.opacity(hovering ? 0.85 : 0.6)
        }
    }
    private var fill: Color {
        switch role {
        case .primary: return hovering ? NotchCardPalette.allowFillHover : NotchCardPalette.allowFill
        case .destructive: return NotchCardPalette.deny.opacity(hovering ? 0.14 : 0)
        case .secondary: return .white.opacity(hovering ? 0.10 : 0.03)
        case .quiet: return .white.opacity(hovering ? 0.07 : 0)
        }
    }
    private var stroke: Color {
        switch role {
        case .primary, .quiet: return .clear
        case .destructive: return NotchCardPalette.deny.opacity(hovering ? 0.9 : 0.7)
        case .secondary: return .white.opacity(hovering ? 0.4 : 0.28)
        }
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: fontSize - 1, weight: .semibold))
                }
                if !label.isEmpty {
                    Text(label)
                        .font(.system(size: fontSize, weight: role == .quiet ? .medium : .semibold))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, label.isEmpty ? 8 : (role == .quiet ? 8 : 11))
            .padding(.vertical, 5)
            .frame(minHeight: 26)
            .background(RoundedRectangle(cornerRadius: 6).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(stroke, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(NotchAnimation.micro) { hovering = h } }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Icon-only control in the header buttons' style (mute, settings).
public struct IslandIconButton: View {
    let systemImage: String
    var size: CGFloat
    var tint: Color
    let help: String
    let action: () -> Void
    @State private var hovering = false

    public init(_ systemImage: String, size: CGFloat = 13, tint: Color = .white,
                help: String = "", action: @escaping () -> Void) {
        self.systemImage = systemImage
        self.size = size
        self.tint = tint
        self.help = help
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint.opacity(hovering ? 1 : 0.8))
                .frame(width: size * 2.4, height: size * 2.4)
                .background(Circle().fill(.white.opacity(hovering ? 0.12 : 0.06)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(NotchAnimation.micro) { hovering = h } }
        .help(help)
        .accessibilityLabel(help)
    }
}

extension CodeIslandHost {
    /// The expanded panel's chrome around a host tab, for offscreen renders
    /// (`Island --render-host-tabs <dir>`): header band, divider, tab strip,
    /// content, on the panel's black shape.
    public static func previewPanel(selecting tabId: String, width: CGFloat = 580) -> some View {
        state.selectedTabId = tabId
        return VStack(spacing: 0) {
            HStack {
                AppLogoView(size: 36, showBackground: false)
                Spacer()
            }
            .padding(.horizontal, 6)
            .frame(height: 32)
            Rectangle()
                .fill(.white.opacity(0.15))
                .frame(height: 0.5)
                .padding(.horizontal, 12)
            IslandHostTabStrip(state: state)
            if let tab = state.selectedHostTab {
                IslandHostTabContent(tab: tab)
            }
        }
        .padding(.bottom, 10)
        .frame(width: width)
        .background(
            UnevenRoundedRectangle(bottomLeadingRadius: 24, bottomTrailingRadius: 24, style: .continuous)
                .fill(.black)
        )
        .environment(\.colorScheme, .dark)
    }
}

/// Collapsed-bar accessory in place of the wings (now playing), shown while
/// the host says it is live and no agent is working.
struct IslandHostAccessoryWing: View {
    let content: () -> AnyView
    let leading: Bool
    var body: some View {
        content()
            .padding(leading ? .leading : .trailing, 6)
            .transition(.opacity)
    }
}
