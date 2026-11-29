import SwiftUI

/// First run: what Lampblack does, then allowing its helper. Moves on by itself once the helper is allowed.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @State private var asked = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            if model.helper == .notRegistered && !asked {
                step(symbol: "circle.lefthalf.filled", title: "Dark icons for every app",
                     text: "Lampblack gives apps without a dark icon one that matches the rest of your Mac.")
                Spacer()
                Button("Continue") { allow() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.extraLarge)
            } else {
                step(symbol: "lock", title: "Allow Lampblack to change icons",
                     text: "Turn on Lampblack under Allow in the Background.")
                Spacer()
                Button("Open System Settings") { allow() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.extraLarge)
                if model.helper == .needsApproval {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Waiting for approval")
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.top, 12)
                }
            }
        }
        .padding(.horizontal, 48)
        .padding(.top, 40)
        .padding(.bottom, 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            // Approved earlier but the app was closed before it noticed.
            if model.helper == .needsApproval { await model.installHelper() }
        }
    }

    private func allow() {
        asked = true
        Task { await model.installHelper() }
    }

    private func step(symbol: String, title: String, text: String) -> some View {
        VStack(spacing: 0) {
            Image(systemName: symbol)
                .font(.system(size: 38, weight: .regular))
                .frame(width: 84, height: 84)
                .background(.fill.tertiary, in: .rect(cornerRadius: 20))
                .padding(.bottom, 22)
            Text(title).font(.title2.weight(.semibold)).padding(.bottom, 8)
            Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 300)
        }
    }
}
