import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmRevert = false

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
            if let stored = model.license.stored {
                Section {
                    LabeledContent("License", value: stored.email ?? "••••••••" + stored.key.suffix(8))
                    LabeledContent("Move to another Mac") {
                        Button("Remove License") { Task { await model.license.remove() } }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 8, for: .scrollContent)
        .scrollDisabled(true)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .confirmationDialog("Revert all icons?", isPresented: $confirmRevert) {
            Button("Revert All", role: .destructive) { Task { await model.revertAll() } }
        } message: {
            Text("Apps go back to the icons they had before.")
        }
    }
}
