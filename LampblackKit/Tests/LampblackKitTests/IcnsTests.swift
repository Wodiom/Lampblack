import AppKit
import Foundation
import Testing
@testable import LampblackKit

@Suite struct IcnsTests {
    @Test func builtFileCarriesDarkSetThatReadsBack() throws {
        let light = TestImages.solid(red: 1, green: 0, blue: 0)
        let dark = TestImages.solid(red: 0, green: 0, blue: 1)

        let data = try IcnsBuilder.build(light: light, dark: dark)
        let icns = try IcnsFile(data: data)

        #expect(Set(icns.entries.map(\.type)) == Set(IcnsBuilder.sizeTypes.map(\.type)))
        let darkSet = try #require(icns.darkSet)
        #expect(Set(darkSet.entries.map(\.type)) == Set(IcnsBuilder.sizeTypes.map(\.type)))

        #expect(try TestImages.centerColor(of: icns.image(for: "ic10")) == .red)
        #expect(try TestImages.centerColor(of: darkSet.image(for: "ic10")) == .blue)
    }

    @Test func darkSlotUsesAppleLayout() throws {
        let data = try IcnsBuilder.build(light: TestImages.solid(red: 1, green: 0, blue: 0),
                                         dark: TestImages.solid(red: 0, green: 0, blue: 1))
        // Apple's own icns files (TrashIcon.icns) nest the dark set as bare
        // entries: the slot's payload starts straight with an entry type, not "icns".
        let slot = try #require(IcnsFile.rawEntries(in: data).first { $0.type == IcnsFile.darkType })
        #expect(slot.payload.prefix(4) != Data("icns".utf8))
        #expect(IcnsBuilder.sizeTypes.map(\.type).contains(String(decoding: slot.payload.prefix(4), as: UTF8.self)))
    }

    @Test func readsAppleTrashIconDarkSet() throws {
        let url = URL(fileURLWithPath: "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/TrashIcon.icns")
        let icns = try IcnsFile(data: Data(contentsOf: url))
        let darkSet = try #require(icns.darkSet)
        #expect(!darkSet.entries.isEmpty)
    }

    @Test func rejectsTruncatedData() {
        #expect(throws: IcnsError.self) { try IcnsFile(data: Data("icns\0\0\0\u{40}ic10".utf8)) }
    }
}
