import LampblackKit
import SwiftUI
import UniformTypeIdentifiers

/// Use Your Own Icon: a dark and a light well, each taking an image dropped on it or chosen from a
/// file. A bare logo is set on macOS's plate, a finished icon goes on as it is; the user can switch
/// either way. With only a light icon, Lampblack can make the dark one from it.
struct OwnIconSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: AppItem
    let dropped: URL?

    private enum Slot { case dark, light }

    @State private var plates: (dark: Plate, light: Plate)?
    @State private var dark: OwnIcon.Choice?
    @State private var light: OwnIcon.Choice?
    @State private var makeDark = true
    @State private var darkPreview: CGImage?
    @State private var lightPreview: CGImage?
    @State private var picking = false
    /// The well the file picker fills.
    @State private var target = Slot.dark
    @State private var applying = false
    @State private var failure: String?

    private var icon: OwnIcon? {
        guard let plates, dark != nil || (light != nil && makeDark) else { return nil }
        return OwnIcon(dark: dark, light: light, darkPlate: plates.dark, lightPlate: plates.light)
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("Use Your Own Icon for \(item.name)").font(.headline).padding(.top, 20)
            HStack(alignment: .top, spacing: 24) {
                well(.dark)
                well(.light)
            }
            .padding(.vertical, 20)
            .disabled(plates == nil || applying)
            if let failure {
                Text(failure).font(.callout).foregroundStyle(.red).padding(.horizontal, 20)
            }
            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(applying)
                Spacer()
                if applying { ProgressView().controlSize(.small) }
                Button("Apply") { Task { await apply() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(icon == nil || applying)
            }
            .padding(20)
        }
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .interactiveDismissDisabled(applying)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.image, .applicationBundle]) { result in
            guard case .success(let url) = result else { return }
            let slot = target
            Task { await load(url, into: slot) }
        }
        .task {
            plates = await model.ownIconPlates()
            if plates == nil {
                failure = "Lampblack couldn't read the system's icon plates."
            } else if let dropped {
                await load(dropped, into: .dark)
            }
        }
        .task(id: PreviewKey(dark: dark, light: light, makeDark: makeDark, plates: plates != nil)) { await updatePreviews() }
    }

    private func well(_ slot: Slot) -> some View {
        let preview = slot == .dark ? darkPreview : lightPreview
        let chosen = slot == .dark ? dark != nil : light != nil
        return VStack(spacing: 8) {
            Button { target = slot; picking = true } label: {
                Group {
                    if let preview {
                        Image(decorative: preview, scale: 2).resizable()
                    } else {
                        RoundedRectangle(cornerRadius: 24)
                            .strokeBorder(.tertiary, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                            .overlay { Text("Choose or drop\nan image").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center) }
                    }
                }
                .frame(width: 128, height: 128)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first else { return false }
                Task { await load(url, into: slot) }
                return true
            }
            .contextMenu {
                if chosen { Button("Remove") { if slot == .dark { dark = nil } else { light = nil } } }
            }
            Text(slot == .dark ? "Dark" : "Light").font(.caption).foregroundStyle(.secondary)
            option(slot)
        }
        .frame(width: 190)
    }

    @ViewBuilder private func option(_ slot: Slot) -> some View {
        switch slot {
        case .dark where dark != nil:
            Toggle("Put on the dark plate", isOn: Binding(get: { dark?.onPlate ?? false }, set: { dark?.onPlate = $0 }))
        case .dark where light != nil:
            Toggle("Make it from Light", isOn: $makeDark)
        case .light where light != nil:
            Toggle("Put on the light plate", isOn: Binding(get: { light?.onPlate ?? false }, set: { light?.onPlate = $0 }))
        default:
            // Keeps both wells level.
            Toggle("", isOn: .constant(false)).hidden()
        }
    }

    private func load(_ url: URL, into slot: Slot) async {
        guard let plates else { return }
        let read = await Task.detached(priority: .userInitiated) { () -> (CGImage, Bool)? in
            guard let image = try? AppIconSource.image(at: url) else { return nil }
            return (image, DarkGenerator(plate: plates.dark).isFinishedIcon(image))
        }.value
        guard let read else {
            failure = "Lampblack can't read that file."
            return
        }
        let (image, finished) = read
        failure = nil
        let choice = OwnIcon.Choice(image: image, onPlate: !finished)
        if slot == .dark { dark = choice } else { light = choice }
    }

    private func updatePreviews() async {
        let icon = icon
        let lightOnly = light.flatMap { light in plates.map { OwnIcon(dark: nil, light: light, darkPlate: $0.dark, lightPlate: $0.light) } }
        let previews = await Task.detached(priority: .userInitiated) { () -> (CGImage?, CGImage?) in
            (try? icon?.darkIcon()?(256), try? (icon ?? lightOnly)?.lightIcon()?(256))
        }.value
        guard !Task.isCancelled else { return }
        (darkPreview, lightPreview) = previews
    }

    private func apply() async {
        guard let icon else { return }
        applying = true
        failure = await model.apply(icon, to: item)
        applying = false
        if failure == nil { dismiss() }
    }
}

/// What the previews are drawn from, so they're redrawn only when it changes.
private struct PreviewKey: Equatable {
    let dark: ObjectIdentifier?, darkOnPlate: Bool
    let light: ObjectIdentifier?, lightOnPlate: Bool
    let makeDark: Bool, plates: Bool

    init(dark: OwnIcon.Choice?, light: OwnIcon.Choice?, makeDark: Bool, plates: Bool) {
        self.dark = dark.map { ObjectIdentifier($0.image) }
        darkOnPlate = dark?.onPlate ?? false
        self.light = light.map { ObjectIdentifier($0.image) }
        lightOnPlate = light?.onPlate ?? false
        self.makeDark = makeDark
        self.plates = plates
    }
}
