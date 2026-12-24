//
//  ButtonStyles.swift
//  Browserino
//
//  Created by Aleksandr Strizhnev on 06.06.2024.
//

import AppKit
import SwiftUI
import Foundation

struct BackgroundOnHover: ViewModifier {
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .background(isHovered ? Color.secondary.opacity(0.5) : .clear)
            .onHover { isHovered in
                withAnimation {
                    self.isHovered = isHovered
                }
            }
    }
}

struct SelectButtonStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Self.Configuration) -> some View {
        configuration.label
            .contentShape(RoundedRectangle(cornerSize: CGSize(width: 8, height: 8)))
            .foregroundStyle(self.selected ? Color.white : Color.primary)
            .background(configuration.isPressed || selected ? Color.accentColor : .clear)
            .modifier(BackgroundOnHover())
            .cornerRadius(8)
    }
}

/// The one look for icon-only buttons across Settings: a 24pt square with a
/// faint fill, so it reads as a button without the weight of a bordered
/// control in every row. Flat on purpose: macOS 26 keeps glass for toolbars,
/// not for rows of content.
///
/// `isOn` makes it a toggle. nil is a plain action, false an off toggle drawn
/// in grey, true an on toggle drawn filled in the accent colour.
struct IconButtonStyle: ButtonStyle {
    var isOn: Bool? = nil

    func makeBody(configuration: Configuration) -> some View {
        IconButtonBody(configuration: configuration, isOn: isOn)
    }
}

/// A ButtonStyle cannot hold state, and hover needs some.
private struct IconButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let isOn: Bool?

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    private var fillOpacity: Double {
        if isOn == true {
            return configuration.isPressed ? 0.3 : 0.18
        }

        if configuration.isPressed {
            return 0.16
        }

        return isHovered && isEnabled ? 0.1 : 0.05
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)

        configuration.label
            .font(.system(size: 13, weight: .medium))
            .symbolVariant(isOn == true ? .fill : .none)
            .foregroundStyle(
                isOn == true ? AnyShapeStyle(Color.accentColor)
                    : isOn == false ? AnyShapeStyle(.secondary)
                    : AnyShapeStyle(.primary)
            )
            .frame(width: 24, height: 24)
            .background {
                shape.fill(isOn == true ? Color.accentColor.opacity(fillOpacity) : Color.primary.opacity(fillOpacity))
            }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { isHovered = $0 }
    }
}

/// An icon button with the tooltip and VoiceOver label every icon-only
/// control needs, so neither can be forgotten.
struct IconButton: View {
    let systemImage: String
    let help: String
    var label: String? = nil
    var isOn: Bool? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
        }
        .buttonStyle(IconButtonStyle(isOn: isOn))
        .help(help)
        .accessibilityLabel(label ?? help)
        .if(isOn != nil) {
            $0.accessibilityValue(isOn == true ? "On" : "Off")
                .accessibilityAddTraits(.isToggle)
        }
    }
}

/// An entry in the menu a reorder handle shows on a right-click.
enum HandleMenuItem {
    case action(_ title: String, isEnabled: Bool = true, _ handler: () -> Void)
    case separator
}

/// Runs a menu item's closure.
@MainActor
private final class HandleMenuTarget: NSObject {
    let handler: () -> Void

    init(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    @objc func run() {
        handler()
    }
}

@MainActor
private extension NSMenu {
    convenience init(_ items: [HandleMenuItem]) {
        self.init()
        autoenablesItems = false

        for item in items {
            switch item {
            case .separator:
                addItem(.separator())
            case let .action(title, isEnabled, handler):
                let target = HandleMenuTarget(handler)
                let menuItem = NSMenuItem(title: title, action: #selector(HandleMenuTarget.run), keyEquivalent: "")
                menuItem.target = target
                // The item doesn't keep its target alive, but it keeps this.
                menuItem.representedObject = target
                menuItem.isEnabled = isEnabled
                addItem(menuItem)
            }
        }
    }
}

/// Opens the menu of the handle on a right-click anywhere in the row. All other
/// clicks go to the controls below.
private struct RowMenuArea: NSViewRepresentable {
    let menu: [HandleMenuItem]

    final class AreaView: NSView {
        var items: [HandleMenuItem] = []

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent,
                  event.type == .rightMouseDown
                    || event.type == .leftMouseDown && event.modifierFlags.contains(.control)
            else {
                return nil
            }

            // Text that is being edited keeps the text menu.
            if let text = window?.firstResponder as? NSTextView,
               text.convert(text.visibleRect, to: superview).contains(point) {
                return nil
            }

            return super.hitTest(point)
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            NSMenu(items)
        }
    }

    func makeNSView(context: Context) -> AreaView {
        AreaView()
    }

    func updateNSView(_ nsView: AreaView, context: Context) {
        nsView.items = menu
    }
}

extension View {
    /// Gives a whole row the menu of its handle.
    func rowMenu(of handle: ReorderHandle?) -> some View {
        overlay {
            if let handle {
                RowMenuArea(menu: handle.menu)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// The grip at the start of a reorderable row, built on an AppKit view. A
/// SwiftUI gesture here competed with the row's buttons, menus and the
/// scroll view, and never got the pointer to stay a closed hand. This view
/// takes the mouse itself: an open hand on hover, a closed hand from press to
/// release, and the list scrolls when the pointer leaves it while dragging.
struct ReorderHandle: View {
    let isDragging: Bool
    /// How far the row has been dragged, positive downwards. The first call
    /// starts the drag.
    let onChanged: (CGFloat) -> Void
    let onEnded: () -> Void
    /// The drag stopped without a drop: the handle left its window, or the
    /// window lost focus before the button came up.
    var onCancelled: () -> Void = {}
    /// `nil` in the first row.
    let moveUp: (() -> Void)?
    /// `nil` in the last row.
    let moveDown: (() -> Void)?
    /// The handle got or lost the keyboard focus.
    let onFocus: (Bool) -> Void
    var menu: [HandleMenuItem] = []
    /// The name for VoiceOver.
    var label = "Reorder"

    var body: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(isDragging ? .secondary : .tertiary)
            .frame(width: 16, height: 28)
            .accessibilityHidden(true)
            .overlay {
                HandleArea(handle: self)
            }
    }

    /// The same handle with the name of its row, e.g. "Reorder Firefox".
    func named(_ label: String) -> ReorderHandle {
        var handle = self
        handle.label = label
        return handle
    }

    /// The same handle with row-specific commands ahead of the move commands.
    func addingMenu(_ items: [HandleMenuItem]) -> ReorderHandle {
        var handle = self
        handle.menu = items + [.separator] + menu
        return handle
    }
}

private struct HandleArea: NSViewRepresentable {
    let handle: ReorderHandle

    final class HandleView: NSView {
        var handle: ReorderHandle

        private var start: NSPoint?
        private var startScroll: CGFloat = 0
        private var isDragging = false
        private var resignObserver: NSObjectProtocol?

        init(_ handle: ReorderHandle) {
            self.handle = handle
            super.init(frame: .zero)
            toolTip = "Drag to reorder. Right-click for more."
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) is not used")
        }

        override var mouseDownCanMoveWindow: Bool { false }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }

        /// Tab stops here like at a button, only with "Keyboard navigation" on.
        /// A click doesn't move the focus.
        override var acceptsFirstResponder: Bool {
            NSApp.isFullKeyboardAccessEnabled && NSApp.currentEvent?.type != .leftMouseDown
        }

        override var focusRingMaskBounds: NSRect { bounds }

        override func drawFocusRingMask() {
            NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
        }

        override func keyDown(with event: NSEvent) {
            let hasOption = event.modifierFlags.contains(.option)

            switch event.specialKey {
            case .upArrow where hasOption:
                handle.moveUp?()
            case .downArrow where hasOption:
                handle.moveDown?()
            case nil where event.charactersIgnoringModifiers == " ":
                showMenu()
            default:
                super.keyDown(with: event)
            }
        }

        private func showMenu() {
            NSMenu(handle.menu).popUp(positioning: nil, at: .zero, in: self)
        }

        // Tab stops at the handle, so VoiceOver has to know what it is.
        override func isAccessibilityElement() -> Bool { true }

        override func isAccessibilityEnabled() -> Bool { true }

        override func accessibilityRole() -> NSAccessibility.Role? { .menuButton }

        override func accessibilityLabel() -> String? { handle.label }

        override func accessibilityPerformPress() -> Bool {
            showMenu()
            return true
        }

        override func becomeFirstResponder() -> Bool {
            handle.onFocus(true)
            return super.becomeFirstResponder()
        }

        override func resignFirstResponder() -> Bool {
            handle.onFocus(false)
            return super.resignFirstResponder()
        }

        /// The scroll view's offset, so a drag that scrolls the list keeps the
        /// row under the pointer.
        private var scrollOffset: CGFloat {
            enclosingScrollView?.contentView.bounds.origin.y ?? 0
        }

        override func mouseDown(with event: NSEvent) {
            start = event.locationInWindow
            startScroll = scrollOffset
            isDragging = false

            // Other views' cursor rects would swap the hand for an arrow or an
            // I-beam as the pointer crosses them mid-drag.
            window?.disableCursorRects()
            NSCursor.closedHand.push()

            // Losing focus mid-drag means no mouseUp; undo everything then.
            resignObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.finishDrag(commit: false)
                }
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start else {
                return
            }

            autoscroll(with: event)

            let flipped = enclosingScrollView?.contentView.isFlipped ?? true
            let scrolled = (scrollOffset - startScroll) * (flipped ? 1 : -1)
            let distance = start.y - event.locationInWindow.y + scrolled

            if !isDragging && abs(distance) < 3 {
                return
            }

            isDragging = true
            handle.onChanged(distance)
        }

        override func mouseUp(with event: NSEvent) {
            finishDrag(commit: true)
        }

        /// Puts the cursor and the window's cursor rects back. Also run when
        /// the view leaves its window mid-drag, where no mouseUp will come.
        private func finishDrag(commit: Bool) {
            guard start != nil else {
                return
            }

            start = nil
            NSCursor.pop()
            window?.enableCursorRects()
            window?.invalidateCursorRects(for: self)

            if let resignObserver {
                NotificationCenter.default.removeObserver(resignObserver)
                self.resignObserver = nil
            }

            if isDragging {
                isDragging = false
                if commit {
                    handle.onEnded()
                } else {
                    handle.onCancelled()
                }
            }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil {
                finishDrag(commit: false)
            }

            super.viewWillMove(toWindow: newWindow)
        }
    }

    func makeNSView(context: Context) -> HandleView {
        HandleView(handle)
    }

    func updateNSView(_ nsView: HandleView, context: Context) {
        nsView.handle = handle
    }
}

/// Drag state for ReorderableStack. A class, so the gesture callbacks always
/// read what they just wrote, and row heights can be recorded without
/// redrawing the list each time.
@MainActor
private final class ReorderModel<ID: Hashable>: ObservableObject {
    @Published var dragged: ID?
    @Published var target = 0
    @Published var translation: CGFloat = 0
    var draggedIndex = 0
    var heights: [ID: CGFloat] = [:]
    /// The row whose handle has the keyboard focus.
    var focused: ID?
}

/// A vertical stack whose rows are reordered by dragging their handle.
/// Rows slide aside to make room while dragging, and `move` is called once on
/// release with the row's old and new index.
struct ReorderableStack<Item, ID: Hashable, Row: View>: View {
    let items: [Item]
    let id: (Item) -> ID
    var spacing: CGFloat = 0
    /// Called with the dragged row's index when a drag starts.
    var onDragStarted: (_ index: Int) -> Void = { _ in }
    let move: (_ from: Int, _ to: Int) -> Void
    @ViewBuilder let row: (_ item: Item, _ index: Int, _ handle: ReorderHandle) -> Row

    @StateObject private var model = ReorderModel<ID>()

    private struct Entry: Identifiable {
        let id: ID
        let index: Int
        let item: Item
    }

    private var entries: [Entry] {
        items.enumerated().map { Entry(id: id($0.element), index: $0.offset, item: $0.element) }
    }

    private func height(of id: ID) -> CGFloat {
        model.heights[id] ?? 44
    }

    /// The slot the dragged row would land in: it passes a neighbour once its
    /// middle crosses the neighbour's middle.
    private func targetIndex(for translation: CGFloat, in ids: [ID]) -> Int {
        let from = model.draggedIndex
        var result = from

        if translation > 0 {
            var travelled: CGFloat = 0
            for index in ids.indices where index > from {
                let next = height(of: ids[index]) + spacing
                if translation > travelled + next / 2 {
                    result = index
                    travelled += next
                } else {
                    break
                }
            }
        } else if translation < 0 {
            var travelled: CGFloat = 0
            for index in ids.indices.reversed() where index < from {
                let previous = height(of: ids[index]) + spacing
                if -translation > travelled + previous / 2 {
                    result = index
                    travelled += previous
                } else {
                    break
                }
            }
        }

        return result
    }

    private func offset(for entry: Entry) -> CGFloat {
        guard let dragged = model.dragged else {
            return 0
        }

        if entry.id == dragged {
            return model.translation
        }

        let room = height(of: dragged) + spacing
        let from = model.draggedIndex
        let target = model.target

        if from < target, entry.index > from, entry.index <= target {
            return -room
        }

        if target < from, entry.index >= target, entry.index < from {
            return room
        }

        return 0
    }

    private func handle(for entry: Entry, ids: [ID], in list: ScrollViewProxy) -> ReorderHandle {
        func show(_ id: ID) {
            withAnimation(.snappy(duration: 0.2)) {
                list.scrollTo(id)
            }
        }

        func moveRow(to index: Int) {
            // The focus moves along, so the new place has to be visible. Until
            // the move, the row at `index` is there.
            if model.focused == entry.id {
                show(ids[index])
            }

            move(entry.index, index)
        }

        let moveUp = entry.index > 0 ? { moveRow(to: entry.index - 1) } : nil
        let moveDown = entry.index < ids.count - 1 ? { moveRow(to: entry.index + 1) } : nil

        return ReorderHandle(
            isDragging: model.dragged == entry.id,
            onChanged: { distance in
                // A new drag, or one whose end never arrived (its row went
                // away mid-drag): start over from this row either way.
                if model.dragged != entry.id {
                    model.draggedIndex = entry.index
                    model.target = entry.index
                    model.dragged = entry.id
                    onDragStarted(entry.index)
                }

                model.translation = distance

                let newTarget = targetIndex(for: distance, in: ids)
                if newTarget != model.target {
                    withAnimation(.snappy(duration: 0.2)) {
                        model.target = newTarget
                    }
                }
            },
            onEnded: {
                let from = model.draggedIndex
                let to = model.target

                withAnimation(.snappy(duration: 0.2)) {
                    model.dragged = nil
                    model.translation = 0

                    if from != to {
                        move(from, to)
                    }
                }
            },
            onCancelled: {
                withAnimation(.snappy(duration: 0.2)) {
                    model.dragged = nil
                    model.translation = 0
                }
            },
            moveUp: moveUp,
            moveDown: moveDown,
            onFocus: { hasFocus in
                if hasFocus {
                    model.focused = entry.id
                    show(entry.id)
                } else if model.focused == entry.id {
                    model.focused = nil
                }
            },
            menu: [
                .action("Move Up", isEnabled: moveUp != nil) { moveUp?() },
                .action("Move Down", isEnabled: moveDown != nil) { moveDown?() },
                .action("Move to Top", isEnabled: entry.index > 0) {
                    moveRow(to: 0)
                },
                .action("Move to Bottom", isEnabled: entry.index < ids.count - 1) {
                    moveRow(to: ids.count - 1)
                },
            ]
        )
    }

    var body: some View {
        ScrollViewReader { list in
            rows(in: list)
        }
    }

    @ViewBuilder
    private func rows(in list: ScrollViewProxy) -> some View {
        let allEntries = self.entries
        let ids = allEntries.map(\.id)

        VStack(spacing: spacing) {
            ForEach(allEntries) { entry in
                row(entry.item, entry.index, handle(for: entry, ids: ids, in: list))
                    .background {
                        // Heights only: where a row sits follows from the rows
                        // above it, and recording this redraws nothing.
                        GeometryReader { proxy in
                            Color.clear
                                .onAppear { model.heights[entry.id] = proxy.size.height }
                                .onChange(of: proxy.size.height) { _, newHeight in
                                    model.heights[entry.id] = newHeight
                                }
                        }
                        .allowsHitTesting(false)
                    }
                    .background {
                        if model.dragged == entry.id {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(.background)
                                .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
                                .allowsHitTesting(false)
                        }
                    }
                    .offset(y: offset(for: entry))
                    .zIndex(model.dragged == entry.id ? 1 : 0)
            }
        }
    }
}

extension Array {
    /// Moves the element at `from` so that it ends up at index `to`, the
    /// convention ReorderableStack reports.
    mutating func move(from: Int, to: Int) {
        guard from != to, indices.contains(from), indices.contains(to) else {
            return
        }

        insert(remove(at: from), at: to)
    }
}

/// The grouped look of System Settings for a list of rows: one rounded
/// container, hairlines between rows.
struct SettingsCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
                .allowsHitTesting(false)
        }
    }
}

/// The hairline between rows in a SettingsCard, inset like System Settings.
struct RowDivider: View {
    var leadingInset: CGFloat = 12

    var body: some View {
        Divider()
            .padding(.leading, leadingInset)
    }
}

/// The bar under a list: actions on the leading side, a hint on the trailing.
struct ListBottomBar<Actions: View>: View {
    let hint: String
    /// Takes back what the hint says, with a button after it.
    var undo: (() -> Void)? = nil
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 4) {
            actions

            Spacer(minLength: 12)

            Text(hint)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)

            if let undo {
                Button("Undo", action: undo)
                    .padding(.leading, 4)
            }
        }
        .padding(.top, 10)
    }
}
