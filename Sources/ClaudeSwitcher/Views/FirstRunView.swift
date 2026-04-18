import SwiftUI

struct FirstRunView: View {
    @EnvironmentObject var manager: AccountManager
    let onImport: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: manager.hasActiveConfig
                  ? "tray.and.arrow.down.fill"
                  : "person.crop.circle.badge.questionmark")
                .font(.system(size: 64))
                .foregroundStyle(manager.hasActiveConfig ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))

            Text("No saved accounts yet").font(.title2).bold()

            if manager.hasActiveConfig {
                VStack(spacing: 6) {
                    Text("Looks like you're already logged in.")
                        .font(.callout).foregroundStyle(.secondary)
                    Text("Import the active session as your first account.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)

                Button(action: onImport) {
                    Label("Import current account", systemImage: "square.and.arrow.down")
                        .frame(minWidth: 220)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Text("Snapshots ~/.claude.json and ~/.claude into ~/.claude-accounts/")
                    .font(.caption).foregroundStyle(.tertiary)
            } else {
                VStack(spacing: 6) {
                    Text("No active Claude session found.")
                        .font(.callout).foregroundStyle(.secondary)
                    Text("Run `claude login` in a terminal, then come back.")
                        .font(.callout).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .multilineTextAlignment(.center)

                Button {
                    manager.refresh()
                } label: {
                    Label("Check again", systemImage: "arrow.clockwise")
                        .frame(minWidth: 180)
                }
                .controlSize(.large)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
