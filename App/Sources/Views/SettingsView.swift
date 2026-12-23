import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmRevert = false
    @State private var checksForUpdates = Updater.shared.automaticallyChecksForUpdates

    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Toggle("Give new apps dark icons automatically", isOn: $model.autoApply)
            }
            Section {
                LabeledContent("Revert all icons") {
                    Button("Revert All…", role: .destructive) { confirmRevert = true }
                        .disabled(model.items(.applied).isEmpty || model.working)
                }
            }
            Section {
                Toggle("Check for updates automatically", isOn: $checksForUpdates)
                    .onChange(of: checksForUpdates) { _, enabled in
                        Updater.shared.automaticallyChecksForUpdates = enabled
                    }
                LabeledContent("Version \(Self.version)") {
                    Button("Check Now") { Updater.shared.checkForUpdates() }
                }
            }
            if let stored = model.license.stored {
                Section {
                    LabeledContent("License", value: stored.email ?? "••••••••" + stored.key.suffix(8))
                    LabeledContent("Move to another Mac") {
                        Button("Remove License") { Task { await model.license.remove() } }
                    }
                }
            }
            MoreFromWodiomSection()
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 8, for: .scrollContent)
        .frame(width: 460)
        .frame(maxHeight: 640)
        .fixedSize(horizontal: false, vertical: true)
        .confirmationDialog("Revert all icons?", isPresented: $confirmRevert) {
            Button("Revert All", role: .destructive) { Task { await model.revertAll() } }
        } message: {
            Text("Apps go back to the icons they had before.")
        }
    }
}
