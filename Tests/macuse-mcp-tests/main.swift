// Automated tests for argument validation, event construction, and window
// discovery (parsing, matching, merging; see the sections below).
//
// Deliberately a plain executable, not an XCTest/Testing target: Command
// Line Tools ship neither framework, and this project must build with
// CLT alone. Run with:
//
//   swift run macuse-mcp-tests
//
// Exits 0 when every check passes, 1 otherwise.

import CoreGraphics
import Foundation

import MacuseCore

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

// MARK: - Windows: parsing CGWindowList dictionaries

do {
    let dict: [String: Any] = [
        kCGWindowOwnerName as String: "Safari",
        kCGWindowOwnerPID as String: 1234,
        kCGWindowNumber as String: 42,
        kCGWindowName as String: "Example — Document",
        kCGWindowLayer as String: 0,
        kCGWindowIsOnscreen as String: true,
        // Same key/value shape CGRectMakeDictionaryRepresentation produces.
        kCGWindowBounds as String: ["X": 12, "Y": 34, "Width": 560, "Height": 320],
    ]
    let window = Windows.parse(dict)
    check(window?.appName == "Safari", "parse app name")
    check(window?.pid == 1234, "parse pid")
    check(window?.windowId == 42, "parse window id")
    check(window?.title == "Example — Document", "parse title")
    check(window?.x == 12 && window?.y == 34, "parse position")
    check(window?.width == 560 && window?.height == 320, "parse size")
    check(window?.isMinimized == false, "onscreen window is not minimized")
    check(window?.bundleId == nil, "bundle id comes from NSWorkspace, not CG")

    check(Windows.parse([String: Any]()) == nil, "dictionary without owner/pid rejected")

    var offscreen = dict
    offscreen[kCGWindowIsOnscreen as String] = false
    check(
        Windows.parse(offscreen)?.isMinimized == nil,
        "offscreen is not the same as minimized before AX says so")
    offscreen.removeValue(forKey: kCGWindowIsOnscreen as String)
    check(
        Windows.parse(offscreen)?.isMinimized == nil,
        "missing onscreen flag means unknown minimized state")
}

// MARK: - Windows: name matching

do {
    check(Windows.match("Safari", for: "safari") == .exact, "exact match is case-insensitive")
    check(Windows.match("Google Chrome", for: "chrome") == .partial, "substring match is partial")
    check(Windows.match("Safari", for: "Chrome") == .none, "mismatch")
    check(Windows.match(nil, for: "anything") == .none, "nil name never matches")

    let sameApp = [
        Windows.WindowInfo(appName: "Notes", pid: 1, title: "Shopping List"),
        Windows.WindowInfo(appName: "notes", pid: 2, title: "Ideas"),
        Windows.WindowInfo(appName: "Unread News", pid: 3, title: "Daily"),
    ]
    let byApp = Windows.filtered(byAppName: "NOTES", in: sameApp)
    check(byApp.count == 2, "app filter is case-insensitive")
    check(
        Set(byApp.map(\.pid)) == [1, 2],
        "multiple windows of one application are all kept")

    let mixed = [
        Windows.WindowInfo(appName: "Chrome", pid: 1),
        Windows.WindowInfo(appName: "Google Chrome", pid: 2),
    ]
    check(
        Windows.filtered(byAppName: "chrome", in: mixed).map(\.pid) == [1],
        "exact app match preferred over partial")
    check(
        Windows.filtered(byAppName: "chrome helper", in: mixed).isEmpty,
        "query must appear inside the name")
}

// MARK: - Windows: title matching

do {
    let safari = [
        Windows.WindowInfo(appName: "Safari", pid: 1, title: "Apple"),
        Windows.WindowInfo(appName: "Safari", pid: 1, title: "MCP Documentation"),
        Windows.WindowInfo(appName: "Safari", pid: 1, title: nil),
    ]
    check(
        Windows.find(appName: "safari", windowName: nil, in: safari).count == 3,
        "no title filter keeps every window, untitled included")
    check(
        Windows.find(appName: "SAFARI", windowName: "apple", in: safari).first?.title == "Apple",
        "title match is case-insensitive")
    check(
        Windows.find(appName: "safari", windowName: "documentation", in: safari)
            .first?.title == "MCP Documentation",
        "title partial match")
    check(
        Windows.find(appName: "safari", windowName: "nomatch", in: safari).isEmpty,
        "unknown title matches nothing")
    check(
        Windows.find(appName: "Finder", windowName: nil, in: safari).isEmpty,
        "unknown app matches nothing")
    check(
        Windows.find(
            appName: "safari", windowName: "apple",
            in: safari.filter { $0.title == nil }).isEmpty,
        "missing title never matches")

    let titled = [
        Windows.WindowInfo(appName: "A", pid: 1, title: "Pineapple"),
        Windows.WindowInfo(appName: "A", pid: 2, title: "Apple"),
    ]
    check(
        Windows.find(appName: "a", windowName: "apple", in: titled).map(\.pid) == [2],
        "exact title preferred over partial")
}

// MARK: - Windows: AX merge and CG→AX matching

do {
    // CG and AX share the global top-left coordinate system, so geometry is
    // passed through unchanged — the merge only fills missing fields.
    let cg = Windows.WindowInfo(appName: "Terminal", pid: 7, x: 10, y: 20, width: 300, height: 200)
    let ax = Windows.AXWindow(
        title: "zsh", minimized: true,
        bounds: CGRect(x: 10, y: 20, width: 300, height: 200))

    let filled = Windows.merged(cg: cg, ax: ax)
    check(filled.title == "zsh", "AX fills a missing title")
    check(filled.isMinimized == true, "AX fills the minimized state")
    check(filled.x == 10 && filled.width == 300, "AX never changes CG geometry")

    check(Windows.merged(cg: cg, ax: nil) == cg, "no AX data leaves the window untouched")

    let unavailable = Windows.merged(
        cg: Windows.WindowInfo(appName: "T", pid: 8),
        ax: Windows.AXWindow(title: nil, minimized: nil, bounds: nil))
    check(
        unavailable.title == nil && unavailable.isMinimized == nil,
        "inaccessible AX attributes stay nil, not zero or false")

    let candidates = [
        Windows.AXWindow(
            title: "Other", minimized: false,
            bounds: CGRect(x: 500, y: 500, width: 100, height: 100)),
        Windows.AXWindow(
            title: "zsh", minimized: true,
            bounds: CGRect(x: 10, y: 20, width: 300, height: 200)),
    ]
    check(
        Windows.axWindow(matching: cg, in: candidates) == candidates[1],
        "AX window matched by bounds")
    check(
        Windows.axWindow(matching: Windows.WindowInfo(appName: "T", pid: 7, title: "zsh"), in: candidates)
            == candidates[1],
        "AX window matched by title when bounds differ")
    check(
        Windows.axWindow(matching: Windows.WindowInfo(appName: "T", pid: 9), in: candidates) == nil,
        "no AX match without bounds or title to go on")
}

// MARK: - Windows: live enumeration (no assumptions about which apps run)

do {
    let visible = await Windows.list()
    check(visible.allSatisfy { $0.isMinimized == false }, "visible windows are not minimized")
    check(visible.allSatisfy { $0.pid > 0 }, "windows carry a pid")

    let unknown = await Windows.list(appName: "no-such-app-1234")
    check(unknown.isEmpty, "filter for a non-running app yields nothing")
}

// MARK: - Result

if failures == 0 {
    print("all tests passed")
} else {
    print("\(failures) failure(s)")
    exit(1)
}
