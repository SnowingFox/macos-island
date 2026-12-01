//
//  IslandTodoTab.swift
//  Island
//
//  The todo list in CodeIsland's style. Data and rules stay in
//  TodoListManager; only the view is new.
//

import CodeIsland
import SwiftUI

struct IslandTodoTab: View {
    @ObservedObject private var todos = TodoListManager.shared
    @FocusState private var fieldFocused: Bool

    private static let listMaxHeight: CGFloat = 250

    var body: some View {
        VStack(spacing: 6) {
            inputRow
            let sections = todos.dateSections
            if sections.isEmpty {
                IslandCard {
                    HStack(spacing: 8) {
                        IslandChip("EMPTY", color: IslandStyle.inactive)
                        Text("No todos. Type one above and press Return.")
                            .font(IslandStyle.mono(11.5))
                            .foregroundStyle(IslandStyle.secondaryText)
                    }
                }
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(sections) { section in
                            IslandSectionHeader("\(section.title) (\(section.items.count))")
                            ForEach(section.items) { item in
                                IslandTodoRow(item: item, overdue: section.isOverdue)
                            }
                        }
                    }
                    .padding(.bottom, 2)
                }
                .frame(maxHeight: Self.listMaxHeight)
                .fixedSize(horizontal: false, vertical: true)

                if todos.items.contains(where: \.isCompleted) {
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
        .onChange(of: fieldFocused) { _, focused in
            IslandHostFocus.shared.isEditing = focused
        }
        .onDisappear { IslandHostFocus.shared.isEditing = false }
    }

    private var inputRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(IslandStyle.tertiaryText)
            TextField("Add a todo for \(dueLabel)", text: $todos.inputText)
                .textFieldStyle(.plain)
                .font(IslandStyle.mono(12.5))
                .foregroundStyle(IslandStyle.primaryText)
                .focused($fieldFocused)
                .onSubmit { todos.addItem() }
            IslandButton("Add", role: .primary, fontSize: 11.5) { todos.addItem() }
                .disabled(todos.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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

    private var dueLabel: String {
        guard let date = todos.selectedDate,
              !Calendar.current.isDateInToday(date) else { return "today" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}

struct IslandTodoRow: View {
    let item: TodoItem
    let overdue: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Button {
                TodoListManager.shared.toggleItem(item)
            } label: {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(item.isCompleted ? IslandStyle.accent : .white.opacity(0.55))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(item.isCompleted ? "Mark as not done" : "Mark as done")

            Text(item.text)
                .font(IslandStyle.mono(12.5))
                .foregroundStyle(item.isCompleted ? IslandStyle.tertiaryText : IslandStyle.primaryText)
                .strikethrough(item.isCompleted, color: IslandStyle.tertiaryText)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            if overdue && !item.isCompleted {
                IslandChip("OVERDUE", color: IslandStyle.warning)
            }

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
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(hovering ? IslandStyle.cardFillHover : IslandStyle.cardFill)
        )
        .onHover { hovering = $0 }
    }
}
