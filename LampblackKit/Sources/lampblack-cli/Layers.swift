import AppKit
import Foundation
@testable import LampblackKit

/// Writes the pieces the generator works with, one folder per app, so a result can be checked
/// layer by layer: the light icon, the logo lifted off it, Lampblack's dark icon, and what
/// macOS shows for the app in Dark today. The system plate goes beside them once.
enum Layers {
    static func write(apps: [URL], to folder: URL) throws {
        let plate = try PlateCapture.capture()
        guard let plateImage = plate.image(pixels: LogoExtractor.size) else {
            throw PlateCaptureError.renderFailed(LogoExtractor.size)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try png(plateImage, to: folder.appendingPathComponent("plate.png"))
        let mask = try Bitmap(plateImage)
        let generator = DarkGenerator(plate: plate)

        for app in apps {
            let name = app.deletingPathExtension().lastPathComponent
            let out = folder.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            try png(systemDark(app), to: out.appendingPathComponent("system-dark.png"))
            do {
                let light = try AppIconSource.originalLightIcon(of: app)
                try png(light, to: out.appendingPathComponent("light.png"))
                let logo = try DarkGenerator.logo(light: light, plateMask: mask)
                try png(logo.layer.cgImage(), to: out.appendingPathComponent("logo.png"))
                let dark = try generator.generate(light: light)
                if let image = dark.image(pixels: LogoExtractor.size) { try png(image, to: out.appendingPathComponent("dark.png")) }
                print("\(name): \(dark.needsReview ?? (logo.hadPlate ? "ok" : "free-standing shape"))")
            } catch {
                print("\(name): system icon only (\(error))")
            }
        }
    }

    private static func systemDark(_ app: URL) -> CGImage {
        let icon = NSWorkspace.shared.icon(forFile: app.path)
        var out: CGImage!
        NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance {
            var rect = CGRect(x: 0, y: 0, width: 1024, height: 1024)
            out = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        }
        return out
    }

    private static func png(_ image: CGImage, to url: URL) throws {
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw GenerateError.imageEncode
        }
        try data.write(to: url)
    }
}
