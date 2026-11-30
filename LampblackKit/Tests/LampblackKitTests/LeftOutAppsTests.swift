import Foundation
import Testing
import LampblackKit

struct LeftOutAppsTests {
    @Test func appComesBackOnceItsIconChanges() {
        let defaults = UserDefaults(suiteName: "LeftOutAppsTests-\(UUID().uuidString)")!
        var stamps = ["/Applications/Canva.app": "v1", "/Applications/Zoom.app": "v1"]
        let canva = URL(fileURLWithPath: "/Applications/Canva.app")
        let zoom = URL(fileURLWithPath: "/Applications/Zoom.app")
        let leftOut = LeftOutApps(defaults: defaults, stamp: { stamps[$0.path] })

        leftOut.leaveOut(canva)
        leftOut.leaveOut(zoom)
        #expect(leftOut.prune(keeping: [canva, zoom]) == [canva.path, zoom.path])

        // An update that brings a new icon.
        stamps[canva.path] = "v2"
        #expect(leftOut.prune(keeping: [canva, zoom]) == [zoom.path])
        // And it stays back after the icon changes again, until reported again.
        stamps[canva.path] = "v1"
        #expect(leftOut.prune(keeping: [canva, zoom]) == [zoom.path])

        // Uninstalled apps are forgotten too.
        #expect(leftOut.prune(keeping: [canva]).isEmpty)
        #expect(leftOut.prune(keeping: [canva, zoom]).isEmpty)
    }

    @Test func bringingBackByHand() {
        let defaults = UserDefaults(suiteName: "LeftOutAppsTests-\(UUID().uuidString)")!
        let app = URL(fileURLWithPath: "/Applications/Canva.app")
        let leftOut = LeftOutApps(defaults: defaults, stamp: { _ in "v1" })
        leftOut.leaveOut(app)
        leftOut.bringBack(app)
        #expect(leftOut.prune(keeping: [app]).isEmpty)
    }
}
