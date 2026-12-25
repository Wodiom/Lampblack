import LampblackKit
import SwiftUI
import UniformTypeIdentifiers

/// Share Your Dock: a before and after picture of every app Lampblack turned dark. The preview is the
/// picture itself; clicking an icon in it leaves that app out.
struct ShareDockSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var apps: [DockShareApp]?
    @State private var badge: CGImage?
    @State private var leftOut: Set<String> = []
    @State private var includeOwn = true
    @State private var picture: DockPicture?
    @State private var saving = false
    @State private var copied = false
    @State private var failure: String?

    private static let previewSize = CGSize(width: 640, height: 480)

    private var shown: [DockShareApp] {
        (apps ?? []).filter { !leftOut.contains($0.id) && (includeOwn || !$0.own) }
    }
    /// Nothing else would be left in the picture without the user's own icons.
    private var onlyOwn: Bool { includeOwn && shown.allSatisfy(\.own) }

    var body: some View {
        VStack(spacing: 0) {
            Text("Share Your Dock").font(.headline).padding(.top, 20)
            preview.padding(.vertical, 16)
            if let failure {
                Text(failure).font(.callout).foregroundStyle(.red).padding(.horizontal, 20).padding(.bottom, 12)
            }
            HStack {
                if let apps, apps.contains(where: \.own), !apps.allSatisfy(\.own) {
                    Toggle("Include your own icons", isOn: $includeOwn).disabled(onlyOwn)
                }
                Spacer()
                if !leftOut.isEmpty { Button("Show All") { leftOut = [] } }
            }
            .frame(minHeight: 24)
            .padding(.horizontal, 20)
            buttons.padding(20)
        }
        .frame(width: 680)
        .fixedSize(horizontal: false, vertical: true)
        .task {
            let loaded = await model.dockShareApps()
            badge = loaded.badge
            apps = loaded.apps
            if loaded.apps.isEmpty { failure = "Lampblack couldn't read your icons." }
        }
        .task(id: apps == nil ? nil : shown.map(\.id)) { await redraw() }
        .fileExporter(isPresented: $saving, item: picture, contentTypes: [.png], defaultFilename: DockPicture.fileName) { result in
            if case .failure(let error) = result { failure = error.localizedDescription }
        }
    }

    private var preview: some View {
        ZStack(alignment: .topLeading) {
            if let picture {
                Image(decorative: picture.image, scale: 2).resizable()
                leaveOutButtons
            } else if apps?.isEmpty != true {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: Self.previewSize.width, height: Self.previewSize.height)
        .background(.fill.quaternary)
        .clipShape(.rect(cornerRadius: 10))
    }

    /// One over each icon, in both halves.
    private var leaveOutButtons: some View {
        let shown = shown
        let layout = DockShareLayout(count: shown.count)
        let scale = Self.previewSize.width / DockShareLayout.size.width
        return ForEach(Array(shown.enumerated()), id: \.element.id) { i, app in
            ForEach([layout.before[i], layout.after[i]], id: \.minY) { frame in
                LeaveOutButton(name: app.name) { leftOut.insert(app.id) }
                    .frame(width: frame.width * scale, height: frame.height * scale)
                    .offset(x: frame.minX * scale, y: frame.minY * scale)
            }
        }
        .disabled(shown.count == 1)
    }

    private var buttons: some View {
        HStack {
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Spacer()
            Group {
                Button(copied ? "Copied" : "Copy") { copy() }
                Button("Save…") { saving = true }
                if let picture {
                    ShareLink(item: picture, preview: SharePreview("My Dock", image: Image(decorative: picture.image, scale: 2))) {
                        Text("Share…")
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button("Share…") {}
                }
            }
            .disabled(picture == nil)
        }
    }

    private func redraw() async {
        let shown = shown, badge = badge
        guard !shown.isEmpty else { return }
        copied = false
        let image = await Task.detached(priority: .userInitiated) { DockShareImage.draw(shown, badge: badge) }.value
        guard !Task.isCancelled else { return }
        picture = image.map(DockPicture.init)
        if image == nil { failure = "Lampblack couldn't draw the picture." }
    }

    private func copy() {
        guard let picture, let png = try? IcnsBuilder.pngData(picture.image) else { return }
        NSPasteboard.general.clearContents()
        copied = NSPasteboard.general.setData(png, forType: .png)
    }
}

/// Clear until the pointer is over it.
private struct LeaveOutButton: View {
    let name: String
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.accentColor, lineWidth: 2.5)
                .opacity(hovering && isEnabled ? 1 : 0)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Leave Out \(name)")
        .accessibilityLabel("Leave Out \(name)")
    }
}

/// The picture as a PNG file, for saving and sharing.
struct DockPicture: Transferable {
    static let fileName = "My Dock"
    let image: CGImage

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { try IcnsBuilder.pngData($0.image) }
            .suggestedFileName("\(fileName).png")
    }
}
