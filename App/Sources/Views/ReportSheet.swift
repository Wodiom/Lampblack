import SwiftUI

/// Report Bad Icon: the app's icons side by side, what's wrong, and whether to leave the app out.
struct ReportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: AppItem
    let group: AppGroup

    @State private var icons: BadIconReport.Icons?
    @State private var kind: BadIconReport.Kind
    @State private var note = ""
    @State private var email = ""
    @State private var leaveOut = true
    @State private var sending = false
    @State private var sent = false
    @State private var failure: String?

    init(item: AppItem, group: AppGroup) {
        self.item = item
        self.group = group
        _kind = State(initialValue: group == .alreadyDark ? .macos : .logo)
    }

    private var canLeaveOut: Bool { group == .ready || group == .applied }
    private var emailIsValid: Bool {
        let email = email.trimmingCharacters(in: .whitespaces)
        return email.isEmpty || BadIconReport.isPlausibleEmail(email)
    }
    private var canSend: Bool { icons?.light != nil && emailIsValid && !sending }

    var body: some View {
        VStack(spacing: 0) {
            if sent { thanks } else { form }
        }
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .interactiveDismissDisabled(sending)
        .task { icons = await model.reportIcons(for: item, in: group) }
    }

    private var form: some View {
        VStack(spacing: 0) {
            Text("Report \(item.name)'s Icon").font(.headline).padding(.top, 20)
            iconRow.padding(.vertical, 16)
            Form {
                Picker("What's wrong", selection: $kind) {
                    ForEach(BadIconReport.Kind.allCases) { Text($0.title).tag($0) }
                }
                TextField("Note", text: $note, prompt: Text("Anything else?"), axis: .vertical)
                    .lineLimit(3...6)
                TextField("Email", text: $email, prompt: Text("For a reply"))
                if canLeaveOut {
                    Toggle(group == .applied ? "Revert it and leave it out until its icon changes" : "Leave it out until its icon changes",
                           isOn: $leaveOut)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .disabled(sending)
            if let failure {
                Text(failure).font(.callout).foregroundStyle(.red).padding(.horizontal, 20)
            } else if !emailIsValid {
                Text("That email doesn't look right.").font(.callout).foregroundStyle(.red).padding(.horizontal, 20)
            }
            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(sending)
                Spacer()
                if sending { ProgressView().controlSize(.small) }
                Button("Send") { Task { await send() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSend)
            }
            .padding(20)
        }
    }

    private var iconRow: some View {
        HStack(alignment: .top, spacing: 24) {
            icon(icons?.light, "Original")
            if canLeaveOut { icon(icons?.lampblack, "Lampblack") }
            icon(icons?.macos, "macOS")
        }
    }

    private func icon(_ image: CGImage?, _ title: String) -> some View {
        VStack(spacing: 6) {
            Group {
                if let image {
                    Image(decorative: image, scale: 2)
                        .resizable()
                        .frame(width: 80, height: 80)
                } else if icons == nil {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "questionmark.square.dashed").font(.largeTitle).foregroundStyle(.tertiary)
                }
            }
            .frame(width: 80, height: 80)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var thanks: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(.green)
            Text("Thanks, your report was sent.").font(.headline)
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
                .padding(.top, 8)
        }
        .padding(28)
        .frame(maxWidth: .infinity)
    }

    private func send() async {
        guard let icons else { return }
        sending = true
        failure = nil
        defer { sending = false }
        let report = BadIconReport(kind: kind, note: note, email: email, app: item.url, icons: icons, reviewNote: item.review)
        do {
            try await report.send()
        } catch {
            failure = error.localizedDescription
            return
        }
        sent = true
        if canLeaveOut && leaveOut { await model.leaveOut(item, from: group) }
    }
}
