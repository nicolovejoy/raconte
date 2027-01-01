import SwiftUI

/// One button at the right of a `SelectionStrip`.
struct SelectionStripAction: Identifiable {
    /// The button's accessibility identifier.
    let id: String
    let title: String
    let systemImage: String
    var isDestructive = false
    var isDisabled = false
    let perform: () -> Void
}

/// Select mode's controls, in one strip under the toolbar: Select All at the left, the
/// screen's actions at the right, all drawn alike with an icon beside the word.
struct SelectionStrip: View {
    let selectAllIdentifier: String
    let onSelectAll: () -> Void
    /// Drawn at the right, in order.
    let actions: [SelectionStripAction]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                button(SelectionStripAction(id: selectAllIdentifier, title: "Select All",
                                            systemImage: "checkmark.circle", perform: onSelectAll))
                Spacer()
                ForEach(actions) { button($0) }
            }
            .font(.system(size: TypeScale.selectionStripText))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            Divider()
        }
        .background(InkTone.paperInset.color)
    }

    private func button(_ action: SelectionStripAction) -> some View {
        Button(role: action.isDestructive ? .destructive : nil, action: action.perform) {
            Label(action.title, systemImage: action.systemImage)
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .fixedSize()
                // A finger-sized target on touch screens.
                #if os(iOS)
                .frame(minHeight: 44)
                #endif
        }
        .buttonStyle(.borderless)
        .modifier(DestructiveTint(isDestructive: action.isDestructive))
        .disabled(action.isDisabled)
        .accessibilityIdentifier(action.id)
    }
}

/// The Mac does not colour a borderless button by its destructive role; iOS does. A
/// button that is not destructive is left alone, so it keeps the tint it inherits.
private struct DestructiveTint: ViewModifier {
    let isDestructive: Bool

    func body(content: Content) -> some View {
        #if os(macOS)
        if isDestructive {
            content.tint(.red)
        } else {
            content
        }
        #else
        content
        #endif
    }
}
