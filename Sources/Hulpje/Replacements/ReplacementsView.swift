import SwiftUI

/// Why replacing does not work right now, when it does not.
enum ReplacementProblem: Equatable {
    case noAccessibility
    /// Another app has locked the keyboard, as a password field does.
    case keyboardLocked(by: String?)
}

struct ReplacementsView: View {
    @Bindable var store: ReplacementStore
    let isOn: () -> Bool
    let setOn: (Bool) -> Void
    let problem: () -> ReplacementProblem?

    private enum Field: Hashable {
        case trigger(Replacement.ID)
        case text(Replacement.ID)
    }

    @FocusState private var focus: Field?
    @State private var on = true
    @State private var currentProblem: ReplacementProblem?
    @State private var hovered: Replacement.ID?
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    static let triggerWidth: CGFloat = 104

    var body: some View {
        VStack(spacing: 0) {
            header
            if let currentProblem, on { banner(currentProblem) }
            if store.items.isEmpty { empty } else { list }
            footer
        }
        .frame(minWidth: 460, minHeight: 360)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear(perform: refresh)
        .onReceive(tick) { _ in refresh() }
    }

    private func refresh() {
        on = isOn()
        currentProblem = problem()
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Text Replacement").font(.system(size: 22, weight: .bold))
                Text("Type the shortcut in any app, get the text.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Text Replacement", isOn: Binding(get: { on }, set: { on = $0; setOn($0) }))
                .toggleStyle(.switch)
                .labelsHidden()
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 18)
    }

    private func banner(_ problem: ReplacementProblem) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            switch problem {
            case .noAccessibility:
                Text("Hulpje needs Accessibility access to type for you.")
                Spacer()
                Button("Open Settings…") { Accessibility.openSettings() }
            case .keyboardLocked(let app):
                Text("\(app ?? "Another app") has locked the keyboard, so shortcuts do nothing. Close its password field or quit it.")
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 24)
        .padding(.bottom, 14)
    }

    private var list: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach($store.items) { $item in
                        row($item)
                        if item.id != store.items.last?.id {
                            Divider().padding(.leading, 14)
                        }
                    }
                }
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
            }
            .opacity(on ? 1 : 0.5)
            .onChange(of: focus) { _, new in
                if case .trigger(let id) = new { scroll.scrollTo(id) }
            }
        }
    }

    private func row(_ item: Binding<Replacement>) -> some View {
        let id = item.wrappedValue.id
        let isDuplicate = store.isDuplicate(item.wrappedValue)
        return HStack(spacing: 14) {
            TextField("Shortcut", text: item.trigger.noWhitespace, prompt: Text(";new"))
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .focused($focus, equals: .trigger(id))
                .onSubmit { focus = .text(id) }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(width: Self.triggerWidth)
                .background(isDuplicate ? Color.orange.opacity(0.18) : Color.primary.opacity(0.07),
                            in: RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 2) {
                TextField("Text", text: item.text.singleLine, prompt: Text("Text to type"))
                    .font(.system(size: 14))
                    .focused($focus, equals: .text(id))
                    .onSubmit { focus = nil }
                if isDuplicate {
                    Text("This shortcut is already in the list")
                        .font(.system(size: 11)).foregroundStyle(.orange)
                }
            }
            Button { withAnimation(.snappy) { store.remove(id) } } label: {
                Image(systemName: "trash").frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(hovered == id ? .primary : .tertiary)
            .help("Delete")
            .accessibilityLabel("Delete \(item.wrappedValue.trigger)")
        }
        .textFieldStyle(.plain)
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { hovered = id } else if hovered == id { hovered = nil }
        }
        .id(id)
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Text("No shortcuts yet").font(.system(size: 15, weight: .semibold))
            Text("For example ;mail for your email address.").foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button {
                withAnimation(.snappy) { focusSoon(.trigger(store.add())) }
            } label: {
                Label("Add Shortcut", systemImage: "plus").padding(.horizontal, 4)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .keyboardShortcut("n")
            Spacer()
            if let removed = store.removed {
                Text("\(removed.item.trigger) deleted").foregroundStyle(.secondary).lineLimit(1)
                Button("Undo") { withAnimation(.snappy) { store.undoRemove() } }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    /// The new row has to exist before it can take the cursor.
    private func focusSoon(_ field: Field) {
        DispatchQueue.main.async { focus = field }
    }
}

private extension Binding where Value == String {
    /// A shortcut is one word.
    var noWhitespace: Binding<String> {
        Binding(get: { wrappedValue }, set: { wrappedValue = $0.filter { !$0.isWhitespace } })
    }

    /// A typed line break would send the message in most chat apps.
    var singleLine: Binding<String> {
        Binding(get: { wrappedValue }, set: {
            wrappedValue = $0.contains(where: \.isNewline)
                ? $0.split(whereSeparator: \.isNewline).joined(separator: " ") : $0
        })
    }
}
