//
//  ClipboardNotesView.swift
//  boringNotch
//
//  "Clip" tab: clipboard history on the left, a quick to-do list on the right.
//

import SwiftUI

struct ClipboardNotesView: View {
    var body: some View {
        HStack(alignment: .top, spacing: StatsStyle.cardSpacing) {
            ClipboardCard()
            TodoCard()
                .frame(width: 230)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AcceptsNotchKeyboard().frame(width: 0, height: 0))
    }
}

// MARK: - Clipboard

private struct ClipboardCard: View {
    @ObservedObject private var history = ClipboardHistory.shared
    @State private var copiedID: UUID?

    var body: some View {
        StatsCard {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    CardHeader(icon: "doc.on.clipboard", title: "CLIPBOARD")
                    Spacer()
                    if !history.items.isEmpty {
                        Button("Clear") { history.clear() }
                            .buttonStyle(.plain)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.gray)
                    }
                }
                if history.items.isEmpty {
                    Text("Copy some text and it shows up here.\nPasswords from password managers are skipped.")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.gray)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 2) {
                            ForEach(history.items) { item in
                                ClipRow(item: item, copied: copiedID == item.id) {
                                    history.copy(item)
                                    copiedID = item.id
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                                        if copiedID == item.id { copiedID = nil }
                                    }
                                } onDelete: {
                                    history.remove(item)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct ClipRow: View {
    let item: ClipboardHistory.Item
    let copied: Bool
    let onCopy: () -> Void
    let onDelete: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Text(item.text.replacingOccurrences(of: "\n", with: " ⏎ "))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            if copied {
                Label("Copied", systemImage: "checkmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(StatsStyle.accent)
            } else if hovering {
                Button(action: onDelete) {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.gray)
                .help("Remove from history")
            } else {
                Text(item.copiedAt, style: .relative)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.gray)
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(hovering ? 0.08 : 0.03)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onCopy)
        .help("Click to copy again")
    }
}

// MARK: - To-do

private struct TodoCard: View {
    @ObservedObject private var store = TodoStore.shared
    @State private var draft = ""
    @FocusState private var fieldFocused: Bool

    var body: some View {
        StatsCard {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    CardHeader(icon: "checklist", title: "TO-DO")
                    Spacer()
                    if store.todos.contains(where: \.done) {
                        Button("Clear done") { store.clearDone() }
                            .buttonStyle(.plain)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.gray)
                    }
                }
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(store.todos) { todo in
                            TodoRow(todo: todo)
                        }
                    }
                }
                HStack(spacing: 5) {
                    Image(systemName: "plus").font(.system(size: 9, weight: .bold)).foregroundStyle(.gray)
                    TextField("Add a task, press return", text: $draft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .focused($fieldFocused)
                        .onSubmit {
                            store.add(draft)
                            draft = ""
                            fieldFocused = true
                        }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.06)))
            }
        }
    }
}

private struct TodoRow: View {
    let todo: TodoStore.Todo
    @ObservedObject private var store = TodoStore.shared
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Button { store.toggle(todo) } label: {
                Image(systemName: todo.done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(todo.done ? StatsStyle.accent : .gray)
            }
            .buttonStyle(.plain)
            Text(todo.text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(todo.done ? .gray : .white)
                .strikethrough(todo.done, color: .gray)
                .lineLimit(1)
            Spacer(minLength: 2)
            if hovering {
                Button { store.remove(todo) } label: {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.gray)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}
