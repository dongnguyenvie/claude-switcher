import SwiftUI

struct AccountListView: View {
    @EnvironmentObject var manager: AccountManager
    @Binding var selection: Account.ID?

    var body: some View {
        List(selection: $selection) {
            Section("Accounts (\(manager.accounts.count))") {
                if manager.accounts.isEmpty {
                    Text("No saved accounts yet.")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                } else {
                    ForEach(manager.accounts) { account in
                        AccountRow(account: account, isCurrent: account.name == manager.currentAccountName)
                            .tag(account.id)
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }
}

struct AccountRow: View {
    let account: Account
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isCurrent ? "checkmark.circle.fill" : "person.crop.circle")
                .foregroundStyle(isCurrent ? .green : .secondary)
                .imageScale(.large)
            VStack(alignment: .leading, spacing: 2) {
                Text(account.name)
                    .font(.body).fontWeight(isCurrent ? .semibold : .regular)
                if let date = account.modifiedAt {
                    Text(date.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if isCurrent {
                Text("ACTIVE")
                    .font(.caption2).bold()
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.green.opacity(0.15), in: Capsule())
                    .foregroundStyle(.green)
            }
        }
        .padding(.vertical, 2)
    }
}
