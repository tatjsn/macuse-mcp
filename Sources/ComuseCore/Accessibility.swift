import ApplicationServices

/// macOS Accessibility (TCC) trust checks. Synthesizing input events —
/// posting CGEvents and warping the cursor — requires the process to be
/// trusted. The trust check is attributed to the *responsible process*:
/// the app that launched this executable (the MCP client, or the terminal
/// it runs from). See README.md.
public enum Accessibility {

    /// Whether this process may synthesize input events.
    public static func isTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    /// Asks macOS to show the Accessibility permission prompt (attributed to
    /// the responsible process) and returns the current trust state.
    @discardableResult
    public static func requestTrust() -> Bool {
        let options =
            [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }
}
