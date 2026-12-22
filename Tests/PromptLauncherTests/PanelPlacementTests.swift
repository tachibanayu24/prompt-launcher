import AppKit
import Testing
@testable import PromptLauncher

@Suite struct PanelPlacementTests {
    /// A 1440×900 display with a 25 pt menu bar.
    let area = NSRect(x: 0, y: 0, width: 1440, height: 875)
    let size = NSSize(width: 680, height: 200)

    @Test func startsCenteredAFifthOfTheWayDown() {
        let frame = PanelPlacement.initial(in: area).frame(for: size, in: area)
        #expect(frame.midX == area.midX)
        #expect(area.maxY - frame.maxY == 175)
    }

    @Test func comesBackWhereItWasDragged() {
        let dragged = NSRect(x: 100, y: 500, width: 680, height: 200)
        let placement = PanelPlacement(frame: dragged, in: area)
        #expect(placement.frame(for: size, in: area) == dragged)
    }

    @Test func growsDownwardsFromTheSameTopEdge() {
        let placement = PanelPlacement(frame: NSRect(x: 100, y: 500, width: 680, height: 200), in: area)
        let taller = placement.frame(for: NSSize(width: 680, height: 420), in: area)
        #expect(taller.maxY == 700)
        #expect(taller.minX == 100)
    }

    @Test func aWiderPanelKeepsItsCenter() {
        let placement = PanelPlacement(frame: NSRect(x: 380, y: 500, width: 680, height: 200), in: area)
        let wider = placement.frame(for: NSSize(width: 1040, height: 200), in: area)
        #expect(wider.midX == 720)
    }

    @Test func movesUpWhenThereIsNoRoomBelow() {
        let placement = PanelPlacement(frame: NSRect(x: 100, y: 20, width: 680, height: 100), in: area)
        let frame = placement.frame(for: NSSize(width: 680, height: 400), in: area)
        #expect(frame.minY == PanelPlacement.edgeMargin)
        #expect(frame.height == 400)
    }

    @Test func staysInsideASmallerDisplay() {
        let placement = PanelPlacement(centerOffset: 900, topMargin: 2000)
        let small = NSRect(x: 0, y: 0, width: 800, height: 500)
        let frame = placement.frame(for: NSSize(width: 1040, height: 900), in: small)
        #expect(small.insetBy(dx: 8, dy: 8).contains(frame))
    }

    @Test func snapsToTheCenterLineAndTheEdges() {
        let nearCenter = NSRect(x: 386, y: 400, width: 680, height: 200)
        #expect(PanelPlacement.dragged(nearCenter, in: area, snapping: true).midX == area.midX)
        #expect(PanelPlacement.dragged(nearCenter, in: area, snapping: false).minX == 386)
        let nearLeft = NSRect(x: 3, y: 400, width: 680, height: 200)
        #expect(PanelPlacement.dragged(nearLeft, in: area, snapping: true).minX == 8)
    }

    @Test func theTopNeverGoesUnderTheMenuBar() {
        let high = NSRect(x: 100, y: 800, width: 680, height: 200)
        #expect(PanelPlacement.dragged(high, in: area, snapping: false).maxY == area.maxY)
    }

    @Test func everyDisplayRemembersItsOwnPlace() {
        let defaults = UserDefaults(suiteName: "PromptLauncherTests-" + UUID().uuidString)!
        let store = PanelPlacementStore(defaults: defaults)
        let builtIn = DisplayInfo(id: "built-in", frame: NSRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: area)
        let external = DisplayInfo(id: "external", frame: NSRect(x: 1440, y: 0, width: 2560, height: 1440),
                                   visibleFrame: NSRect(x: 1440, y: 0, width: 2560, height: 1415))
        let placed = PanelPlacement(centerOffset: -200, topMargin: 60)
        store.save(placed, on: builtIn)

        let saved = PanelPlacementStore(defaults: defaults).saved
        #expect(PanelPlacementStore.resolve(saved, on: builtIn) == placed)
        #expect(PanelPlacementStore.resolve(saved, on: external) == .initial(in: external.visibleFrame))
        // The same display at another resolution starts from where it was last put.
        let scaled = DisplayInfo(id: "built-in", frame: NSRect(x: 0, y: 0, width: 1728, height: 1117), visibleFrame: area)
        #expect(PanelPlacementStore.resolve(saved, on: scaled) == placed)
    }
}
