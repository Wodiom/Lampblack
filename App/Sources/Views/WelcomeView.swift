import SwiftUI

/// First run: what Lampblack does, allowing its helper, then Full Disk Access. Moves on by itself
/// once each is allowed.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @State private var asked = false
    @State private var askedForAccess = false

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
            } else if model.helper != .ready {
                step(symbol: "lock", title: "Allow Lampblack to change icons",
                     text: "Turn on Lampblack under Allow in the Background.")
                Spacer()
                Button("Open System Settings") { allow() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.extraLarge)
                if model.helper == .needsApproval { waiting }
            } else {
                step(symbol: "externaldrive", title: "Allow Full Disk Access",
                     text: "Turn on Lampblack under Full Disk Access.")
                Spacer()
                Button("Open System Settings") { allowAccess() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.extraLarge)
                if askedForAccess { waiting }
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

    private var waiting: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text("Waiting for approval")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.top, 12)
    }

    private func allow() {
        asked = true
        Task { await model.installHelper() }
    }

    private func allowAccess() {
        askedForAccess = true
        Task { await model.requestFullDiskAccess() }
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
