import SwiftUI

struct AddAccountSheet: View {
    let onCreate: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var displayName: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add New Account").font(.headline)
            Text("Creates ~/.claude-<slug> and opens Terminal running `claude /login`. Finish the login there, then Import from detected apps.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("Account display name (e.g. Nolan Account)", text: $displayName)
                .textFieldStyle(.roundedBorder)
                .onSubmit(submit)

            if !slug.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "folder").foregroundStyle(.secondary)
                    Text("~/.claude-\(slug)")
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Create & Open Terminal", action: submit)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(slug.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private var slug: String {
        AccountManager.slugify(displayName)
    }

    private func submit() {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !slug.isEmpty else { return }
        onCreate(trimmed)
        dismiss()
    }
}
