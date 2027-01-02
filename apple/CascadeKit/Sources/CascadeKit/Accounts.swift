import Foundation

// Several sign-ins on one phone, one active at a time (Flutter's accounts.dart).
//
// The active account lives where the only one always did: its token under "token" in
// the keychain, the rest in `cascade.serverUrl` and its neighbours, so a sign-in from
// before this existed simply becomes the first in the list, and the rest of the app
// reads them where it always has. Each account keeps its own device id (Jellyfin keys
// a session by it, and a second sign-in under the same one ends the first), and its
// own copy of the settings that belong to a person rather than to the phone, which
// are swapped in and out on a switch.

public struct Account: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public var server: String
    public var userId: String
    public var username: String?
    public var deviceId: String
    /// Kept in the list, its downloads and settings with it, until it is removed.
    public var signedOut = false
}

/// The keychain, or a dictionary in the tests.
public struct SecretStore: Sendable {
    public var get: @Sendable (String) -> String?
    /// Nil removes it.
    public var set: @Sendable (String, String?) -> Void
    public init(get: @escaping @Sendable (String) -> String?, set: @escaping @Sendable (String, String?) -> Void) {
        self.get = get
        self.set = set
    }
}

public struct Accounts {
    public private(set) var list: [Account]
    public private(set) var activeId: String?
    private let defaults: UserDefaults
    private let secrets: SecretStore

    /// What belongs to an account; the look, the sound and the rest stay with the phone.
    static let settings = ["libraryIds", "movieLibraryIds", "showLibraryIds", "collapsedLibs", "smartPlaylists", "recentPlaylists",
                           "albumsPrefs", "artistsPrefs", "playlistsPrefs", "moviesPrefs", "showsPrefs"].map { "cascade.\($0)" }
    /// Reverse proxy headers go to one account's server and never another's.
    static let headers = "proxyHeaders"

    public init(defaults: UserDefaults = .standard, secrets: SecretStore) {
        self.defaults = defaults
        self.secrets = secrets
        list = defaults.data(forKey: "cascade.accounts").flatMap { try? JSONDecoder().decode([Account].self, from: $0) } ?? []
        // Closed while an account was being added: back to the headers of the one that is active.
        if let id = defaults.string(forKey: Self.addingKey) {
            secrets.set(Self.headers, secrets.get("\(Self.headers).\(id)"))
            defaults.removeObject(forKey: Self.addingKey)
        }
        // The session the app will restore, listed if it is not yet.
        guard let token = secrets.get("token"), let server = defaults.string(forKey: "cascade.serverUrl"),
              let userId = defaults.string(forKey: "cascade.userId") else { return }
        if let known = find(server, userId) {
            activeId = known.id
            secrets.set("token.\(known.id)", token)
            update(known.id) { $0.signedOut = false }
        } else if let deviceId = defaults.string(forKey: "cascade.deviceId") {
            let first = Account(id: UUID().uuidString, server: server, userId: userId,
                                username: defaults.string(forKey: "cascade.username"), deviceId: deviceId)
            list.append(first)
            activeId = first.id
            secrets.set("token.\(first.id)", token)
            save()
        }
    }

    public var active: Account? { list.first { $0.id == activeId } }

    private func find(_ server: String, _ userId: String) -> Account? {
        list.first { $0.userId == userId && $0.server.caseInsensitiveCompare(server) == .orderedSame }
    }

    /// The device id to sign in to `server` with: this account's own when it is listed,
    /// never one another account holds. Quick Connect does not say who is coming, and
    /// gets a new one.
    public func deviceId(server: String, username: String?) -> String {
        let server = Self.trimmed(server)
        if let username, let known = list.first(where: {
            $0.server.caseInsensitiveCompare(server) == .orderedSame && $0.username?.caseInsensitiveCompare(username) == .orderedSame
        }) { return known.deviceId }
        if let current = defaults.string(forKey: "cascade.deviceId"), !list.contains(where: { $0.deviceId == current }) { return current }
        return UUID().uuidString
    }

    static func trimmed(_ server: String) -> String {
        var s = server.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    // MARK: Changes

    /// Someone signed in: a new account, or a listed one again. It becomes the active one.
    public mutating func signedIn(server: String, userId: String, username: String?, deviceId: String, token: String) {
        let server = Self.trimmed(server)
        // What the sign-in screen used to get here is this server's.
        let used = secrets.get(Self.headers)
        let first = list.isEmpty
        let known = find(server, userId)
        endAdding()
        if known?.id != activeId || activeId == nil { leave(clearing: !first) }
        let account = Account(id: known?.id ?? UUID().uuidString, server: server, userId: userId,
                              username: username ?? known?.username, deviceId: deviceId)
        if let i = list.firstIndex(where: { $0.id == account.id }) { list[i] = account } else { list.append(account) }
        secrets.set("token.\(account.id)", token)
        if activeId != account.id, !first { enter(account) } else { write(account) }
        activeId = account.id
        secrets.set(Self.headers, used)
        save()
    }

    /// False when that account has no token to go back to: it has to sign in again.
    public mutating func makeActive(_ id: String) -> Bool {
        guard id != activeId, let account = list.first(where: { $0.id == id }), !account.signedOut,
              secrets.get("token.\(id)") != nil else { return false }
        leave(clearing: true)
        enter(account)
        activeId = id
        return true
    }

    /// Signs the active account out and keeps it in the list. Returns one that is still
    /// signed in, to go on with.
    public mutating func signOut() -> Account? {
        let left = activeId
        if let id = left {
            secrets.set("token.\(id)", nil)
            update(id) { $0.signedOut = true }
        }
        leave(clearing: true)
        secrets.set("token", nil)
        // The address stays, so that signing back in starts from it.
        for key in ["cascade.userId", "cascade.username"] { defaults.removeObject(forKey: key) }
        if let next = list.first(where: { !$0.signedOut }) { return next }
        // So do its headers then: that server will not even take a sign-in without them.
        secrets.set(Self.headers, left.flatMap { secrets.get("\(Self.headers).\($0)") })
        return nil
    }

    /// Forgets an account that is not the active one, with its settings.
    public mutating func remove(_ id: String) {
        guard id != activeId else { return }
        list.removeAll { $0.id == id }
        secrets.set("token.\(id)", nil)
        secrets.set("\(Self.headers).\(id)", nil)
        defaults.removeObject(forKey: Self.stash(id))
        save()
    }

    public mutating func rename(_ id: String, _ username: String) { update(id) { $0.username = username } }

    // MARK: Adding

    private static let addingKey = "cascade.addingFrom"

    /// Before the sign-in screen opens over a signed-in account: its headers are put away,
    /// so they are not sent to whatever address is typed there. `again` is a signed out
    /// account of the list, whose own headers are used.
    public func beginAdding(again: String? = nil) {
        guard let id = activeId else { return }
        secrets.set("\(Self.headers).\(id)", secrets.get(Self.headers))
        defaults.set(id, forKey: Self.addingKey)
        secrets.set(Self.headers, again.flatMap { secrets.get("\(Self.headers).\($0)") })
    }

    /// The screen closed without a sign-in (or before taking one in): the headers come back.
    public func endAdding() {
        guard let id = defaults.string(forKey: Self.addingKey) else { return }
        secrets.set(Self.headers, secrets.get("\(Self.headers).\(id)"))
        defaults.removeObject(forKey: Self.addingKey)
    }

    // MARK: Swapping

    private static func stash(_ id: String) -> String { "cascade.account.\(id)" }

    /// Puts the active account's settings away. `clearing` is off for the first account
    /// ever: what is there from before it signed in was this person's.
    private mutating func leave(clearing: Bool) {
        if let id = activeId {
            var kept: [String: Any] = [:]
            for key in Self.settings { kept[key] = defaults.object(forKey: key) }
            defaults.set(kept, forKey: Self.stash(id))
            secrets.set("\(Self.headers).\(id)", secrets.get(Self.headers))
        }
        activeId = nil
        guard clearing else { return }
        for key in Self.settings { defaults.removeObject(forKey: key) }
        secrets.set(Self.headers, nil)
    }

    private func enter(_ account: Account) {
        let kept = defaults.dictionary(forKey: Self.stash(account.id)) ?? [:]
        for key in Self.settings { defaults.set(kept[key], forKey: key) }
        secrets.set(Self.headers, secrets.get("\(Self.headers).\(account.id)"))
        write(account)
    }

    private func write(_ account: Account) {
        defaults.set(account.server, forKey: "cascade.serverUrl")
        defaults.set(account.userId, forKey: "cascade.userId")
        defaults.set(account.username, forKey: "cascade.username")
        defaults.set(account.deviceId, forKey: "cascade.deviceId")
        secrets.set("token", secrets.get("token.\(account.id)"))
    }

    private mutating func update(_ id: String, _ change: (inout Account) -> Void) {
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        change(&list[i])
        save()
    }

    private func save() { defaults.set(try? JSONEncoder().encode(list), forKey: "cascade.accounts") }
}
