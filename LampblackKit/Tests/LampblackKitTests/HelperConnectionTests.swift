import Foundation
import Testing
@testable import LampblackKit

/// The app-to-helper connection, run in-process over an anonymous listener.
@Suite(.serialized) struct HelperConnectionTests {
    let red = TestImages.solid(red: 1, green: 0, blue: 0)
    let green = TestImages.solid(red: 0, green: 1, blue: 0)

    @Test func appliesAndRevertsThroughTheHelper() async throws {
        let apps = try TempFolder()
        let state = try TempFolder()
        let service = try IconService(stateFolder: state.url, allowedFolders: [apps.url])
        try service.setAppearance(dark: true)
        let listener = NSXPCListener.anonymous()
        let host = HelperListener(service: service, callerRequirement: nil)
        listener.delegate = host
        listener.resume()
        defer { listener.invalidate() }
        let client = HelperClient(endpoint: listener.endpoint)
        let app = try TestApp.make(iconIcns: IcnsBuilder.build(light: green, dark: green), in: apps.url)

        try await client.apply(app: app.url, icns: IcnsBuilder.build(light: red, dark: red))
        #expect(CustomIconWriter.isLampblackIcon(app.url))
        let icon = try #require(service.records.first?.icon)
        #expect(try await client.status() == [HelperRecord(path: app.url.path, state: .applied, icon: icon)])

        try await client.revert(app: app.url)
        #expect(!CustomIconWriter.hasCustomIcon(app.url))
        #expect(try await client.status().isEmpty)

        await #expect(throws: HelperClientError.self) { try await client.revert(app: app.url) }
    }

    @Test func refusesCallersThatAreNotLampblack() async throws {
        let apps = try TempFolder()
        let state = try TempFolder()
        let service = try IconService(stateFolder: state.url, allowedFolders: [apps.url])
        let listener = NSXPCListener.anonymous()
        // The test runner isn't signed as Lampblack, so it must be turned away.
        let host = HelperListener(service: service, callerRequirement: HelperIdentity.appRequirement)
        listener.delegate = host
        listener.resume()
        defer { listener.invalidate() }

        await #expect(throws: HelperClientError.self) { try await HelperClient(endpoint: listener.endpoint).status() }
    }
}
