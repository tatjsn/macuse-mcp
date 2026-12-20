# macuse-mcp

A minimal, native macOS MCP server for mouse and keyboard control and
window discovery.
Single static-ish executable, MCP over stdio, built with Swift Package
Manager and Apple's [official Swift MCP SDK](https://github.com/modelcontextprotocol/swift-sdk)
(pinned to the 1.0.0 release line). Input events are synthesized with
CoreGraphics (`CGEvent`) — no AppleScript, no Python/Node runtime, no
daemon, no GUI, no network listener.

## Tools

| Tool | Arguments | What it does |
| --- | --- | --- |
| `mouse_position` | — | Reports the cursor position as `{"x":…,"y":…}` |
| `mouse_move` | `x`, `y` (int) | Moves the cursor to absolute screen coordinates |
| `mouse_click` | `button` ("left"/"right"), optional `x`, `y` | Clicks; moves to `x,y` first if given |
| `mouse_double_click` | optional `x`, `y` | Left double-click (click state 1 then 2) |
| `mouse_scroll` | `delta_x`, `delta_y` (int) | Pixel-unit scroll; positive `delta_y` scrolls up |
| `keyboard_press` | `key` (string) | Presses a key or hotkey, e.g. `return`, `ctrl+c` |
| `keyboard_type` | `text` (string) | Types Unicode text (Japanese etc. works), max 10,000 UTF-16 units |
| `window_list` | optional `app_name`, `include_minimized` | Lists open windows: id, app, bundle id, pid, title, position, size, minimized |
| `window_get` | `app_name` (required), optional `window_name` | Finds windows of one app, with position and size |

Coordinates are **global display coordinates**: the origin is the top-left
corner of the main display and y increases downward — the same space
`mouse_position` reports and `mouse_move` accepts. Coordinates are
validated against the union of all display bounds.

`keyboard_press` keys: `a`–`z`, `0`–`9`, punctuation names
(`comma`, `period`, `slash`, `minus`, `equal`, `grave`, …), `return`/`enter`,
`escape`/`esc`, `tab`, `space`, `backspace`, `delete` (forward), `home`,
`end`, `pageup`, `pagedown`, arrows (`left`/`right`/`up`/`down`), `f1`–`f12`,
`capslock`, `help`. Modifiers combine with `+`:
`shift`, `ctrl`, `alt`/`option`, `cmd`/`command`, `fn` —
e.g. `cmd+shift+3`, `alt+tab`.

## Window discovery

`window_list` and `window_get` are read-only: they report what is on screen
and move nothing, click nothing, activate nothing. Coordinates use the same
global display space as the mouse tools — origin at the top-left of the main
display, y increasing downward. CoreGraphics window bounds and Accessibility
positions already use that convention, so no conversion happens.

### Who provides what

| Field | Source |
| --- | --- |
| `window_id`, `app_name`, `pid`, `x`, `y`, `width`, `height` | CoreGraphics (`CGWindowListCopyWindowInfo`) |
| `bundle_id` | `NSWorkspace.shared.runningApplications` |
| `title` | CoreGraphics (`kCGWindowName`), or the Accessibility API (`kAXTitleAttribute`) when Screen Recording is not granted |
| `is_minimized` | `false` for on-screen windows; otherwise the Accessibility API (`kAXMinimizedAttribute`) |

CoreGraphics is the primary enumerator: only layer-0 windows (normal
application windows) are returned, so menu bar items, Dock tiles, desktop
icons and other window-server layers never appear. The Accessibility API
(`AXUIElementCreateApplication`, `kAXWindowsAttribute`) supplements it per
application to read titles and the minimized state of off-screen windows.

### `window_list`

Arguments:

- `app_name` (string, optional): filter by application name, case-insensitive.
- `include_minimized` (boolean, optional, default `false`): also report
  off-screen windows (minimized, or on another Space).

Returns a JSON array of window objects. A field the OS could not provide is
`null` — never a fabricated zero or `false`:

```json
{
  "window_id": 42,
  "app_name": "Safari",
  "bundle_id": "com.apple.Safari",
  "pid": 1234,
  "title": "Example",
  "x": 12, "y": 34,
  "width": 560, "height": 320,
  "is_minimized": false
}
```

Example calls:

```json
{"name": "window_list", "arguments": {}}
{"name": "window_list", "arguments": {"app_name": "safari"}}
{"name": "window_list", "arguments": {"app_name": "safari", "include_minimized": true}}
```

### `window_get`

Arguments:

- `app_name` (string, required): application name, case-insensitive; exact
  matches are preferred over partial ones.
- `window_name` (string, optional): window title, case-insensitive; exact
  matches preferred.

Returns the same window objects as `window_list`. All matching windows are
returned; if none match, the tool returns an MCP error listing the
applications that currently have windows. Off-screen windows are considered,
so minimized windows are findable.

Example calls:

```json
{"name": "window_get", "arguments": {"app_name": "Safari"}}
{"name": "window_get", "arguments": {"app_name": "safari", "window_name": "apple"}}
```

### Permissions and limitations

- **Listing windows needs no permission.** `CGWindowListCopyWindowInfo`
  enumerates visible windows for any process, and the window tools never
  trigger a permission prompt for passive reads.
- **Window titles** are only delivered by CoreGraphics with *Screen
  Recording* permission (a macOS policy, not ours). macuse-mcp falls back to
  the Accessibility API for titles — that needs the Accessibility permission
  described above.
- **Minimized state** of off-screen windows comes from the Accessibility
  API. Without that permission the field is simply `null`; accessibility
  reads to unresponsive applications time out after 2 seconds.
- An off-screen window is not necessarily minimized — it may belong to a
  hidden app or live on another Space. When Accessibility cannot correlate
  it, `is_minimized` stays `null`.
- Discovery only: no activation, moving, resizing, or clicking.

## Requirements

- macOS 15 or later (the floor of the MCP SDK; universal: x86_64 and arm64)
- Swift 6.2.3 or later. **Command Line Tools suffice** — full Xcode is not
  needed: `xcode-select --install`

## Build

```sh
swift build -c release
.build/release/macuse-mcp            # the executable
```

Universal binary (x86_64 + arm64). `--arch` needs full Xcode (it drives
xcbuild); with Command Line Tools only, build each arch with `--triple`
and combine — the result is identical:

```sh
swift build -c release                                  # native arch
mv .build/release/macuse-mcp /tmp/macuse-mcp-x86_64
swift build -c release --triple arm64-apple-macosx      # cross-arch
lipo -create /tmp/macuse-mcp-x86_64 .build/release/macuse-mcp \
  -output /tmp/macuse-mcp-universal
lipo -info /tmp/macuse-mcp-universal    # x86_64 arm64
```

Run the automated tests (argument validation, key parsing, event
construction, Unicode chunking, window parsing and matching):

```sh
swift run macuse-mcp-tests
```

The tests are a plain executable rather than an XCTest/Testing target,
because Command Line Tools ship neither testing framework.

## MCP client configuration

Generic stdio configuration:

```json
{
  "mcpServers": {
    "macuse-mcp": {
      "command": "/absolute/path/to/macuse-mcp"
    }
  }
}
```

OpenCode:

```sh
opencode mcp add macuse-mcp --global -- /absolute/path/to/macuse-mcp
```

Claude Desktop / Cursor: add the JSON snippet above to the client's MCP
settings, then restart the client.

## macOS Accessibility permission (required)

Synthesizing mouse/keyboard events and warping the cursor require the
process to be **trusted** under macOS's Accessibility (TCC) policy. This is a
hard requirement of macOS; macuse-mcp does not and cannot bypass it.

**Who gets the permission — the important part.** macOS attributes the
trust check to the *responsible process*: the app that launched the server.
A bare command-line executable launched through a client's stdio transport
does **not** get a predictable identity of its own, so:

- Launched by a GUI MCP client (Claude Desktop, Cursor, OpenCode Desktop,
  …) → the **client app** must be enabled in
  *System Settings > Privacy & Security > Accessibility*.
- Launched from a terminal → the **terminal** (Terminal.app, iTerm2, …)
  must be enabled.

The first time an input tool runs without trust, the server triggers the
standard system prompt (attributed to the launching app) and returns an
MCP tool error explaining what to grant. `mouse_position` works without
permission.

**Identity stability.** TCC records code-signing identity. A bare
executable built and ad-hoc signed by SwiftPM is identified by its
code-directory hash and path, so **moving or rebuilding the binary
invalidates a grant made directly to it**. In practice you avoid this by
granting to the launching app (its signed identity is stable). If you
rebuild often and launch macuse-mcp directly, give the binary a stable
identity by signing it with a self-signed code-signing certificate from
your login keychain:

```sh
codesign --force --sign "your-codesign-cert-name" \
  --identifier "com.macuse.mcp" .build/release/macuse-mcp
```

A grant made to that certificate+identifier then survives rebuilds
(re-sign after each build).

## Agent guidance

Behavioral rules for AI agents — focusing windows with the mouse, scroll
signs and magnitudes, typing quirks, verification, anti-patterns — live
in [docs/AGENT-GUIDE.md](docs/AGENT-GUIDE.md) as the single source of
truth. Agents can also fetch it directly:
`https://raw.githubusercontent.com/tatjsn/macuse-mcp/main/docs/AGENT-GUIDE.md`.
Edit agent-facing rules there, not here.

## Operational notes

- **stdout is protocol-only.** All diagnostics go to stderr; typed text and
  key names are never logged.
- **Graceful shutdown.** The server exits when stdin closes, and handles
  `SIGINT`/`SIGTERM`/`SIGHUP` with a clean exit.
- **Unicode typing** is delivered as Unicode keyboard events in chunks of
  20 UTF-16 code units (never splitting a surrogate pair).
- **No sandbox.** The executable is not sandboxed and, with the
  Accessibility grant described above, can type and click anywhere you can.

## Security

- stdio only — no network listener, no shell execution, no arbitrary
  event injection API: only the nine fixed tools above.
- All arguments are validated (bounds, button names, key names, text
  limits, Int32 scroll ranges); failures return descriptive tool errors
  the model can correct.
- The binary reads no files and writes none.

## Project layout

```
Package.swift                    SwiftPM manifest (SDK pinned: 1.0.0 line)
Sources/MacuseCore/              Key map, validation, CGEvent construction/posting, window discovery
Sources/macuse-mcp/main.swift    MCP server + the nine tools
Tests/macuse-mcp-tests/          Automated tests (plain executable)
```
