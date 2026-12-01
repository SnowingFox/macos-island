//
//  IslandTodoTab.swift
//  Island
//
//  The todo list in CodeIsland's style. Local todos stay in
//  TodoListManager; Lark tasks come from lark-cli (IslandTodoStore) when it
//  is installed and signed in, and are listed together by date.
//

import CodeIsland
import Defaults
import SwiftUI

struct IslandTodoTab: View {
    @ObservedObject private var todos = TodoListManager.shared
    @ObservedObject private var store = IslandTodoStore.shared
    @Default(.islandTodoSource) private var sourceRaw
    @Default(.islandTodoNewTarget) private var targetRaw
    @FocusState private var fieldFocused: Bool

    private static let listMaxHeight: CGFloat = 250

    var body: some View {
        VStack(spacing: 6) {
            inputRow
            statusRows
            let sections = IslandTodoMerge.sections(rows)
            if sections.isEmpty {
                IslandCard {
                    HStack(spacing: 8) {
                        IslandChip("EMPTY", color: IslandStyle.inactive)
                        Text(store.isRefreshing && store.showsLark
                             ? "Loading Lark tasks…"
                             : "No todos. Type one above and press Return.")
                            .font(IslandStyle.mono(11.5))
                            .foregroundStyle(IslandStyle.secondaryText)
                    }
                }
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(sections) { section in
                            IslandSectionHeader("\(section.title) (\(section.rows.count))")
                            ForEach(section.rows) { row in
                                IslandMergedTodoRow(row: row, overdue: section.isOverdue)
                            }
                        }
                    }
                    .padding(.bottom, 2)
                }
                .frame(maxHeight: Self.listMaxHeight)
                .fixedSize(horizontal: false, vertical: true)

                if store.showsLocal, todos.items.contains(where: \.isCompleted) {
                    HStack {
                        Spacer()
                        IslandButton("Clear completed", role: .quiet, systemImage: "trash", fontSize: 11) {
                            todos.clearCompleted()
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .onAppear { store.tabAppeared() }
        .onChange(of: fieldFocused) { _, focused in
            IslandHostFocus.shared.isEditing = focused
        }
        .onChange(of: sourceRaw) { _, _ in store.settingsChanged() }
        .onDisappear {
            store.tabDisappeared()
            IslandHostFocus.shared.isEditing = false
        }
    }

    /// Local todos and Lark tasks the settings say to list.
    private var rows: [IslandTodoRowModel] {
        var result: [IslandTodoRowModel] = []
        if store.showsLocal {
            result += (store.renderLocalItems ?? todos.items).map {
                IslandTodoRowModel(id: "local:\($0.id.uuidString)", source: .local, title: $0.text,
                                   done: $0.isCompleted, due: $0.dueDate, url: nil)
            }
        }
        if store.showsLark {
            result += store.larkTasks.map(IslandTodoMerge.row)
        }
        return result
    }

    // MARK: Input

    private var target: IslandTodoSource { _ = targetRaw; return store.newTarget }

    private var inputRow: some View {
        HStack(spacing: 8) {
            if store.showsLark && store.setting == .auto {
                IslandTodoTargetChips(target: target) { store.setNewTarget($0) }
            } else {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(IslandStyle.tertiaryText)
            }
            TextField(placeholder, text: $todos.inputText)
                .textFieldStyle(.plain)
                .font(IslandStyle.mono(12.5))
                .foregroundStyle(IslandStyle.primaryText)
                .focused($fieldFocused)
                .onSubmit(add)
            IslandButton(store.isCreating ? "Adding…" : "Add", role: .primary, fontSize: 11.5, action: add)
                .disabled(store.isCreating || todos.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.white.opacity(fieldFocused ? 0.09 : 0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(fieldFocused ? IslandStyle.accent.opacity(0.6) : .white.opacity(0.1), lineWidth: 1)
        )
    }

    private var placeholder: String {
        target == .lark ? "Add a Lark task for \(dueLabel)" : "Add a todo for \(dueLabel)"
    }

    private func add() {
        let text = todos.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if target == .lark {
            let due = todos.selectedDate ?? Calendar.current.startOfDay(for: Date())
            Task {
                if await store.create(title: text, due: due) { todos.inputText = "" }
            }
        } else {
            todos.addItem()
        }
    }

    private var dueLabel: String {
        guard let date = todos.selectedDate,
              !Calendar.current.isDateInToday(date) else { return "today" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    // MARK: Lark status

    @ViewBuilder
    private var statusRows: some View {
        if case .unavailable(let failure) = store.larkState, showsHint(for: failure) {
            IslandCard(padding: EdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 8)) {
                HStack(spacing: 8) {
                    IslandLarkIcon()
                    Text(failure == .notInstalled ? "Lark not connected: install lark-cli." : failure.message)
                        .font(IslandStyle.mono(11.5))
                        .foregroundStyle(IslandStyle.secondaryText)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    IslandButton("Retry", role: .quiet, fontSize: 11) {
                        Task { await store.refresh(force: true) }
                    }
                }
            }
        }
        if let error = store.callError {
            IslandCard(padding: EdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 8)) {
                HStack(spacing: 8) {
                    IslandChip("ERROR", color: IslandStyle.danger)
                    Text(error.message)
                        .font(IslandStyle.mono(11.5))
                        .foregroundStyle(IslandStyle.secondaryText)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    IslandButton("Retry", role: .quiet, fontSize: 11) {
                        Task { await store.refresh(force: true) }
                    }
                    IslandIconButton("xmark", size: 10, tint: .white.opacity(0.6)) { store.dismissError() }
                }
            }
        }
    }

    /// Auto mode stays quiet when lark-cli isn't installed at all: plenty of
    /// people don't use Lark. Signed out, or Lark-only mode, says so.
    private func showsHint(for failure: IslandLarkFailure) -> Bool {
        if failure == .notInstalled { return store.setting == .lark }
        return true
    }
}

/// LARK / LOCAL: where a new todo goes.
struct IslandTodoTargetChips: View {
    let target: IslandTodoSource
    let select: (IslandTodoSource) -> Void

    var body: some View {
        HStack(spacing: 0) {
            chip("LARK", .lark)
            chip("LOCAL", .local)
        }
        .background(Rectangle().fill(Color.white.opacity(0.04)))
        .overlay(Rectangle().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        .help("Where new todos go")
    }

    private func chip(_ label: String, _ value: IslandTodoSource) -> some View {
        let selected = target == value
        return Button { select(value) } label: {
            IslandPixelText(label, color: selected ? IslandStyle.accent : IslandStyle.inactive, pixelSize: 1.1)
                .padding(.horizontal, 5)
                .padding(.vertical, 4)
                .background(Rectangle().fill(selected ? Color.white.opacity(0.10) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(value == .lark ? "Add to Lark" : "Add locally")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Feishu's bird in pixels (teal wing, blue body, navy tail).
struct IslandLarkIcon: View {
    var cell: CGFloat = 1

    static let rows = [
        "...........",
        ".TTTTT.....",
        "..TTTTT....",
        "...TTTTT...",
        "....TTTT.NN",
        "B....TT.NNN",
        "BB......NN.",
        "BBB....NNN.",
        ".BBBB.NNN..",
        "..BBBBBBN..",
        "....BBBB...",
    ]
    static let teal = Color(red: 0x00 / 255.0, green: 0xD6 / 255.0, blue: 0xB9 / 255.0)
    static let blue = Color(red: 0x33 / 255.0, green: 0x70 / 255.0, blue: 0xFF / 255.0)
    static let navy = Color(red: 0x13 / 255.0, green: 0x3C / 255.0, blue: 0x9A / 255.0)

    var body: some View {
        let side = cell * 11
        ZStack {
            PixelIconShape(rows: Self.rows, only: "T").fill(Self.teal)
            PixelIconShape(rows: Self.rows, only: "B").fill(Self.blue)
            PixelIconShape(rows: Self.rows, only: "N").fill(Self.navy)
        }
        .frame(width: side, height: side)
        .accessibilityLabel("Lark task")
    }
}

/// A todo row from either source.
struct IslandMergedTodoRow: View {
    let row: IslandTodoRowModel
    let overdue: Bool
    @ObservedObject private var store = IslandTodoStore.shared
    @State private var hovering = false

    private var larkTask: IslandLarkTask? {
        guard row.source == .lark else { return nil }
        return store.larkTasks.first { "lark:\($0.guid)" == row.id }
    }

    private var localItem: TodoItem? {
        guard row.source == .local else { return nil }
        return TodoListManager.shared.items.first { "local:\($0.id.uuidString)" == row.id }
    }

    var body: some View {
        let busy = larkTask.map { store.busy.contains($0.guid) } ?? false
        HStack(spacing: 10) {
            Button(action: toggle) {
                Image(systemName: row.done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(row.done ? IslandStyle.accent : .white.opacity(0.55))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
                    .opacity(busy ? 0.4 : 1)
            }
            .buttonStyle(.plain)
            .disabled(busy)
            .help(row.done ? "Mark as not done" : "Mark as done")

            if let task = larkTask {
                Button { store.open(task) } label: {
                    IslandLarkIcon().frame(width: 16, height: 16).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(task.url == nil ? "Lark task" : "Open in Feishu")
            }

            Text(row.title)
                .font(IslandStyle.mono(12.5))
                .foregroundStyle(row.done ? IslandStyle.tertiaryText : IslandStyle.primaryText)
                .strikethrough(row.done, color: IslandStyle.tertiaryText)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            if overdue && !row.done {
                IslandChip("OVERDUE", color: IslandStyle.warning)
            }

            if let item = localItem {
                Button {
                    TodoListManager.shared.deleteItem(item)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(IslandStyle.danger.opacity(0.9))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(hovering ? 1 : 0)
                .help("Delete")
            } else if let task = larkTask, task.url != nil {
                Button { store.open(task) } label: {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(hovering ? 1 : 0)
                .help("Open in Feishu")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(hovering ? IslandStyle.cardFillHover : IslandStyle.cardFill)
        )
        .onHover { hovering = $0 }
    }

    private func toggle() {
        if let task = larkTask {
            Task { await store.setCompleted(task, !task.completed) }
        } else if let item = localItem {
            TodoListManager.shared.toggleItem(item)
        }
    }
}

/// The original local-only row, kept for the offscreen renders.
struct IslandTodoRow: View {
    let item: TodoItem
    let overdue: Bool

    var body: some View {
        IslandMergedTodoRow(
            row: IslandTodoRowModel(id: "local:\(item.id.uuidString)", source: .local, title: item.text,
                                    done: item.isCompleted, due: item.dueDate, url: nil),
            overdue: overdue
        )
    }
}
