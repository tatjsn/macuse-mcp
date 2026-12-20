import Foundation
import CoreGraphics

/// A local error whose message is safe to report to the model.
public struct InputError: Error, LocalizedError, Sendable, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
    public var errorDescription: String? { message }
}

/// Construction and posting of CoreGraphics input events.
///
/// The `make*` functions only build events (no permission needed, testable).
/// The action functions post events and require macOS Accessibility trust.
public enum Events {

    /// Maximum UTF-16 code units carried by one keyboard event.
    public static let maxUnicodeChunk = 20

    private static func makeSource() -> CGEventSource? {
        CGEventSource(stateID: .combinedSessionState)
    }

    // MARK: - Environment

    /// The cursor position in global display coordinates
    /// (origin at the top-left of the main display, y increasing downward).
    public static func cursorPosition() -> CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }

    /// The union of all active displays, in global display coordinates.
    public static func displayBounds() -> CGRect {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &count)
        var bounds = CGRect.null
        for id in ids.prefix(Int(count)) where id != 0 {
            bounds = bounds.union(CGDisplayBounds(id))
        }
        return bounds
    }

    // MARK: - Mouse event construction

    /// A mouse-down/mouse-up pair for one click, with the given click state.
    public static func makeClickEvents(
        button: CGMouseButton, at point: CGPoint, clickState: Int64
    ) -> (down: CGEvent, up: CGEvent)? {
        let source = makeSource()
        let downType: CGEventType = button == .right ? .rightMouseDown : .leftMouseDown
        let upType: CGEventType = button == .right ? .rightMouseUp : .leftMouseUp
        guard
            let down = CGEvent(
                mouseEventSource: source, mouseType: downType,
                mouseCursorPosition: point, mouseButton: button),
            let up = CGEvent(
                mouseEventSource: source, mouseType: upType,
                mouseCursorPosition: point, mouseButton: button)
        else { return nil }
        down.setIntegerValueField(.mouseEventClickState, value: clickState)
        up.setIntegerValueField(.mouseEventClickState, value: clickState)
        return (down, up)
    }

    /// A pixel-unit scroll event. `wheel1` is the vertical axis, `wheel2`
    /// the horizontal one.
    public static func makeScrollEvent(deltaX: Int32, deltaY: Int32) -> CGEvent? {
        CGEvent(
            scrollWheelEvent2Source: makeSource(), units: .pixel,
            wheelCount: 2, wheel1: deltaY, wheel2: deltaX, wheel3: 0)
    }

    // MARK: - Keyboard event construction

    public static func makeKeyEvent(
        code: CGKeyCode, flags: CGEventFlags, down: Bool
    ) -> CGEvent? {
        guard let event = CGEvent(
            keyboardEventSource: makeSource(), virtualKey: code, keyDown: down)
        else { return nil }
        event.flags = flags
        return event
    }

    /// A modifier press or release. Must be a `flagsChanged` event; a plain
    /// key-down with a modifier code does not update global modifier state.
    public static func makeModifierEvent(
        code: CGKeyCode, flags: CGEventFlags, down: Bool
    ) -> CGEvent? {
        guard let event = CGEvent(
            keyboardEventSource: makeSource(), virtualKey: code, keyDown: down)
        else { return nil }
        event.type = .flagsChanged
        event.flags = flags
        return event
    }

    /// Splits text into chunks of at most `maxUnicodeChunk` UTF-16 code units,
    /// never splitting a surrogate pair: a chunk boundary always falls
    /// between Unicode scalars.
    public static func unicodeChunks(_ text: String) -> [[UniChar]] {
        var chunks: [[UniChar]] = []
        var current: [UniChar] = []
        for scalar in text.unicodeScalars {
            let units = utf16Units(of: scalar)
            if current.count + units.count > maxUnicodeChunk {
                chunks.append(current)
                current = []
            }
            current.append(contentsOf: units)
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    /// The UTF-16 code units of one Unicode scalar (one or two).
    private static func utf16Units(of scalar: Unicode.Scalar) -> [UniChar] {
        if scalar.value <= 0xFFFF {
            return [UniChar(scalar.value)]
        }
        let v = scalar.value - 0x1_0000
        return [UniChar(0xD800 + (v >> 10)), UniChar(0xDC00 + (v & 0x3FF))]
    }

    /// A keyboard event carrying a Unicode string (up to
    /// `maxUnicodeChunk` UTF-16 code units).
    public static func makeUnicodeEvent(_ chunk: [UniChar], down: Bool) -> CGEvent? {
        guard let event = CGEvent(
            keyboardEventSource: makeSource(), virtualKey: 0, keyDown: down)
        else { return nil }
        chunk.withUnsafeBufferPointer { buffer in
            event.keyboardSetUnicodeString(
                stringLength: buffer.count, unicodeString: buffer.baseAddress)
        }
        return event
    }

    // MARK: - Actions (posting; requires Accessibility trust)

    private static func post(_ event: CGEvent) {
        event.post(tap: .cghidEventTap)
    }

    /// Moves the cursor instantly to an absolute position.
    public static func moveCursor(to point: CGPoint) throws {
        let error = CGWarpMouseCursorPosition(point)
        guard error == .success else {
            throw InputError("cursor move failed (CGError \(error.rawValue))")
        }
    }

    /// Clicks at `point` after moving there, or at the current position.
    public static func click(button: CGMouseButton, at point: CGPoint?) throws {
        if let point { try moveCursor(to: point) }
        guard let pair = makeClickEvents(
            button: button, at: cursorPosition(), clickState: 1)
        else { throw InputError("could not create click events") }
        post(pair.down)
        post(pair.up)
    }

    /// Double-clicks (a click-state-1 pair followed by a click-state-2 pair,
    /// so apps recognize it even outside the system double-click timing).
    public static func doubleClick(at point: CGPoint?) throws {
        if let point { try moveCursor(to: point) }
        let p = cursorPosition()
        guard
            let first = makeClickEvents(button: .left, at: p, clickState: 1),
            let second = makeClickEvents(button: .left, at: p, clickState: 2)
        else { throw InputError("could not create click events") }
        post(first.down)
        post(first.up)
        post(second.down)
        post(second.up)
    }

    /// Scrolls by pixel deltas.
    public static func scroll(deltaX: Int32, deltaY: Int32) throws {
        guard let event = makeScrollEvent(deltaX: deltaX, deltaY: deltaY) else {
            throw InputError("could not create scroll event")
        }
        post(event)
    }

    /// Presses a key with modifiers held: modifier flagsChanged-down events,
    /// the key down/up, then modifier releases in reverse order.
    public static func pressKey(_ sequence: KeyMap.Sequence) throws {
        var flags: CGEventFlags = []
        var pressed: [(code: CGKeyCode, flag: CGEventFlags)] = []
        for name in sequence.modifiers {
            guard let modifier = KeyMap.modifiers[name] else {
                throw InputError("unknown modifier '\(name)'")
            }
            flags.insert(modifier.flag)
            guard let down = makeModifierEvent(code: modifier.code, flags: flags, down: true)
            else { throw InputError("could not create modifier event") }
            post(down)
            pressed.append(modifier)
        }
        guard
            let keyDown = makeKeyEvent(code: sequence.keyCode, flags: flags, down: true),
            let keyUp = makeKeyEvent(code: sequence.keyCode, flags: flags, down: false)
        else { throw InputError("could not create key events") }
        post(keyDown)
        post(keyUp)
        for modifier in pressed.reversed() {
            flags.remove(modifier.flag)
            if let up = makeModifierEvent(code: modifier.code, flags: flags, down: false) {
                post(up)
            }
        }
    }

    /// Types text as Unicode keyboard events (Japanese and other non-ASCII
    /// included), in chunks of at most `maxUnicodeChunk` UTF-16 code units,
    /// each a key-down/key-up pair.
    public static func typeText(_ text: String) throws {
        for chunk in unicodeChunks(text) {
            guard
                let down = makeUnicodeEvent(chunk, down: true),
                let up = makeUnicodeEvent(chunk, down: false)
            else { throw InputError("could not create keyboard events for text") }
            post(down)
            post(up)
        }
    }
}
