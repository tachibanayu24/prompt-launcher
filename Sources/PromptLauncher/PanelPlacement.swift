import AppKit

/// One connected display, reduced to what placing the panel needs (so the geometry below is plain arithmetic).
struct DisplayInfo: Equatable {
    let id: String
    let frame: NSRect
    let visibleFrame: NSRect
}

/// Where the panel sits on a display. The panel changes size with every result, so what is remembered is
/// the point it hangs from — the middle of its top edge — relative to the display's visible area.
struct PanelPlacement: Codable, Equatable {
    /// Of the panel's horizontal center from the area's center.
    var centerOffset: CGFloat
    /// Of the panel's top edge below the area's top.
    var topMargin: CGFloat

    /// Gap kept to the edges of the visible area.
    static let edgeMargin: CGFloat = 8
    private static let snapDistance: CGFloat = 12

    init(centerOffset: CGFloat, topMargin: CGFloat) {
        self.centerOffset = centerOffset
        self.topMargin = topMargin
    }

    /// The placement that reproduces `frame` on a display whose visible area is `area`.
    init(frame: NSRect, in area: NSRect) {
        self.init(centerOffset: frame.midX - area.midX, topMargin: area.maxY - frame.maxY)
    }

    /// First launch: centered, a fifth of the way down, where Spotlight comes up.
    static func initial(in area: NSRect) -> PanelPlacement {
        PanelPlacement(centerOffset: 0, topMargin: round(area.height * 0.2))
    }

    /// The frame of a panel of `size` in a visible area. The top edge stays where it was put while the panel
    /// grows downwards; a panel too tall for the room below moves up, and one taller than the area is cut.
    func frame(for size: NSSize, in area: NSRect) -> NSRect {
        let margin = PanelPlacement.edgeMargin
        let w = min(size.width, area.width - margin * 2)
        let h = min(size.height, area.height - margin * 2)
        let x = min(max(area.midX + centerOffset - w / 2, area.minX + margin), area.maxX - margin - w)
        let y = min(max(area.maxY - topMargin - h, area.minY + margin), area.maxY - margin - h)
        return NSRect(x: round(x), y: round(y), width: round(w), height: round(h))
    }

    // MARK: Dragging

    /// Where a drag may put `frame` on a display with the visible area `area`: snapped to the center line and
    /// to the edges it has come close to (unless `snapping` is off), and never with its top — the strip it is
    /// dragged by — above the area, where the menu bar would cover it.
    static func dragged(_ frame: NSRect, in area: NSRect, snapping: Bool) -> NSRect {
        var f = snapping ? snapped(frame, in: area) : frame
        f.origin.y = min(f.origin.y, area.maxY - f.height)
        return f
    }

    static func snapped(_ frame: NSRect, in area: NSRect) -> NSRect {
        func snap(_ value: CGFloat, to lines: [CGFloat]) -> CGFloat {
            let nearest = lines.min { abs($0 - value) < abs($1 - value) } ?? value
            return abs(nearest - value) <= snapDistance ? nearest : value
        }
        var f = frame
        f.origin.x = snap(frame.minX, to: [area.minX + edgeMargin, area.midX - frame.width / 2, area.maxX - edgeMargin - frame.width])
        f.origin.y = snap(frame.minY, to: [area.minY + edgeMargin, area.maxY - edgeMargin - frame.height])
        return f
    }
}

/// Remembers the panel's placement for every display it has been used on, so the built-in screen and a big
/// external one each bring back their own position.
struct PanelPlacementStore {
    struct Saved: Codable, Equatable {
        var displays: [String: PanelPlacement] = [:]
    }

    private let defaults: UserDefaults
    private static let key = "panelPlacements"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var saved: Saved {
        get {
            guard let data = defaults.data(forKey: PanelPlacementStore.key) else { return Saved() }
            return (try? JSONDecoder().decode(Saved.self, from: data)) ?? Saved()
        }
        nonmutating set {
            defaults.set(try? JSONEncoder().encode(newValue), forKey: PanelPlacementStore.key)
        }
    }

    func save(_ placement: PanelPlacement, on display: DisplayInfo) {
        var s = saved
        s.displays[PanelPlacementStore.displayKey(display)] = placement
        // Also under the bare id: what this display falls back to at a resolution it hasn't been used at.
        s.displays[display.id] = placement
        saved = s
    }

    /// A display at one resolution: the same screen scaled differently gets a placement of its own.
    static func displayKey(_ display: DisplayInfo) -> String {
        "\(display.id)@\(Int(display.frame.width))x\(Int(display.frame.height))"
    }

    /// The placement to use on `display`: its own at this resolution, else its latest at any resolution, else
    /// the initial one. (Not the one saved last on another display: offsets don't carry across screen sizes.)
    static func resolve(_ saved: Saved, on display: DisplayInfo) -> PanelPlacement {
        saved.displays[displayKey(display)] ?? saved.displays[display.id] ?? .initial(in: display.visibleFrame)
    }
}

extension NSScreen {
    /// Stable across reconnects and restarts, unlike the display number.
    var displayUUID: String {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else {
            return localizedName
        }
        return CFUUIDCreateString(nil, uuid) as String
    }

    var displayInfo: DisplayInfo {
        DisplayInfo(id: displayUUID, frame: frame, visibleFrame: visibleFrame)
    }
}
