import CoreGraphics

/// Key names accepted by the `keyboard_press` tool, mapped to macOS ANSI
/// virtual key codes. Names identify physical keys, independent of the
/// active keyboard layout.
public enum KeyMap {

    /// A parsed `key` argument: modifiers plus one non-modifier key.
    public struct Sequence: Equatable, Sendable {
        /// Canonical modifier names in press order, e.g. ["ctrl", "shift"].
        public let modifiers: [String]
        /// The final key name, lowercased.
        public let keyName: String
        /// The virtual key code of the final key.
        public let keyCode: CGKeyCode
    }

    /// Non-modifier key names (lowercase) to virtual key codes.
    public static let keys: [String: CGKeyCode] = [
        // Letters
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7,
        "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15,
        "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35,
        "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
        // Digits
        "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26,
        "8": 28, "9": 25, "0": 29,
        // Punctuation
        "equal": 24, "minus": 27, "rightbracket": 30, "leftbracket": 33,
        "quote": 39, "semicolon": 41, "backslash": 42, "comma": 43,
        "slash": 44, "period": 47, "dot": 47, "grave": 50, "backtick": 50,
        // Control keys
        "return": 36, "enter": 36, "tab": 48, "space": 49,
        "backspace": 51, "delete": 117, "esc": 53, "escape": 53,
        "capslock": 57, "help": 114,
        "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
        "left": 123, "right": 124, "down": 125, "up": 126,
        "arrowleft": 123, "arrowright": 124, "arrowdown": 125, "arrowup": 126,
        // Function keys
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97,
        "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111,
    ]

    /// Modifier names (lowercase) to (virtual key code, event flag).
    public static let modifiers: [String: (code: CGKeyCode, flag: CGEventFlags)] = [
        "shift": (56, .maskShift),
        "ctrl": (59, .maskControl),
        "control": (59, .maskControl),
        "alt": (58, .maskAlternate),
        "option": (58, .maskAlternate),
        "cmd": (55, .maskCommand),
        "command": (55, .maskCommand),
        "fn": (63, .maskSecondaryFn),
    ]

    /// Preferred spelling per modifier name, for canonical sequences.
    static let canonicalNames: [String: String] = [
        "shift": "shift",
        "ctrl": "ctrl",
        "control": "ctrl",
        "alt": "option",
        "option": "option",
        "cmd": "cmd",
        "command": "cmd",
        "fn": "fn",
    ]

    /// Parses a key specification such as "a", "return", "ctrl+alt+tab".
    public static func parse(_ spec: String) -> Result<Sequence, InputError> {
        let parts = spec.lowercased()
            .split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard !spec.trimmingCharacters(in: .whitespaces).isEmpty,
            !parts.contains("")
        else {
            return .failure(
                InputError(
                    "key must be a key name, or modifiers and a key joined by '+', e.g. 'ctrl+c'"
                ))
        }

        guard let keyName = parts.last, let keyCode = keys[keyName] else {
            if let last = parts.last, modifiers[last] != nil {
                return .failure(
                    InputError(
                        "'\(last)' is a modifier; the final component must be a non-modifier key"
                    ))
            }
            return .failure(
                InputError(
                    "unknown key '\(parts.last ?? "")'. Supported keys: \(supportedList)"))
        }

        var seen = Set<String>()
        var canonical: [String] = []
        for part in parts.dropLast() {
            guard modifiers[part] != nil else {
                return .failure(
                    InputError(
                        "unknown modifier '\(part)'. Supported modifiers: shift, ctrl, alt, option, cmd, command, fn"
                    ))
            }
            guard seen.insert(part).inserted else {
                return .failure(InputError("duplicate modifier '\(part)'"))
            }
            canonical.append(canonicalNames[part] ?? part)
        }
        return .success(Sequence(modifiers: canonical, keyName: keyName, keyCode: keyCode))
    }

    /// Sorted list of supported key names, for error messages.
    public static var supportedList: String {
        keys.keys.sorted().joined(separator: ", ")
    }
}
