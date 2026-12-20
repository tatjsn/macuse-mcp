import CoreGraphics

/// Argument validation shared by the MCP tools.
public enum Validation {

    /// Maximum accepted `keyboard_type` length, in UTF-16 code units.
    public static let maxTextLength = 10_000

    /// Validates an absolute screen position against the display bounds.
    public static func point(x: Int, y: Int, in bounds: CGRect) -> Result<CGPoint, InputError> {
        let p = CGPoint(x: CGFloat(x), y: CGFloat(y))
        guard bounds.contains(p) else {
            return .failure(InputError("(\(x), \(y)) is outside the screen bounds \(describe(bounds))"))
        }
        return .success(p)
    }

    /// Validates a mouse button name.
    public static func button(_ name: String) -> Result<CGMouseButton, InputError> {
        switch name.lowercased() {
        case "left": return .success(.left)
        case "right": return .success(.right)
        default: return .failure(InputError("button must be 'left' or 'right', not '\(name)'"))
        }
    }

    /// Validates text for typing: non-empty, bounded length.
    public static func typedText(_ text: String) -> Result<String, InputError> {
        guard !text.isEmpty else { return .failure(InputError("text must not be empty")) }
        guard text.utf16.count <= maxTextLength else {
            return .failure(
                InputError(
                    "text is \(text.utf16.count) UTF-16 code units; the maximum is \(maxTextLength)"
                ))
        }
        return .success(text)
    }

    /// Validates scroll deltas (Int32 range, not both zero).
    public static func scrollDeltas(x: Int, y: Int) -> Result<(Int32, Int32), InputError> {
        guard let dx = Int32(exactly: x), let dy = Int32(exactly: y) else {
            return .failure(InputError("scroll deltas must be within the Int32 range"))
        }
        guard dx != 0 || dy != 0 else {
            return .failure(InputError("both scroll deltas are zero; nothing would scroll"))
        }
        return .success((dx, dy))
    }

    /// Human-readable display bounds, e.g. "x 0...1920, y 0...1080".
    public static func describe(_ bounds: CGRect) -> String {
        "x \(Int(bounds.minX))...\(Int(bounds.maxX)), y \(Int(bounds.minY))...\(Int(bounds.maxY))"
    }
}
