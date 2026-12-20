# macuse-mcp — agent guide

Instructions for AI agents driving macOS through macuse-mcp. Everything
here is done with the server's own tools — **never AppleScript**. Do not
reach for `osascript`, "tell application … activate", or scripted UI
control: it needs an extra Apple Events permission, is frequently blocked
by security policy, and duplicates what the tools already do.

## The mental model: where each event goes

macOS delivers synthesized input the same way it delivers real input:

- **Keyboard** (`keyboard_press`, `keyboard_type`) goes to whatever app
  currently has **keyboard focus** — the frontmost app's key window.
  Key events **never activate, raise, or switch** anything. There is no
  "send keys to app X": to talk to X, X must be frontmost first.
- **Mouse and scroll** (`mouse_click`, `mouse_scroll`) act on the window
  **under the cursor**, regardless of which app is frontmost. Scrolling
  does not require activation — but it does require the cursor over the
  intended window.
- **A click on any part of a window raises it and activates its app.**
  That is the mouse-only way to focus: click the title bar or another
  safe empty spot of the target window, and its app comes to front.

So the universal flow is: **discover → aim → focus (if needed) → act.**

**Focus only when you actually need it.** Raising a window changes what
the user is looking at — an unrequested activation is disruptive. Mouse
and scroll actions work on background windows without raising anything:
to scroll a page, or click inside a visible-but-background window, just
move the cursor there. Only keyboard input (and menu-bar interactions)
requires the app to be frontmost. Example: scrolling a background
Safari window to read or screenshot its content needs **no** focus —
aim the cursor and scroll; activating Safari would be wrong, not just
unnecessary.

## Step 1: discover

Use `window_get` (one app) or `window_list` (everything). Both are
read-only: no activation, no movement. They return position and size in
global display coordinates — the same space `mouse_move` accepts — so
you can compute click points from them directly.

- On-screen window: click target = `x + inset`, `y + inset` with your
  chosen insets.
- `is_minimized: true` or an app with no on-screen window: clicking
  cannot reach it; tell the user instead of guessing. The same applies
  to a window that lives on **another Space**: the discovery tools may
  still report it with `is_minimized: false`, but a click can only act
  on the current Space. If clicks on a reported window keep landing on
  other windows (frontmost changes to something else), assume it is on
  another Space and tell the user — don't keep probing.
- If the running build exposes only the seven input tools (no
  `window_list`/`window_get`), do not guess coordinates — ask the user
  where the window is, or for permission to click a spot they name.

## Step 2: aim and focus (mouse only, only when needed)

If your next action is mouse- or scroll-based, skip the click-to-focus —
just aim the cursor. Bring a window to front only when you are about to
send keyboard events to it (or when its windows are entirely covered and
you need them raised for the user to see).

To bring a window to front, click a spot that is **part of the window
but touches nothing**:

- **Title bar / toolbar gaps.** The top ~28 pt of a window is chrome.
  Traffic-light buttons occupy the leftmost ~80 pt; other toolbar
  buttons and address fields sit nearby. Safe: the gap just right of
  the traffic lights (about `x + 90…120`, `y + 14`) or the far end of
  the chrome row.
- **Empty content margins.** The corner of a page, well inside the
  window: keep **≥ 50 px from every window edge** to stay clear of
  rounded corners and resize zones, and ≥ 8 px from any visible icon.
- **Hover-revealed chrome.** Verified case: iPhone Mirroring hides its
  title bar and reveals it only while the mouse hovers over the window;
  a click at chrome coordinates while the bar is hidden passes through
  to whatever is underneath (often the desktop) and raises nothing. The
  same pattern is likely in other chrome-hiding UIs (video players,
  fullscreen apps), but is not confirmed there. So: hover first
  (`mouse_move` over the window, then onto the bar area), then click.
  If a click on reported window coordinates raises a different app or
  Finder, suspect hidden chrome before suspecting bad bounds.
- **Never click page content** unless you intend to interact with it —
  a content click can follow a link, press a button, or move focus.
- **Never screenshot the screen and click on what you saw.** The layout
  can change between capture and click, screen-capture permission
  prompts may appear, and a screenshot is enormously more expensive
  (tokens) than the equivalent text from `window_get` or `lsappinfo`.
  If something is only knowable visually, ask the user.

One click is enough — the window raises and its app activates.

## Step 3: act

### Scroll (no activation required)

1. `mouse_move` over the target window's content first — scrolling
   affects the window under the cursor. A scroll that "does nothing"
   almost always means the cursor sat over a different window (e.g. a
   terminal in the middle of the screen). When unsure where to park the
   cursor, a screen quadrant away from overlapping windows —
   `(width/4, height/4)` — is a safe default. `mouse_move`'s result
   includes the screen bounds, so you can compute positions.
2. `delta_y < 0` scrolls **down**, `delta_y > 0` up. The user's natural
   scrolling preference does not invert synthesized wheel events.
3. One screenful ≈ display height (from `mouse_move`'s result) minus
   ~100 px of window chrome: on a 900 pt display, `delta_y: -800`.
4. A single large delta arrives as one jump, not an animation, and
   sites that hijack wheel events (X/Twitter, custom-scroll SPAs) may
   swallow it entirely. Send ~10 equal deltas instead — e.g. ten ×
   `delta_y: -80` on a 900 pt display — which apps animate like a real
   wheel.
5. `delta_x` (horizontal) uses the same convention, positive scrolling
   right. Horizontal behavior is less battle-tested than vertical.

### Type and press keys

- Focus first: keys land in the frontmost app (see Step 2).
- `keyboard_type` delivers Unicode as-is, including newlines and
  non-ASCII text; a few apps ignore typed newlines — send
  `keyboard_press` with `return` when that happens.
- Secure input fields (password prompts with Secure Input enabled) may
  ignore synthetic keyboard events by design.

## Verifying without screenshots and without AppleScript

- **Window positions/titles:** `window_get` / `window_list`.
- **Frontmost app:** `lsappinfo front` from the shell returns the front
  ASN; `lsappinfo info -only name <ASN>` prints its display name. This
  is a plain CLI, not AppleScript, and needs no extra permission.
- The cursor's own position: `mouse_position`.
- **No screenshots at all** unless the user explicitly asks for one —
  they are the most expensive way (in tokens) to learn anything these
  tools report as text, and they go stale immediately.

## Anti-patterns

| Do not | Why |
| --- | --- |
| `osascript` / AppleScript for anything the tools can do | Extra permission, often blocked, defeats the design |
| `keyboard_press` to raise a window | Key events cannot activate an app |
| Screenshot → pick coordinates → click | Layout shifts between capture and click; triggers screen-recording prompts |
| Click content coordinates "just to focus" | May follow links or press buttons |
| Focusing before mouse/scroll actions | Works on background windows; activation steals the user's screen for nothing |
| Click guessed coordinates | You may click another window entirely |

## Permissions

- **Input events** (click, scroll, type, press) require the macOS
  **Accessibility** permission for the process running macuse-mcp;
  posting fails without it. Who must be trusted (the *responsible
  process*: the launching client or terminal) and how to keep the grant
  stable across rebuilds is covered in the README's "macOS Accessibility
  permission" section — don't re-derive it, point the user there.
- **Window listing needs no permission.** Window *titles* come with
  Screen Recording permission, with an Accessibility fallback — fields
  the OS won't provide are `null`, never fabricated.
