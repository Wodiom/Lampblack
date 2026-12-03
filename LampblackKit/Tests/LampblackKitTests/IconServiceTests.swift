import AppKit
import Foundation
import Testing
@testable import LampblackKit

/// The work the privileged helper does, run here as the current user on throwaway bundles.
@Suite(.serialized) struct IconServiceTests {
    let red = TestImages.solid(red: 1, green: 0, blue: 0)
    let green = TestImages.solid(red: 0, green: 1, blue: 0)
    let blue = TestImages.solid(red: 0, green: 0, blue: 1)

    struct Setup {
        let apps: TempFolder
        let state: TempFolder
        let service: IconService
    }

    /// The service in Dark mode, where icons are written; tests of Light mode switch it back.
    func setup() throws -> Setup {
        let apps = try TempFolder()
        let state = try TempFolder()
        let service = try IconService(stateFolder: state.url, allowedFolders: [apps.url])
        try service.setAppearance(dark: true)
        return Setup(apps: apps, state: state, service: service)
    }

    func darkIcns() throws -> Data { try IcnsBuilder.build(light: red, dark: blue) }

    func lightIcns(_ image: CGImage) throws -> Data { try IcnsBuilder.build(light: image, dark: image) }

    /// The icon on the bundle right now, as the Dock reads it: its first image set.
    func shownColor(_ app: URL) throws -> Dominant {
        let fork = try CustomIconWriter.getXattr(CustomIconWriter.iconFile(app).path, CustomIconWriter.resourceForkAttr)
        let icns = try IcnsFile(data: CustomIconWriter.icns(fromResourceFork: fork))
        return TestImages.centerColor(of: try #require(icns.largestImage()))
    }

    /// Deletes the bundle and puts a fresh one in its place, the way an updater does.
    func update(_ app: URL, icon: CGImage, in folder: URL) throws {
        try FileManager.default.removeItem(at: app)
        _ = try TestApp.make(iconIcns: lightIcns(icon), in: folder, name: app.deletingPathExtension().lastPathComponent)
    }

    @Test func applyRemembersTheAppAndRevertForgetsIt() throws {
        let s = try setup()
        let app = try TestApp.make(iconIcns: lightIcns(green), in: s.apps.url)

        try s.service.apply(app: app.url, icns: darkIcns())
        #expect(CustomIconWriter.isLampblackIcon(app.url))
        #expect(s.service.records.map(\.path) == [app.url.path])

        try s.service.revert(app: app.url)
        #expect(!CustomIconWriter.hasCustomIcon(app.url))
        #expect(s.service.records.isEmpty)
    }

    @Test func recordsSurviveARestart() throws {
        let s = try setup()
        let app = try TestApp.make(iconIcns: lightIcns(green), in: s.apps.url)
        try s.service.apply(app: app.url, icns: darkIcns())

        let reopened = try IconService(stateFolder: s.state.url, allowedFolders: [s.apps.url])
        #expect(reopened.records.map(\.path) == [app.url.path])
        try reopened.revert(app: app.url)
        #expect(!CustomIconWriter.hasCustomIcon(app.url))
    }

    @Test func applyingAgainStillRevertsToTheUsersOwnIcon() throws {
        let s = try setup()
        let app = try TestApp.make(iconIcns: lightIcns(green), in: s.apps.url)
        NSWorkspace.shared.setIcon(NSImage(cgImage: green, size: NSSize(width: 512, height: 512)), forFile: app.url.path)
        let usersFork = try CustomIconWriter.getXattr(CustomIconWriter.iconFile(app.url).path, CustomIconWriter.resourceForkAttr)

        try s.service.apply(app: app.url, icns: darkIcns())
        try s.service.apply(app: app.url, icns: IcnsBuilder.build(light: red, dark: red))
        try s.service.revert(app: app.url)

        #expect(CustomIconWriter.hasCustomIcon(app.url))
        #expect(!CustomIconWriter.isLampblackIcon(app.url))
        #expect(try CustomIconWriter.getXattr(CustomIconWriter.iconFile(app.url).path, CustomIconWriter.resourceForkAttr) == usersFork)
    }

    @Test func refusesAppsOutsideTheAllowedFolders() throws {
        let s = try setup()
        let elsewhere = try TempFolder()
        let outside = try TestApp.make(iconIcns: lightIcns(green), in: elsewhere.url)
        #expect(throws: IconServiceError.notAllowed(outside.url.path)) { try s.service.apply(app: outside.url, icns: darkIcns()) }

        // A link inside an allowed folder doesn't make its target allowed.
        let link = s.apps.url.appendingPathComponent("Linked.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside.url)
        #expect(throws: IconServiceError.notAllowed(link.path)) { try s.service.apply(app: link, icns: darkIcns()) }

        // Two folders deep is out of reach too: only apps and vendor folders sit in the scanned folders.
        let deep = s.apps.url.appendingPathComponent("A/B")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        let deepApp = try TestApp.make(iconIcns: lightIcns(green), in: deep)
        #expect(throws: IconServiceError.notAllowed(deepApp.url.path)) { try s.service.apply(app: deepApp.url, icns: darkIcns()) }

        #expect(!CustomIconWriter.hasCustomIcon(outside.url))
        #expect(!CustomIconWriter.hasCustomIcon(deepApp.url))
    }

    @Test func refusesDataThatIsNotAnIcon() throws {
        let s = try setup()
        let app = try TestApp.make(iconIcns: lightIcns(green), in: s.apps.url)
        #expect(throws: IconServiceError.badIcon) { try s.service.apply(app: app.url, icns: Data("hello".utf8)) }
        #expect(!CustomIconWriter.hasCustomIcon(app.url))
    }

    @Test func iconComesBackAfterAnUpdateThatKeptTheSameIcon() throws {
        let s = try setup()
        let app = try TestApp.make(iconIcns: lightIcns(green), in: s.apps.url)
        try s.service.apply(app: app.url, icns: darkIcns())

        try update(app.url, icon: green, in: s.apps.url)
        #expect(!CustomIconWriter.hasCustomIcon(app.url))

        #expect(s.service.reconcile() == [app.url.path])
        #expect(CustomIconWriter.isLampblackIcon(app.url))
        #expect(s.service.reconcile().isEmpty)
    }

    @Test func updateWithANewIconWaitsForANewDarkIcon() throws {
        let s = try setup()
        let app = try TestApp.make(iconIcns: lightIcns(green), in: s.apps.url)
        try s.service.apply(app: app.url, icns: darkIcns())

        try update(app.url, icon: red, in: s.apps.url)

        #expect(s.service.reconcile().isEmpty)
        #expect(!CustomIconWriter.hasCustomIcon(app.url))
        #expect(s.service.records.first?.state == .needsNewIcon)

        // The app sends a fresh dark icon made from the new light icon.
        try s.service.apply(app: app.url, icns: IcnsBuilder.build(light: red, dark: red))
        #expect(s.service.records.first?.state == .applied)
    }

    @Test func revertAllRevertsEveryApp() throws {
        let s = try setup()
        let one = try TestApp.make(iconIcns: lightIcns(green), in: s.apps.url, name: "One")
        let two = try TestApp.make(iconIcns: lightIcns(green), in: s.apps.url, name: "Two")
        try s.service.apply(app: one.url, icns: darkIcns())
        try s.service.apply(app: two.url, icns: darkIcns())

        #expect(s.service.revertAll().isEmpty)
        #expect(!CustomIconWriter.hasCustomIcon(one.url))
        #expect(!CustomIconWriter.hasCustomIcon(two.url))
        #expect(s.service.records.isEmpty)
    }

    @Test func watcherBringsTheIconBackAfterAnUpdate() async throws {
        let s = try setup()
        let app = try TestApp.make(iconIcns: lightIcns(green), in: s.apps.url)
        try s.service.apply(app: app.url, icns: darkIcns())

        let service = s.service
        let watcher = FolderWatcher(paths: [s.apps.url.path], latency: 0.3) { _ = service.reconcile() }
        try await Task.sleep(for: .milliseconds(500))
        try update(app.url, icon: green, in: s.apps.url)

        var restored = false
        for _ in 0..<50 where !restored {
            try await Task.sleep(for: .milliseconds(100))
            restored = CustomIconWriter.isLampblackIcon(app.url)
        }
        watcher.stop()
        #expect(restored)
    }

    @Test func darkModeWritesTheDarkIconAloneSoTheDockShowsIt() throws {
        let s = try setup()
        let app = try TestApp.make(iconIcns: lightIcns(green), in: s.apps.url)
        try s.service.apply(app: app.url, icns: darkIcns())

        #expect(try shownColor(app.url) == .blue)
        let fork = try CustomIconWriter.getXattr(CustomIconWriter.iconFile(app.url).path, CustomIconWriter.resourceForkAttr)
        #expect(try IcnsFile(data: CustomIconWriter.icns(fromResourceFork: fork)).darkSet == nil)
    }

    @Test func lightModeTakesTheIconOffAndDarkModePutsItBack() throws {
        let s = try setup()
        let app = try TestApp.make(iconIcns: lightIcns(green), in: s.apps.url)
        try s.service.apply(app: app.url, icns: darkIcns())

        #expect(try s.service.setAppearance(dark: false) == [app.url.path])
        #expect(!CustomIconWriter.hasCustomIcon(app.url))
        #expect(s.service.records.map(\.state) == [.applied])
        // An update while in Light mode isn't Lampblack's to undo.
        #expect(s.service.reconcile().isEmpty)

        #expect(try s.service.setAppearance(dark: true) == [app.url.path])
        #expect(CustomIconWriter.isLampblackIcon(app.url))
        #expect(try shownColor(app.url) == .blue)
        #expect(try s.service.setAppearance(dark: true).isEmpty)
    }

    @Test func lightModeShowsTheUsersOwnIcon() throws {
        let s = try setup()
        let app = try TestApp.make(iconIcns: lightIcns(green), in: s.apps.url)
        NSWorkspace.shared.setIcon(NSImage(cgImage: green, size: NSSize(width: 512, height: 512)), forFile: app.url.path)
        let usersFork = try CustomIconWriter.getXattr(CustomIconWriter.iconFile(app.url).path, CustomIconWriter.resourceForkAttr)
        try s.service.apply(app: app.url, icns: darkIcns())

        try s.service.setAppearance(dark: false)
        #expect(!CustomIconWriter.isLampblackIcon(app.url))
        #expect(try CustomIconWriter.getXattr(CustomIconWriter.iconFile(app.url).path, CustomIconWriter.resourceForkAttr) == usersFork)

        // Back in Dark the user's icon isn't mistaken for one they set after Lampblack's.
        try s.service.setAppearance(dark: true)
        #expect(CustomIconWriter.isLampblackIcon(app.url))
        try s.service.revert(app: app.url)
        #expect(try CustomIconWriter.getXattr(CustomIconWriter.iconFile(app.url).path, CustomIconWriter.resourceForkAttr) == usersFork)
    }

    @Test func applyingInLightModeWaitsForDarkMode() throws {
        let s = try setup()
        try s.service.setAppearance(dark: false)
        let app = try TestApp.make(iconIcns: lightIcns(green), in: s.apps.url)
        NSWorkspace.shared.setIcon(NSImage(cgImage: green, size: NSSize(width: 512, height: 512)), forFile: app.url.path)
        let usersFork = try CustomIconWriter.getXattr(CustomIconWriter.iconFile(app.url).path, CustomIconWriter.resourceForkAttr)

        try s.service.apply(app: app.url, icns: darkIcns())
        #expect(!CustomIconWriter.isLampblackIcon(app.url))

        try s.service.setAppearance(dark: true)
        #expect(try shownColor(app.url) == .blue)
        try s.service.setAppearance(dark: false)
        #expect(try CustomIconWriter.getXattr(CustomIconWriter.iconFile(app.url).path, CustomIconWriter.resourceForkAttr) == usersFork)
    }

    @Test func updateToANewIconWhileInLightModeWaitsForANewDarkIcon() throws {
        let s = try setup()
        let app = try TestApp.make(iconIcns: lightIcns(green), in: s.apps.url)
        try s.service.apply(app: app.url, icns: darkIcns())
        try s.service.setAppearance(dark: false)

        try update(app.url, icon: red, in: s.apps.url)
        #expect(try s.service.setAppearance(dark: true).isEmpty)
        #expect(!CustomIconWriter.hasCustomIcon(app.url))
        #expect(s.service.records.first?.state == .needsNewIcon)
    }

    @Test func appearanceSurvivesARestart() throws {
        let s = try setup()
        try s.service.setAppearance(dark: false)
        let app = try TestApp.make(iconIcns: lightIcns(green), in: s.apps.url)

        let reopened = try IconService(stateFolder: s.state.url, allowedFolders: [s.apps.url])
        try reopened.apply(app: app.url, icns: darkIcns())
        #expect(!CustomIconWriter.hasCustomIcon(app.url))
    }

    @Test func ownIconComesBackAfterAnUpdateWithANewIcon() throws {
        let s = try setup()
        let app = try TestApp.make(iconIcns: lightIcns(green), in: s.apps.url)
        try s.service.apply(app: app.url, icns: darkIcns(), own: .dark)

        try update(app.url, icon: red, in: s.apps.url)

        #expect(s.service.reconcile() == [app.url.path])
        #expect(try shownColor(app.url) == .blue)
        #expect(s.service.records.first?.state == .applied)
    }

    @Test func ownLightIconShowsWhileIconsAreLight() throws {
        let s = try setup()
        let app = try TestApp.make(iconIcns: lightIcns(green), in: s.apps.url)
        try s.service.apply(app: app.url, icns: darkIcns(), own: .darkAndLight)
        #expect(try shownColor(app.url) == .blue)

        #expect(try s.service.setAppearance(dark: false) == [app.url.path])
        #expect(CustomIconWriter.isLampblackIcon(app.url))
        #expect(try shownColor(app.url) == .red)

        try s.service.setAppearance(dark: true)
        #expect(try shownColor(app.url) == .blue)

        try s.service.revert(app: app.url)
        #expect(!CustomIconWriter.hasCustomIcon(app.url))
    }

    @Test func ownLightIconComesBackAfterAnUpdateInLightMode() throws {
        let s = try setup()
        try s.service.setAppearance(dark: false)
        let app = try TestApp.make(iconIcns: lightIcns(green), in: s.apps.url)
        try s.service.apply(app: app.url, icns: darkIcns(), own: .darkAndLight)
        #expect(try shownColor(app.url) == .red)

        try update(app.url, icon: green, in: s.apps.url)
        #expect(s.service.reconcile() == [app.url.path])
        #expect(try shownColor(app.url) == .red)
    }

    @Test func replacingAnOwnLightIconInLightModeTakesItOff() throws {
        let s = try setup()
        try s.service.setAppearance(dark: false)
        let app = try TestApp.make(iconIcns: lightIcns(green), in: s.apps.url)
        try s.service.apply(app: app.url, icns: darkIcns(), own: .darkAndLight)

        try s.service.apply(app: app.url, icns: darkIcns())
        #expect(!CustomIconWriter.hasCustomIcon(app.url))
        #expect(s.service.records.first?.own == nil)
    }
}
