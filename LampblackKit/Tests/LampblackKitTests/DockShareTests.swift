import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import LampblackKit

@Suite struct DockShareTests {
    let red = TestImages.solid(red: 1, green: 0, blue: 0)
    let green = TestImages.solid(red: 0, green: 1, blue: 0)
    let blue = TestImages.solid(red: 0, green: 0, blue: 1)

    private func store(_ icns: Data, _ name: String, in state: URL) throws -> String {
        let icons = IconService.iconsFolder(in: state)
        try FileManager.default.createDirectory(at: icons, withIntermediateDirectories: true)
        try icns.write(to: icons.appendingPathComponent(name))
        return name
    }

    @Test func dockAppsComeFirstInDockOrderThenTheRestByName() throws {
        let state = try TempFolder()
        let icon = try store(IcnsBuilder.build(light: red, dark: blue), "a.icns", in: state.url)
        let records = ["Zed", "Beta", "Alpha", "Mid"].map { HelperRecord(path: "/Applications/\($0).app", state: .applied, icon: icon) }
        let apps = DockShare.apps(records, dock: ["/Applications/Zed.app", "/Applications/Other.app", "/Applications/Mid.app"],
                                  stateFolder: state.url)
        #expect(apps.map(\.name) == ["Zed", "Mid", "Alpha", "Beta"])
        #expect(TestImages.centerColor(of: apps[0].before) == .red)
        #expect(TestImages.centerColor(of: apps[0].after) == .blue)
    }

    @Test func leavesOutAppsWithoutBothIcons() throws {
        let state = try TempFolder()
        let good = try store(IcnsBuilder.build(light: red, dark: blue), "good.icns", in: state.url)
        let lightOnly = try store(IcnsBuilder.build(light: red), "light.icns", in: state.url)
        let records = [
            HelperRecord(path: "/A/Good.app", state: .applied, icon: good),
            HelperRecord(path: "/A/Waiting.app", state: .needsNewIcon, icon: good),
            HelperRecord(path: "/A/NoDark.app", state: .applied, icon: lightOnly),
            HelperRecord(path: "/A/Missing.app", state: .applied, icon: "missing.icns"),
            // A helper from before the update doesn't name the icon.
            HelperRecord(path: "/A/OldHelper.app", state: .applied),
        ]
        #expect(DockShare.apps(records, dock: [], stateFolder: state.url).map(\.name) == ["Good"])
    }

    /// The stored light half is the user's icon then, not what the app looked like before.
    @Test func ownIconsShowTheAppsOriginalIconBefore() throws {
        let state = try TempFolder(), folder = try TempFolder()
        let app = try TestApp.make(iconIcns: IcnsBuilder.build(light: green), in: folder.url)
        let icon = try store(IcnsBuilder.build(light: red, dark: blue), "own.icns", in: state.url)
        let apps = DockShare.apps([HelperRecord(path: app.url.path, state: .applied, own: .darkAndLight, icon: icon)], dock: [],
                                  stateFolder: state.url)
        #expect(apps.map(\.own) == [true])
        #expect(apps.first.map { TestImages.centerColor(of: $0.before) } == .green)
        #expect(apps.first.map { TestImages.centerColor(of: $0.after) } == .blue)
    }

    @Test(arguments: [1, 2, 12, 13, 31, 60, 150]) func everyIconFitsWithoutOverlap(count: Int) {
        let layout = DockShareLayout(count: count)
        for (tiles, dock, half) in [(layout.before, layout.beforeDock, CGRect(x: 0, y: 80, width: 1200, height: 320)),
                                    (layout.after, layout.afterDock, CGRect(x: 0, y: 480, width: 1200, height: 330))] {
            #expect(tiles.count == count)
            #expect(half.contains(dock))
            #expect(tiles.allSatisfy { dock.contains($0) })
            for (i, tile) in tiles.enumerated() { #expect(!tiles[(i + 1)...].contains { $0.intersects(tile) }) }
        }
    }

    @Test func aDozenAppsStayInOneRow() {
        #expect(Set(DockShareLayout(count: 12).before.map(\.minY)).count == 1)
        #expect(Set(DockShareLayout(count: 31).before.map(\.minY)).count > 1)
    }

    @Test func drawsBeforeOnTopAndAfterBelow() throws {
        let app = DockShareApp(path: "/A/App.app", before: red, after: blue, own: false)
        let image = try #require(DockShareImage.draw([app, app], badge: nil))
        #expect(image.width == 2400 && image.height == 1800)
        let layout = DockShareLayout(count: 2)
        let rep = NSBitmapImageRep(cgImage: image)
        func color(_ frame: CGRect) throws -> Dominant {
            TestImages.dominant(try #require(rep.colorAt(x: Int(frame.midX * 2), y: Int(frame.midY * 2))))
        }
        #expect(try color(layout.before[1]) == .red)
        #expect(try color(layout.after[1]) == .blue)
    }
}
