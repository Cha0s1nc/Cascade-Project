#if os(iOS)
import SwiftUI
import CascadeKit

extension SecretStore {
    static let keychain = SecretStore(get: { Keychain.get($0) },
                                      set: { name, value in
        if let value { Keychain.set(value, for: name) } else { Keychain.remove(name) }
    })
}

/// Settings' first section: everyone signed in on this phone. A tap switches, or asks a
/// signed out one to sign in again.
struct AccountsSection: View {
    @Environment(AppState.self) private var state
    @Binding var asking: Asking
    @State private var switching: String?

    /// What the sign-in screen opens with: one of these accounts again, or a new one.
    struct SignInRequest: Identifiable {
        let id = UUID()
        var server: String
        var username = ""
    }

    /// What the section has open. The page shows it (`accountQuestions`): a sheet on a list's
    /// section never appears.
    struct Asking {
        var signingIn: SignInRequest?
        var removing: Account?
    }

    var body: some View {
        Section {
            ForEach(state.accounts.list) { account in
                row(account)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if !isActive(account) { Button("Remove", role: .destructive) { asking.removing = account } }
                    }
                    .contextMenu {
                        if !isActive(account) { Button("Remove Account", systemImage: "trash", role: .destructive) { asking.removing = account } }
                    }
            }
            if !state.isOffline {
                Button {
                    state.beginAddingAccount()
                    asking.signingIn = SignInRequest(server: state.config?.url ?? "")
                } label: {
                    Label("Add Account\u{2026}", systemImage: "plus")
                }
            }
        } header: {
            Text("Accounts")
        } footer: {
            if state.accounts.list.count > 1 {
                Text("Each account keeps its own libraries, smart playlists and downloads.")
            }
        }
    }

    private func isActive(_ account: Account) -> Bool { account.id == state.accounts.activeId }

    private func row(_ account: Account) -> some View {
        let active = isActive(account)
        return Button {
            guard !active, switching == nil else { return }
            if account.signedOut {
                guard !state.isOffline else { return }
                state.beginAddingAccount(again: account)
                asking.signingIn = SignInRequest(server: account.server, username: account.username ?? "")
                return
            }
            switching = account.id
            Task {
                await state.switchAccount(to: account)
                switching = nil
            }
        } label: {
            HStack(spacing: 12) {
                Text((account.username ?? "?").prefix(1).uppercased())
                    .font(.display(18))
                    .foregroundStyle(active ? Cx.ink : Cx.text)
                    .frame(width: 38, height: 38)
                    .background(active ? Cx.accent : Cx.text.opacity(0.1), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.username ?? "Unknown").cx(.row).foregroundStyle(Cx.text).lineLimit(1)
                    Text(account.signedOut ? "Signed out" : URL(string: account.server)?.host() ?? account.server)
                        .cx(.small).foregroundStyle(Cx.text2).lineLimit(1)
                }
                Spacer()
                if switching == account.id {
                    ProgressView()
                } else if active {
                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Cx.accent).accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(account.username ?? "Unknown")
        .accessibilityValue(active ? "Current account" : account.signedOut ? "Signed out" : account.server)
    }
}

extension View {
    /// The sign-in sheet and the remove question of `AccountsSection`, for the page it is on.
    func accountQuestions(_ asking: Binding<AccountsSection.Asking>) -> some View {
        modifier(AccountQuestions(asking: asking))
    }
}

private struct AccountQuestions: ViewModifier {
    @Environment(AppState.self) private var state
    @Binding var asking: AccountsSection.Asking

    func body(content: Content) -> some View {
        content
            .sheet(item: $asking.signingIn, onDismiss: state.endAddingAccount) { request in
                NavigationStack {
                    SignInView(adding: request).cxPageBackground()
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { asking.signingIn = nil } }
                        }
                }
            }
            .confirmation("Remove \(asking.removing?.username ?? "this account")?",
                          isPresented: Binding(get: { asking.removing != nil }, set: { if !$0 { asking.removing = nil } }),
                          message: "Its downloads and settings are deleted from this phone. The account on the server stays.") {
                Button("Remove", role: .destructive) { [removing = asking.removing] in
                    if let removing { Task { await state.removeAccount(removing) } }
                }
            }
    }
}
#endif
