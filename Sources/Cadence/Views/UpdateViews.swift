import SwiftUI
import AppKit

/// The update sheet: what's new, then Remind Me Later / Cancel / Update.
/// Also shows "Checking…", "You're up to date" and errors when checking by hand.
struct UpdatePromptView: View {
    @Environment(Updater.self) private var updater

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title2.bold())
                    Text(subtitle).font(.callout).foregroundStyle(.secondary)
                }
            }

            content

            HStack {
                buttons
            }
        }
        .padding(22)
        .frame(width: 520)
    }

    private var title: String {
        switch updater.phase {
        case .checking: return "Checking for Updates…"
        case .upToDate: return "You're Up to Date"
        case .available: return "A New Version of Cadence Is Available"
        case .downloading: return "Downloading Update…"
        case .installing: return "Installing Update…"
        case .failed: return "Update Problem"
        case .idle: return "Software Update"
        }
    }

    private var subtitle: String {
        switch updater.phase {
        case .available(let release):
            return "Cadence \(release.version) is available. You have \(updater.currentVersion)."
        case .upToDate:
            return "Cadence \(updater.currentVersion) is the latest version."
        case .installing:
            return "Cadence will restart in a moment."
        default:
            return "Cadence \(updater.currentVersion)"
        }
    }

    @ViewBuilder
    private var content: some View {
        switch updater.phase {
        case .available(let release):
            VStack(alignment: .leading, spacing: 6) {
                Text("What's New").font(.headline)
                ScrollView {
                    ReleaseNotesView(markdown: release.notes)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .frame(height: 220)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
            }
        case .checking:
            ProgressView().controlSize(.small)
        case .downloading(let progress):
            ProgressView(value: progress) {
                Text("\(Int(progress * 100))%").font(.caption.monospacedDigit())
            }
        case .installing:
            ProgressView().controlSize(.small)
        case .failed(let message):
            Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        case .upToDate, .idle:
            EmptyView()
        }
    }

    @ViewBuilder
    private var buttons: some View {
        switch updater.phase {
        case .available(let release):
            Button("Release Page") { NSWorkspace.shared.open(release.pageURL) }
            Spacer()
            Button("Remind Me Later") { updater.remindLater() }
                .help("Ask again after Cadence has been opened 5 more times")
            Button("Cancel", role: .cancel) { updater.cancel() }
                .keyboardShortcut(.cancelAction)
            Button("Update") { updater.installUpdate() }
                .keyboardShortcut(.defaultAction)
        case .downloading, .installing, .checking:
            Spacer()
        case .failed:
            Button("Open Releases Page") {
                NSWorkspace.shared.open(URL(string: "https://github.com/\(Updater.repository)/releases/latest")!)
            }
            Spacer()
            Button("Close") { updater.cancel() }
                .keyboardShortcut(.defaultAction)
        case .upToDate, .idle:
            Spacer()
            Button("OK") { updater.cancel() }
                .keyboardShortcut(.defaultAction)
        }
    }
}

/// Renders the changelog-style release notes: "### Heading" lines and "- bullet" lines.
/// The "Install" section (instructions for downloading by hand) is left out.
struct ReleaseNotesView: View {
    let markdown: String

    private var lines: [String] {
        var out: [String] = []
        var skipping = false
        for raw in markdown.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") {
                skipping = line.lowercased().contains("install")
            }
            if !skipping { out.append(line) }
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(lines.enumerated()), id: \.offset) { item in
                let line = item.element
                if line.hasPrefix("#") {
                    Text(line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces))
                        .font(.subheadline.bold())
                        .padding(.top, item.offset == 0 ? 0 : 6)
                } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•")
                        Text(inline(String(line.dropFirst(2))))
                    }
                    .font(.callout)
                } else if !line.isEmpty {
                    Text(inline(line)).font(.callout)
                }
            }
            if lines.allSatisfy({ $0.isEmpty }) {
                Text("No release notes.").foregroundStyle(.secondary)
            }
        }
        .textSelection(.enabled)
    }

    private func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text)) ?? AttributedString(text)
    }
}

/// Settings window (⌘,).
struct SettingsView: View {
    var body: some View {
        TabView {
            UpdatesSettingsView()
                .tabItem { Label("Updates", systemImage: "arrow.down.circle") }
        }
        .frame(width: 460)
    }
}

struct UpdatesSettingsView: View {
    @Environment(Updater.self) private var updater
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Form {
            Section {
                LabeledContent("Installed version", value: updater.currentVersion)
                if let release = updater.availableRelease {
                    LabeledContent("Available", value: release.version)
                }
                LabeledContent("Last checked", value: lastCheckedText)
            }
            Section {
                Toggle(
                    "Check for updates when Cadence opens",
                    isOn: Binding(get: { updater.automaticChecks }, set: { updater.setAutomaticChecks($0) })
                )
                HStack {
                    Button("Check Now") {
                        openWindow(id: "main")
                        updater.checkNow()
                    }
                        .disabled(updater.phase == .checking)
                    if updater.availableRelease != nil {
                        Button("Update Now…") {
                            openWindow(id: "main")
                            updater.isPromptShown = true
                        }
                    }
                    Spacer()
                    if updater.phase == .checking { ProgressView().controlSize(.small) }
                }
            } footer: {
                Text("Updates come from Cadence's releases on GitHub. \"Remind Me Later\" waits for 5 launches before asking again.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.vertical, 8)
    }

    private var lastCheckedText: String {
        guard let date = updater.lastChecked else { return "Never" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}
