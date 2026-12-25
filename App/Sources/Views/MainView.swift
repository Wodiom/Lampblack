import LampblackKit
import SwiftUI

/// The first run until the helper is allowed and Lampblack has Full Disk Access, then the app list.
struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.license.isLicensed && model.helper == .ready && model.fullDiskAccess {
                MainView()
            } else {
                WelcomeView()
            }
        }
        .task { await model.scan() }
        .alert("Something went wrong", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.alert ?? "")
        }
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var model
    @State private var group: AppGroup? = .ready

    var body: some View {
        NavigationSplitView {
            List(AppGroup.allCases, selection: $group) { group in
                Text(group.title).badge(model.items(group).count)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(200)
        } detail: {
            AppGrid(group: group ?? .ready)
                .sheet(isPresented: Binding(get: { model.bringingIcon != nil }, set: { if !$0 { model.bringingIcon = nil } })) {
                    if let bringing = model.bringingIcon { OwnIconSheet(item: bringing.item, dropped: bringing.dropped) }
                }
        }
        .navigationTitle(group?.title ?? "")
        .sheet(isPresented: Binding(get: { model.reporting != nil }, set: { if !$0 { model.reporting = nil } })) {
            if let reporting = model.reporting { ReportSheet(item: reporting.item, group: reporting.group) }
        }
    }
}

struct AppGrid: View {
    @Environment(AppModel.self) private var model
    @State private var sharing = false
    let group: AppGroup

    var body: some View {
        let items = model.items(group)
        VStack(spacing: 0) {
            if items.isEmpty {
                if model.scanning {
                    ProgressView().controlSize(.large).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView(emptyTitle, systemImage: "moon")
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 14) {
                        ForEach(items) { Tile(item: $0, group: group) }
                    }
                    .padding(20)
                }
            }
            if !items.isEmpty {
                switch group {
                case .ready: applyBar
                case .applied: shareBar
                case .custom, .alreadyDark: EmptyView()
                }
            }
        }
        .disabled(model.working)
        .sheet(isPresented: $sharing) { ShareDockSheet() }
    }

    private var emptyTitle: String {
        switch group {
        case .ready: "Every app has a dark icon"
        case .applied: "No dark icons applied yet"
        case .custom: "No apps with custom icons"
        case .alreadyDark: "No apps here"
        }
    }

    private var applyBar: some View {
        let count = model.selectedCount
        return bar {
            if model.working { ProgressView().controlSize(.small) }
            Button(count == 1 ? "Apply to 1 App" : "Apply to \(count) Apps") {
                Task { await model.applySelected() }
            }
            .buttonStyle(.borderedProminent)
            .tint(count == 0 ? .gray : .accentColor)
            .disabled(count == 0)
        }
    }

    private var shareBar: some View {
        bar { Button("Share Your Dock…") { sharing = true } }
    }

    private func bar(@ViewBuilder content: () -> some View) -> some View {
        HStack {
            Spacer()
            content()
        }
        .controlSize(.large)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .overlay(alignment: .top) { Divider() }
    }
}

struct Tile: View {
    @Environment(AppModel.self) private var model
    let item: AppItem
    let group: AppGroup

    var body: some View {
        VStack(spacing: 8) {
            icons.frame(height: 84)
            HStack(spacing: 4) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                if let error = model.errors[item.id] {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red).help(error)
                }
            }
            .font(.callout)
            switch group {
            case .applied:
                if item.own { Text("Your icon").font(.caption).foregroundStyle(.secondary) }
                Button("Revert") { Task { await model.revert([item]) } }
            case .custom:
                Button("Include") { Task { await model.include(item) } }
            case .ready where item.leftOut:
                Text("Reported").font(.caption).foregroundStyle(.secondary)
            case .ready, .alreadyDark:
                EmptyView()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.fill.quaternary, in: .rect(cornerRadius: 12))
        .contextMenu {
            Button("Use Your Own Icon…") { model.bringingIcon = (item, nil) }
            if group != .custom && !item.own {
                Button("Report Bad Icon…") { model.reporting = (item, group) }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, !model.working else { return false }
            model.bringingIcon = (item, url)
            return true
        }
        .overlay(alignment: .topLeading) {
            if group == .ready {
                Toggle(item.name, isOn: Binding(
                    get: { model.selected.contains(item.id) },
                    set: { model.setSelected(item, $0) }))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .padding(10)
                    .help(item.review ?? "")
            }
        }
    }

    @ViewBuilder private var icons: some View {
        if group == .ready, let dark = item.preview {
            HStack(spacing: 6) {
                Image(nsImage: item.current).resizable().frame(width: 40, height: 40)
                Image(systemName: "chevron.compact.right").foregroundStyle(.secondary)
                Image(nsImage: dark).resizable().frame(width: 80, height: 80)
            }
        } else {
            Image(nsImage: item.current).resizable().frame(width: 80, height: 80)
        }
    }
}
