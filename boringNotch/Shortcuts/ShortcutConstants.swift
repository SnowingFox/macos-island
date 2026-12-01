//
//  Constants.swift
//  boringNotch
//
//  Created by Richard Kunkli on 16/08/2024.
//

import KeyboardShortcuts
import SwiftUI

extension KeyboardShortcuts.Name {
    static let clipboardHistoryPanel = Self("clipboardHistoryPanel", default: .init(.c, modifiers: [.shift, .command]))
    static let decreaseBacklight = Self("decreaseBacklight", default: .init(.f1, modifiers: [.command]))
    static let increaseBacklight = Self("increaseBacklight", default: .init(.f2, modifiers: [.command]))
    static let toggleSneakPeek = Self("toggleSneakPeek", default: .init(.h, modifiers: [.command, .shift]))
    static let toggleNotchOpen = Self("toggleNotchOpen", default: .init(.i, modifiers: [.command, .shift]))
    // island: ⌘T, as the user asked. It shadows "New Tab" in every app while registered; changeable in Settings → Translate.
    static let translateSelection = Self("translateSelection", default: .init(.t, modifiers: [.command]))
    static let openTodoList = Self("openTodoList", default: .init(.t, modifiers: [.function]))
    static let openInspiration = Self("openInspiration", default: .init(.i, modifiers: [.function]))
}
