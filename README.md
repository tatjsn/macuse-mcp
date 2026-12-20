# macuse-mcp

A minimal, native macOS MCP server for mouse and keyboard control.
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
construction, Unicode chunking):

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

## Scrolling guide

- **Target first**: scrolling affects the window **under the cursor**, not
  the frontmost app. `mouse_move` the cursor over the intended content
  before scrolling. If a scroll "does nothing", the almost-always cause is
  that the cursor was parked over the wrong window (e.g. a terminal that
  sits in the middle of the screen). A screen quadrant away from
  overlapping windows — e.g. `(width/4, height/4)` — is a safe default.
- **Sign**: `delta_y < 0` scrolls **down** (content moves up, you move
  toward the bottom of the page); `delta_y > 0` scrolls **up**. The
  user's *natural scrolling* preference does **not** invert synthesized
  wheel events — negative is always down.
- **One screenful** ≈ the display height minus window chrome; on a
  900 pt display, `delta_y: -800` is a good one-screen figure.
  `mouse_move`'s tool result includes the screen bounds, so a caller can
  compute positions and magnitudes from it.
- **Magnitude**: a single large delta arrives as one jump. Callers that
  want smooth scrolling should issue several smaller deltas in sequence
  (e.g. 40 × `-15`), which apps animate like a real wheel.
- **Sites that hijack wheel events** (Twitter/X, some SPAs with custom
  scroll containers) may swallow single large deltas; prefer smaller
  repeated deltas there.
- `delta_x` (horizontal) uses the same convention, positive scrolling
  right. Horizontal behavior is less battle-tested than vertical.

## Operational notes

- **stdout is protocol-only.** All diagnostics go to stderr; typed text and
  key names are never logged.
- **Graceful shutdown.** The server exits when stdin closes, and handles
  `SIGINT`/`SIGTERM`/`SIGHUP` with a clean exit.
- **Scroll direction.** `delta_y > 0` scrolls up, `delta_y < 0` scrolls
  down; the user's "natural scrolling" preference does not apply to
  synthesized wheel events. See the Scrolling guide above.
- **Unicode typing** is delivered as Unicode keyboard events in chunks of
  20 UTF-16 code units (never splitting a surrogate pair). Newlines in
  typed text are delivered as-is; a few apps ignore them — send
  `keyboard_press` with `return` if that happens.
- **Secure input fields** (password prompts with `Secure Input` enabled)
  may ignore synthetic keyboard events by design.
- **No sandbox.** The executable is not sandboxed and, with the
  Accessibility grant described above, can type and click anywhere you can.

## Security

- stdio only — no network listener, no shell execution, no arbitrary
  event injection API: only the seven fixed tools above.
- All arguments are validated (bounds, button names, key names, text
  limits, Int32 scroll ranges); failures return descriptive tool errors
  the model can correct.
- The binary reads no files and writes none.

## Project layout

```
Package.swift                    SwiftPM manifest (SDK pinned: 1.0.0 line)
Sources/MacuseCore/              Key map, validation, CGEvent construction/posting
Sources/macuse-mcp/main.swift    MCP server + the seven tools
Tests/macuse-mcp-tests/          Automated tests (plain executable)
```
