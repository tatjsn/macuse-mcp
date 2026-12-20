// macuse-mcp: a minimal native macOS mouse/keyboard/window MCP server.
//
// Speaks MCP over stdio. stdout carries only protocol traffic; diagnostics
// go to stderr. Input is synthesized with CoreGraphics events, which
// requires macOS Accessibility permission; the window tools only read —
// CGWindowList needs no permission, and Accessibility is consulted (without
// prompting) for titles and minimized state when already trusted.
// See README.md.

import CoreGraphics
import Foundation
import MCP

import MacuseCore

let serverVersion = "1.1.0"

func log(_ message: String) {
    FileHandle.standardError.write(Data(("macuse-mcp: \(message)\n").utf8))
}

// Standard process signals: exit cleanly. A stdio server has no persistent
// state beyond the current message, and the SDK flushes each message.
signal(SIGINT) { _ in exit(0) }
signal(SIGTERM) { _ in exit(0) }
signal(SIGHUP) { _ in exit(0) }

let server = Server(name: "macuse-mcp", version: serverVersion)

// MARK: - Helpers

/// Tool failure text with permission guidance. Also asks macOS to show the
/// Accessibility prompt, which is attributed to the app that launched us.
func permissionResult() -> CallTool.Result {
    Accessibility.requestTrust()
    return .error(
        "macOS Accessibility permission is required to synthesize input events. "
            + "Grant it in System Settings > Privacy & Security > Accessibility to the app "
            + "that launched macuse-mcp (your MCP client, or the terminal it runs in), "
            + "then retry.")
}

/// Permission preflight for every tool that injects events.
func preflight() -> CallTool.Result? {
    Accessibility.isTrusted() ? nil : permissionResult()
}

func boundsDescription() -> String {
    Validation.describe(Events.displayBounds())
}

/// Compact JSON for tool results that return structured values.
func json<T: Encodable>(_ value: T) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    guard let data = try? encoder.encode(value) else { return "[]" }
    return String(decoding: data, as: UTF8.self)
}

/// Explains a failed `window_get` lookup by listing what is actually open.
func noWindowMessage(appName: String, windowName: String?) async -> String {
    let open = await Windows.list()
    let names = Dictionary(grouping: open, by: \.appName)
        .map { "\($0.key) (\($0.value.count) window\($0.value.count == 1 ? "" : "s"))" }
        .sorted()
        .joined(separator: ", ")
    var message = "window_get: no window for app '\(appName)'"
    if let windowName { message += " titled '\(windowName)'" }
    message += names.isEmpty
        ? "; no application windows are open."
        : "; applications with windows: \(names)."
    if windowName != nil {
        message += " Window titles require Screen Recording or Accessibility "
            + "permission; without either, only app_name can match."
    }
    return message
}

// MARK: - Tool argument types
//
// Decoded by the SDK; missing or mistyped arguments are reported back to
// the model as tool errors automatically.

struct MoveArgs: Decodable, Sendable { let x: Int; let y: Int }
struct ClickArgs: Decodable, Sendable { let button: String; let x: Int?; let y: Int? }
struct PositionArgs: Decodable, Sendable { let x: Int?; let y: Int? }
struct ScrollArgs: Decodable, Sendable {
    let deltaX: Int
    let deltaY: Int
    enum CodingKeys: String, CodingKey {
        case deltaX = "delta_x"
        case deltaY = "delta_y"
    }
}
struct KeyArgs: Decodable, Sendable { let key: String }
struct TextArgs: Decodable, Sendable { let text: String }
struct WindowListArgs: Decodable, Sendable {
    let appName: String?
    let includeMinimized: Bool?
    enum CodingKeys: String, CodingKey {
        case appName = "app_name"
        case includeMinimized = "include_minimized"
    }
}
struct WindowGetArgs: Decodable, Sendable {
    let appName: String
    let windowName: String?
    enum CodingKeys: String, CodingKey {
        case appName = "app_name"
        case windowName = "window_name"
    }
}

// MARK: - Tools

await server.addTool(
    Tool(
        name: "mouse_position",
        description: "Report the cursor position as {\"x\":…,\"y\":…} in global screen "
            + "coordinates (origin at the top-left of the main display, y increasing downward)."
    )
) { _, _ in
    let p = Events.cursorPosition()
    return .text("{\"x\":\(Int(p.x)),\"y\":\(Int(p.y))}")
}

await server.addTool(
    Tool(
        name: "mouse_move",
        description: "Move the cursor to absolute screen coordinates. Origin at the "
            + "top-left of the main display, y increasing downward. "
            + "Call mouse_position first to learn valid coordinates.",
        inputSchema: [
            "type": "object",
            "properties": [
                "x": ["type": "integer", "description": "Target x coordinate"],
                "y": ["type": "integer", "description": "Target y coordinate"],
            ],
            "required": ["x", "y"],
        ]
    ),
    arguments: MoveArgs.self
) { args, _ in
    if let denied = preflight() { return denied }
    let bounds = Events.displayBounds()
    switch Validation.point(x: args.x, y: args.y, in: bounds) {
    case .success(let point):
        try Events.moveCursor(to: point)
        let p = Events.cursorPosition()
        return .text(
            "Moved to (\(Int(p.x)), \(Int(p.y))). Screen bounds: \(boundsDescription()).")
    case .failure(let message):
        return .error("mouse_move: \(message). Screen bounds: \(boundsDescription()).")
    }
}

await server.addTool(
    Tool(
        name: "mouse_click",
        description: "Click a mouse button. If x and y are given, moves the cursor "
            + "there first; otherwise clicks at the current cursor position.",
        inputSchema: [
            "type": "object",
            "properties": [
                "button": ["type": "string", "enum": ["left", "right"]],
                "x": ["type": "integer", "description": "Optional x coordinate"],
                "y": ["type": "integer", "description": "Optional y coordinate"],
            ],
            "required": ["button"],
        ]
    ),
    arguments: ClickArgs.self
) { args, _ in
    if let denied = preflight() { return denied }

    let button: CGMouseButton
    switch Validation.button(args.button) {
    case .success(let b): button = b
    case .failure(let message): return .error("mouse_click: \(message)")
    }

    var target: CGPoint? = nil
    if args.x != nil || args.y != nil {
        guard let x = args.x, let y = args.y else {
            return .error("mouse_click: provide both x and y, or neither")
        }
        let bounds = Events.displayBounds()
        switch Validation.point(x: x, y: y, in: bounds) {
        case .success(let point): target = point
        case .failure(let message):
            return .error("mouse_click: \(message). Screen bounds: \(boundsDescription()).")
        }
    }

    try Events.click(button: button, at: target)
    let p = Events.cursorPosition()
    return .text("Clicked \(args.button) at (\(Int(p.x)), \(Int(p.y))).")
}

await server.addTool(
    Tool(
        name: "mouse_double_click",
        description: "Double-click the left mouse button. If x and y are given, "
            + "moves the cursor there first.",
        inputSchema: [
            "type": "object",
            "properties": [
                "x": ["type": "integer", "description": "Optional x coordinate"],
                "y": ["type": "integer", "description": "Optional y coordinate"],
            ],
        ]
    ),
    arguments: PositionArgs.self
) { args, _ in
    if let denied = preflight() { return denied }

    var target: CGPoint? = nil
    if args.x != nil || args.y != nil {
        guard let x = args.x, let y = args.y else {
            return .error("mouse_double_click: provide both x and y, or neither")
        }
        let bounds = Events.displayBounds()
        switch Validation.point(x: x, y: y, in: bounds) {
        case .success(let point): target = point
        case .failure(let message):
            return .error(
                "mouse_double_click: \(message). Screen bounds: \(boundsDescription()).")
        }
    }

    try Events.doubleClick(at: target)
    let p = Events.cursorPosition()
    return .text("Double-clicked at (\(Int(p.x)), \(Int(p.y))).")
}

await server.addTool(
    Tool(
        name: "mouse_scroll",
        description: "Scroll by pixel deltas: positive delta_y scrolls up, "
            + "positive delta_x scrolls right.",
        inputSchema: [
            "type": "object",
            "properties": [
                "delta_x": ["type": "integer", "description": "Horizontal pixels"],
                "delta_y": ["type": "integer", "description": "Vertical pixels"],
            ],
            "required": ["delta_x", "delta_y"],
        ]
    ),
    arguments: ScrollArgs.self
) { args, _ in
    if let denied = preflight() { return denied }
    switch Validation.scrollDeltas(x: args.deltaX, y: args.deltaY) {
    case .success(let (dx, dy)):
        try Events.scroll(deltaX: dx, deltaY: dy)
        return .text("Scrolled delta_x=\(dx), delta_y=\(dy).")
    case .failure(let message):
        return .error("mouse_scroll: \(message)")
    }
}

await server.addTool(
    Tool(
        name: "keyboard_press",
        description: "Press a key or hotkey. Combine modifiers with '+': "
            + "'ctrl+c', 'cmd+shift+3', 'alt+tab'. "
            + "Modifiers: shift, ctrl, alt, option, cmd, command, fn. "
            + "Supported keys: " + KeyMap.supportedList + ".",
        inputSchema: [
            "type": "object",
            "properties": [
                "key": ["type": "string", "description": "Key name, e.g. 'return', 'a', 'ctrl+c'"]
            ],
            "required": ["key"],
        ]
    ),
    arguments: KeyArgs.self
) { args, _ in
    if let denied = preflight() { return denied }
    switch KeyMap.parse(args.key) {
    case .success(let sequence):
        try Events.pressKey(sequence)
        return .text("Pressed '\(args.key)'.")
    case .failure(let message):
        return .error("keyboard_press: \(message)")
    }
}

await server.addTool(
    Tool(
        name: "keyboard_type",
        description: "Type text as Unicode keyboard events, including non-ASCII "
            + "text such as Japanese. The text itself is never logged.",
        inputSchema: [
            "type": "object",
            "properties": [
                "text": ["type": "string", "description": "Text to type (max 10,000 UTF-16 code units)"]
            ],
            "required": ["text"],
        ]
    ),
    arguments: TextArgs.self
) { args, _ in
    if let denied = preflight() { return denied }
    switch Validation.typedText(args.text) {
    case .success(let text):
        try Events.typeText(text)
        return .text("Typed \(text.count) characters.")
    case .failure(let message):
        return .error("keyboard_type: \(message)")
    }
}

await server.addTool(
    Tool(
        name: "window_list",
        description: "List open windows, front to back. Each window carries "
            + "window_id, app_name, bundle_id, pid, title, position (x, y) and "
            + "size (width, height) in global coordinates (origin at the top-left "
            + "of the main display, y increasing downward), and is_minimized. "
            + "Fields the OS could not provide are null, never zero. Window "
            + "titles need Screen Recording or Accessibility permission; "
            + "listing itself needs no permission.",
        inputSchema: [
            "type": "object",
            "properties": [
                "app_name": [
                    "type": "string",
                    "description": "Filter by application name (case-insensitive; exact matches preferred)",
                ],
                "include_minimized": [
                    "type": "boolean",
                    "description": "Also include off-screen windows (minimized or on another Space); default false",
                ],
            ],
        ]
    ),
    arguments: WindowListArgs.self
) { args, _ in
    // Read-only discovery: no Accessibility preflight, no prompt.
    let windows = await Windows.list(
        appName: args.appName, includeMinimized: args.includeMinimized ?? false)
    return .text(json(windows))
}

await server.addTool(
    Tool(
        name: "window_get",
        description: "Find windows of one application: app_name is required "
            + "(case-insensitive, exact matches preferred); window_name "
            + "optionally filters by window title (case-insensitive). Returns "
            + "the same fields as window_list; multiple matches return "
            + "multiple entries, no match is an error. Off-screen windows are "
            + "considered too, so minimized windows are findable.",
        inputSchema: [
            "type": "object",
            "properties": [
                "app_name": [
                    "type": "string",
                    "description": "Application name, e.g. 'Safari'",
                ],
                "window_name": [
                    "type": "string",
                    "description": "Window title to match (case-insensitive)",
                ],
            ],
            "required": ["app_name"],
        ]
    ),
    arguments: WindowGetArgs.self
) { args, _ in
    let windows = await Windows.get(appName: args.appName, windowName: args.windowName)
    if windows.isEmpty {
        return .error(await noWindowMessage(appName: args.appName, windowName: args.windowName))
    }
    return .text(json(windows))
}

// MARK: - Run

if !Accessibility.isTrusted() {
    log(
        "warning: not trusted for Accessibility; input tools will fail until "
            + "permission is granted to the launching app (see README.md)")
}

try await server.start(transport: StdioTransport())
do {
    // Returns when stdin closes; throws when reading it fails.
    try await server.waitUntilFinished()
} catch {
    log("error: \(error)")
    exit(1)
}
