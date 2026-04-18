import SwiftUI

enum ImportSource: Identifiable {
    case external(ExternalSource)
    case directory(URL)
    case archive(URL)

    var id: String {
        switch self {
        case .external(let s): return "ext:\(s.url.path)"
        case .directory(let u): return "dir:\(u.path)"
        case .archive(let u): return "zip:\(u.path)"
        }
    }

    var title: String {
        switch self {
        case .external(let s): return "Import from \(s.variant)"
        case .directory(let u): return "Import from \(u.lastPathComponent)"
        case .archive(let u): return "Import archive \(u.lastPathComponent)"
        }
    }

    var subtitle: String {
        switch self {
        case .external(let s): return s.url.path
        case .directory(let u): return u.path
        case .archive(let u): return u.path
        }
    }

    var suggestedName: String {
        switch self {
        case .external(let s): return s.variant
        case .directory(let u):
            let n = u.lastPathComponent
            return n.hasPrefix(".claude-") ? String(n.dropFirst(".claude-".count)) : n
        case .archive(let u): return u.deletingPathExtension().lastPathComponent
        }
    }
}

struct ImportSheet: View {
    let source: ImportSource
    let onImport: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(source.title).font(.headline)
            Text(source.subtitle)
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            Divider()
            Text("Save as account name").font(.callout)
            TextField("e.g. \(source.suggestedName)", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(submit)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Import", action: submit)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmed.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { if name.isEmpty { name = source.suggestedName } }
    }

    private var trimmed: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func submit() {
        guard !trimmed.isEmpty else { return }
        onImport(trimmed)
        dismiss()
    }
}
