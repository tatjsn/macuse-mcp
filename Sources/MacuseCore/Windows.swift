import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Discovery of open windows: identity and geometry, nothing more.
///
/// CoreGraphics (`CGWindowListCopyWindowInfo`) is the primary source; it
/// enumerates windows without any permission. The Accessibility API
/// supplements it — only when this process is already trusted, so passive
/// listing never triggers a permission prompt — because CoreGraphics reports
/// window titles only with Screen Recording permission, and the minimized
/// state of off-screen windows is not reported at all.
///
/// All coordinates are global display coordinates, the same space the mouse
/// tools use: origin at the top-left of the main display, y increasing
/// downward. CG window bounds and AX positions already use this convention,
/// so no conversion is required.
public enum Windows {

    /// One discovered window. Optional fields are nil when the source API did
    /// not provide them: nil means "unknown", never a fabricated zero.
    public struct WindowInfo: Equatable, Sendable, Codable {
        public var windowId: Int?
        public var appName: String
        public var bundleId: String?
        public var pid: Int
        public var title: String?
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double
        public var isMinimized: Bool?

        public init(
            windowId: Int? = nil,
            appName: String,
            bundleId: String? = nil,
            pid: Int,
            title: String? = nil,
            x: Double = 0,
            y: Double = 0,
            width: Double = 0,
            height: Double = 0,
            isMinimized: Bool? = nil
        ) {
            self.windowId = windowId
            self.appName = appName
            self.bundleId = bundleId
            self.pid = pid
            self.title = title
            self.x = x
            self.y = y
            self.width = width
            self.height = height
            self.isMinimized = isMinimized
        }

        enum CodingKeys: String, CodingKey {
            case windowId = "window_id"
            case appName = "app_name"
            case bundleId = "bundle_id"
            case pid, title, x, y, width, height
            case isMinimized = "is_minimized"
        }
    }

    /// The details of one window as read from the Accessibility API.
    public struct AXWindow: Equatable, Sendable {
        public let title: String?
        public let minimized: Bool?
        public let bounds: CGRect?

        public init(title: String?, minimized: Bool?, bounds: CGRect?) {
            self.title = title
            self.minimized = minimized
            self.bounds = bounds
        }
    }

    /// Quality of a case-insensitive name match: exact beats contains.
    public enum NameMatch: Int, Comparable {
        case none = 0
        case partial = 1
        case exact = 2

        public static func < (lhs: Self, rhs: Self) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    // MARK: - Name matching

    /// Case-insensitive match of a candidate name (nil = unavailable) to a
    /// query: exact equality, then substring containment.
    public static func match(_ candidate: String?, for query: String) -> NameMatch {
        guard let candidate else { return .none }
        let lowered = candidate.lowercased()
        let query = query.lowercased()
        if lowered == query { return .exact }
        return lowered.contains(query) ? .partial : .none
    }

    /// The windows whose app name matches `query`, exact (case-insensitive)
    /// matches preferred over partial ones.
    public static func filtered(byAppName query: String, in windows: [WindowInfo]) -> [WindowInfo] {
        let ranked = windows.compactMap { window -> (WindowInfo, NameMatch)? in
            let quality = match(window.appName, for: query)
            return quality == .none ? nil : (window, quality)
        }
        guard let best = ranked.map(\.1).max() else { return [] }
        return ranked.filter { $0.1 == best }.map(\.0)
    }

    /// Finds windows by app name (required) and window title (optional);
    /// exact case-insensitive matches preferred at both stages. Multiple
    /// matches are all returned.
    public static func find(
        appName: String, windowName: String?, in windows: [WindowInfo]
    ) -> [WindowInfo] {
        let byApp = filtered(byAppName: appName, in: windows)
        guard let windowName else { return byApp }
        let ranked = byApp.compactMap { window -> (WindowInfo, NameMatch)? in
            let quality = match(window.title, for: windowName)
            return quality == .none ? nil : (window, quality)
        }
        guard let best = ranked.map(\.1).max() else { return [] }
        return ranked.filter { $0.1 == best }.map(\.0)
    }

    // MARK: - CoreGraphics enumeration

    /// Builds a window from one `CGWindowListCopyWindowInfo` dictionary.
    /// Returns nil when owner name or pid is missing (not an app window).
    public static func parse(_ dictionary: [String: Any]) -> WindowInfo? {
        guard
            let appName = dictionary[kCGWindowOwnerName as String] as? String,
            let pid = dictionary[kCGWindowOwnerPID as String] as? Int
        else { return nil }
        var bounds = CGRect.zero
        if let raw = dictionary[kCGWindowBounds as String] as? NSDictionary {
            _ = CGRectMakeWithDictionaryRepresentation(raw, &bounds)
        }
        // An on-screen window is certainly not minimized; an off-screen one
        // is unknown until the Accessibility API says otherwise — a hidden
        // app or a window on another Space is off-screen but not minimized.
        let onscreen = dictionary[kCGWindowIsOnscreen as String] as? Bool
        return WindowInfo(
            windowId: dictionary[kCGWindowNumber as String] as? Int,
            appName: appName,
            pid: pid,
            title: dictionary[kCGWindowName as String] as? String,
            x: bounds.origin.x,
            y: bounds.origin.y,
            width: bounds.width,
            height: bounds.height,
            isMinimized: onscreen == true ? false : nil)
    }

    /// Normal (layer 0) windows, front to back. Menu bar, Dock, desktop and
    /// other window-server layers live at non-zero layers and are excluded.
    public static func normalWindows(onscreenOnly: Bool) -> [WindowInfo] {
        var options: CGWindowListOption = [.excludeDesktopElements]
        if onscreenOnly { options.insert(.optionOnScreenOnly) }
        guard
            let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]
        else { return [] }
        return list.compactMap { dictionary in
            (dictionary[kCGWindowLayer as String] as? Int) == 0 ? parse(dictionary) : nil
        }
    }

    // MARK: - Accessibility supplement

    private static func copyAttribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
            return nil
        }
        return value
    }

    private static func axValuePoint(_ raw: CFTypeRef?) -> CGPoint? {
        guard let raw, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(raw as! AXValue, .cgPoint, &point) ? point : nil
    }

    private static func axValueSize(_ raw: CFTypeRef?) -> CGSize? {
        guard let raw, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(raw as! AXValue, .cgSize, &size) ? size : nil
    }

    private static func axWindow(_ element: AXUIElement) -> AXWindow {
        let position = axValuePoint(copyAttribute(element, kAXPositionAttribute))
        let extent = axValueSize(copyAttribute(element, kAXSizeAttribute))
        return AXWindow(
            title: copyAttribute(element, kAXTitleAttribute) as? String,
            minimized: copyAttribute(element, kAXMinimizedAttribute) as? Bool,
            bounds: position.flatMap { position in
                extent.map { CGRect(origin: position, size: $0) }
            })
    }

    /// The windows of one application as seen by the Accessibility API.
    /// Returns [] when Accessibility is not granted (checked without
    /// prompting) or the application exposes no windows.
    public static func axWindows(pid: Int) -> [AXWindow] {
        guard Accessibility.isTrusted() else { return [] }
        let app = AXUIElementCreateApplication(pid_t(pid))
        // An unresponsive application must not stall window discovery.
        AXUIElementSetMessagingTimeout(app, 2.0)
        var value: CFTypeRef?
        guard
            AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
            let elements = value as? [AXUIElement]
        else { return [] }
        return elements.map(axWindow)
    }

    /// Applies AX-provided details to a CG-derived window: AX fills only the
    /// fields CG could not provide (nil), and never changes CG geometry.
    public static func merged(cg: WindowInfo, ax: AXWindow?) -> WindowInfo {
        var merged = cg
        guard let ax else { return merged }
        merged.title = merged.title ?? ax.title
        merged.isMinimized = merged.isMinimized ?? ax.minimized
        return merged
    }

    /// Bounds count as equal when origin and size differ by at most 2 points.
    private static func close(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.origin.x - b.origin.x) <= 2 && abs(a.origin.y - b.origin.y) <= 2
            && abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
    }

    /// The AX description of the same window: matched by bounds (CG and AX
    /// share the global top-left coordinate system), falling back to the
    /// title when the bounds of a minimized window drifted apart.
    public static func axWindow(
        matching info: WindowInfo, in candidates: [AXWindow]
    ) -> AXWindow? {
        let cgBounds = CGRect(x: info.x, y: info.y, width: info.width, height: info.height)
        if let byBounds = candidates.first(where: { $0.bounds.map { close($0, cgBounds) } == true }) {
            return byBounds
        }
        guard let title = info.title else { return nil }
        return candidates.first { match($0.title, for: title) == .exact }
    }

    // MARK: - Enrichment

    /// Fills what CoreGraphics could not provide: bundle ids (from
    /// NSWorkspace), window titles and minimized states (from Accessibility).
    /// AX is consulted only for windows that miss a title or an on-screen
    /// flag, and only when the process is already trusted — passive listing
    /// never triggers a permission prompt.
    public static func enrich(_ windows: [WindowInfo]) async -> [WindowInfo] {
        // NSWorkspace is MainActor-confined; a single hop fills every pid.
        let bundleIds: [Int: String] = await MainActor.run {
            var map: [Int: String] = [:]
            for app in NSWorkspace.shared.runningApplications {
                if let bundle = app.bundleIdentifier {
                    map[Int(app.processIdentifier)] = bundle
                }
            }
            return map
        }

        var axCache: [Int: [AXWindow]] = [:]
        var result: [WindowInfo] = []
        for info in windows {
            var window = info
            if window.bundleId == nil {
                window.bundleId = bundleIds[info.pid]
            }
            if window.title == nil || window.isMinimized == nil {
                let ax = axCache[info.pid] ?? axWindows(pid: info.pid)
                axCache[info.pid] = ax
                if let matched = axWindow(matching: info, in: ax) {
                    window = merged(cg: window, ax: matched)
                }
            }
            result.append(window)
        }
        return result
    }

    // MARK: - Tool entry points

    /// The `window_list` tool: visible windows (layer 0), optionally filtered
    /// by app name; `includeMinimized` widens the enumeration to off-screen
    /// windows as well.
    public static func list(
        appName: String? = nil, includeMinimized: Bool = false
    ) async -> [WindowInfo] {
        var windows = normalWindows(onscreenOnly: !includeMinimized)
        if let appName { windows = filtered(byAppName: appName, in: windows) }
        return await enrich(windows)
    }

    /// The `window_get` tool: windows of one application, optionally filtered
    /// by title. Off-screen windows are considered too, so minimized windows
    /// are findable.
    public static func get(
        appName: String, windowName: String? = nil
    ) async -> [WindowInfo] {
        let candidates = await enrich(
            filtered(byAppName: appName, in: normalWindows(onscreenOnly: false)))
        return find(appName: appName, windowName: windowName, in: candidates)
    }
}
