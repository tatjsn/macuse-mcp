// Automated tests for argument validation and event construction.
//
// Deliberately a plain executable, not an XCTest/Testing target: Command
// Line Tools ship neither framework, and this project must build with
// CLT alone. Run with:
//
//   swift run comuse-mcp-tests
//
// Exits 0 when every check passes, 1 otherwise.

import CoreGraphics
import Foundation

import ComuseCore

var failures = 0

@MainActor func check(_ condition: Bool, _ label: String) {
    if condition {
        print("ok   \(label)")
    } else {
        failures += 1
        print("FAIL \(label)")
    }
}

func succeeded<T>(_ result: Result<T, InputError>) -> T? {
    if case .success(let value) = result { return value }
    return nil
}

func failed<T>(_ result: Result<T, InputError>) -> Bool {
    if case .failure = result { return true }
    return false
}

// MARK: - KeyMap

do {
    check(succeeded(KeyMap.parse("return"))?.keyCode == 36, "parse single key")
    check(succeeded(KeyMap.parse("return"))?.modifiers.isEmpty == true, "no modifiers for plain key")
    check(succeeded(KeyMap.parse("RETURN"))?.keyCode == 36, "parse is case-insensitive")
    check(succeeded(KeyMap.parse(" Escape "))?.keyCode == 53, "whitespace trimmed")

    let combo = succeeded(KeyMap.parse("ctrl+Shift+T"))
    check(combo?.keyCode == 17, "parse modifier combo key code")
    check(combo?.modifiers == ["ctrl", "shift"], "parse modifier order")

    let aliases = succeeded(KeyMap.parse("command+alt+a"))
    check(aliases?.modifiers == ["cmd", "option"], "modifier aliases canonicalized")
    check(aliases?.keyCode == 0, "letter key code")

    check(failed(KeyMap.parse("nope")), "unknown key rejected")
    check(failed(KeyMap.parse("ctrl")), "modifier-only rejected")
    check(failed(KeyMap.parse("ctrl+alt")), "trailing modifier rejected")
    check(failed(KeyMap.parse("")), "empty spec rejected")
    check(failed(KeyMap.parse("   ")), "blank spec rejected")
    check(failed(KeyMap.parse("ctrl+")), "dangling + rejected")
    check(failed(KeyMap.parse("+a")), "leading + rejected")
    check(failed(KeyMap.parse("ctrl+ctrl+a")), "duplicate modifier rejected")

    let required = [
        "enter", "escape", "esc", "tab", "space", "backspace", "delete",
        "home", "end", "pageup", "pagedown",
        "left", "right", "up", "down",
        "arrowleft", "arrowright", "arrowup", "arrowdown",
        "f1", "f12",
    ]
    check(required.allSatisfy { KeyMap.keys[$0] != nil }, "required keys present")
}

// MARK: - Validation

do {
    let bounds = CGRect(x: 0, y: 0, width: 1920, height: 1080)

    check(
        succeeded(Validation.point(x: 100, y: 200, in: bounds)) == CGPoint(x: 100, y: 200),
        "point inside accepted")
    check(succeeded(Validation.point(x: 1919, y: 1079, in: bounds)) != nil, "edge pixel accepted")
    check(failed(Validation.point(x: -5, y: 0, in: bounds)), "negative x rejected")
    check(failed(Validation.point(x: 0, y: 5000, in: bounds)), "y beyond bounds rejected")
    check(failed(Validation.point(x: 5000, y: 5000, in: bounds)), "both beyond bounds rejected")

    check(succeeded(Validation.button("left")) == .left, "left button")
    check(succeeded(Validation.button("RIGHT")) == .right, "right button, case-insensitive")
    check(failed(Validation.button("middle")), "unknown button rejected")

    check(failed(Validation.typedText("")), "empty text rejected")
    check(failed(Validation.typedText(String(repeating: "a", count: 10_001))), "oversized text rejected")
    check(succeeded(Validation.typedText("こんにちは")) != nil, "japanese text accepted")

    let deltas = succeeded(Validation.scrollDeltas(x: 0, y: -120))
    check(deltas?.0 == 0 && deltas?.1 == -120, "scroll deltas accepted")
    check(failed(Validation.scrollDeltas(x: 0, y: 0)), "zero deltas rejected")
    check(failed(Validation.scrollDeltas(x: Int(Int32.max) + 1, y: 0)), "Int32 overflow rejected")
    check(failed(Validation.scrollDeltas(x: Int(Int32.min) - 1, y: 0)), "Int32 underflow rejected")

    check(Validation.describe(bounds) == "x 0...1920, y 0...1080", "bounds description")
}

// MARK: - Event construction

do {
    let pair = Events.makeClickEvents(button: .left, at: CGPoint(x: 10, y: 20), clickState: 1)
    check(pair != nil, "click events created")
    if let (down, up) = pair {
        check(down.type == .leftMouseDown, "click down type")
        check(up.type == .leftMouseUp, "click up type")
        check(down.location == CGPoint(x: 10, y: 20), "click down location")
        check(up.location == CGPoint(x: 10, y: 20), "click up location")
        check(down.getIntegerValueField(.mouseEventClickState) == 1, "click state set on down")
        check(up.getIntegerValueField(.mouseEventClickState) == 1, "click state set on up")
    }

    let right = Events.makeClickEvents(button: .right, at: .zero, clickState: 1)
    check(right?.down.type == .rightMouseDown, "right click down type")
    check(right?.up.type == .rightMouseUp, "right click up type")

    let second = Events.makeClickEvents(button: .left, at: .zero, clickState: 2)
    check(second?.down.getIntegerValueField(.mouseEventClickState) == 2, "double-click state")
    check(second?.up.getIntegerValueField(.mouseEventClickState) == 2, "double-click state on up")

    let scroll = Events.makeScrollEvent(deltaX: 40, deltaY: -120)
    check(scroll != nil, "scroll event created")
    if let scroll {
        // The system scales pixel deltas on readback; sign and axis matter.
        check(scroll.getIntegerValueField(.scrollWheelEventDeltaAxis1) < 0, "scroll vertical sign")
        check(scroll.getIntegerValueField(.scrollWheelEventDeltaAxis2) > 0, "scroll horizontal sign")
    }

    let modDown = Events.makeModifierEvent(code: 59, flags: .maskControl, down: true)
    check(modDown?.type == .flagsChanged, "modifier event is flagsChanged")
    check(modDown?.flags.contains(.maskControl) == true, "modifier down carries flag")
    let modUp = Events.makeModifierEvent(code: 59, flags: [], down: false)
    check(modUp?.flags.contains(.maskControl) == false, "modifier up clears flag")

    let keyDown = Events.makeKeyEvent(code: 8, flags: [.maskCommand], down: true)
    check(keyDown?.type == .keyDown, "key down type")
    check(keyDown?.flags.contains(.maskCommand) == true, "key event carries flags")
    let keyUp = Events.makeKeyEvent(code: 8, flags: [.maskCommand], down: false)
    check(keyUp?.type == .keyUp, "key up type")
}

// MARK: - Unicode chunking

do {
    check(Events.unicodeChunks("hello").count == 1, "short text one chunk")
    check(Events.unicodeChunks("hello").first?.count == 5, "chunk content length")
    check(
        Events.unicodeChunks(String(repeating: "a", count: 45)).map(\.count) == [20, 20, 5],
        "chunking at the 20-unit limit")

    let japanese = "こんにちは世界"
    check(Events.unicodeChunks(japanese) == [Array(japanese.utf16)], "japanese text preserved")

    // 10 non-BMP scalars (2 UTF-16 units each = 20) followed by "a": the
    // first chunk must hold complete surrogate pairs, never a dangling one.
    let text = String(repeating: "𠮷", count: 10) + "a"
    check(text.utf16.count == 21, "surrogate fixture size")
    let chunks = Events.unicodeChunks(text)
    check(chunks.map(\.count) == [20, 1], "surrogate-aware chunk sizes")
    check(chunks[0].last == 0xDFB7, "chunk ends with low surrogate (pair kept whole)")
    check(chunks[1] == Array("a".utf16), "remainder after surrogate pairs")

    let down = Events.makeUnicodeEvent(Array("こんにちは".utf16), down: true)
    check(down?.type == .keyDown, "unicode event down")
    let up = Events.makeUnicodeEvent(Array("こんにちは".utf16), down: false)
    check(up?.type == .keyUp, "unicode event up")
}

// MARK: - Result

if failures == 0 {
    print("all tests passed")
} else {
    print("\(failures) failure(s)")
    exit(1)
}
