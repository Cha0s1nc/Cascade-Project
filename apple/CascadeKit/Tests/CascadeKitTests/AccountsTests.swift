import Foundation
import Testing
@testable import CascadeKit

@Suite struct AccountsTests {
    private final class Secrets: @unchecked Sendable {
        var all: [String: String] = [:]
        var store: SecretStore { SecretStore(get: { self.all[$0] }, set: { self.all[$0] = $1 }) }
    }
    private let defaults: UserDefaults
    private let secrets = Secrets()

    init() {
        let name = "accounts-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
    }

    private func accounts() -> Accounts { Accounts(defaults: defaults, secrets: secrets.store) }

    /// What an install from before accounts has.
    private func signedInBefore() {
        defaults.set("https://home", forKey: "cascade.serverUrl")
        defaults.set("u1", forKey: "cascade.userId")
        defaults.set("jon", forKey: "cascade.username")
        defaults.set("phone-1", forKey: "cascade.deviceId")
        defaults.set(["music"], forKey: "cascade.libraryIds")
        secrets.all["token"] = "t1"
        secrets.all["proxyHeaders"] = "h1"
    }

    @Test func theSignInFromBeforeBecomesTheFirstAccount() {
        signedInBefore()
        let a = accounts()
        #expect(a.list.count == 1)
        #expect(a.active?.username == "jon")
        #expect(a.active?.deviceId == "phone-1")
        #expect(secrets.all["token"] == "t1")
        #expect(defaults.stringArray(forKey: "cascade.libraryIds") == ["music"])
        // And is not listed again by the next launch.
        #expect(accounts().list == a.list)
    }

    @Test func aSecondAccountKeepsToItself() throws {
        signedInBefore()
        var a = accounts()
        let first = try #require(a.active)
        let device = a.deviceId(server: "https://home/", username: "sam")
        #expect(device != "phone-1")
        a.beginAdding()
        #expect(secrets.all["proxyHeaders"] == nil)   // never sent to what is typed next
        a.signedIn(server: "https://home/", userId: "u2", username: "sam", deviceId: device, token: "t2")
        #expect(a.list.count == 2)
        #expect(a.active?.username == "sam")
        #expect(a.active?.server == "https://home")
        #expect(secrets.all["token"] == "t2")
        #expect(secrets.all["proxyHeaders"] == nil)
        #expect(defaults.string(forKey: "cascade.deviceId") == device)
        #expect(defaults.stringArray(forKey: "cascade.libraryIds") == nil)

        defaults.set(["sams"], forKey: "cascade.libraryIds")
        let did1 = a.makeActive(first.id)
        #expect(did1)
        #expect(defaults.stringArray(forKey: "cascade.libraryIds") == ["music"])
        #expect(defaults.string(forKey: "cascade.userId") == "u1")
        #expect(defaults.string(forKey: "cascade.deviceId") == "phone-1")
        #expect(secrets.all["token"] == "t1")
        #expect(secrets.all["proxyHeaders"] == "h1")

        // A relaunch is still on the same one, with both listed.
        var again = accounts()
        #expect(again.active?.id == first.id)
        #expect(again.list.count == 2)
        let sam = try #require(again.list.first { $0.username == "sam" })
        let did2 = again.makeActive(sam.id)
        #expect(did2)
        #expect(defaults.stringArray(forKey: "cascade.libraryIds") == ["sams"])
    }

    @Test func aCancelledAddChangesNothing() {
        signedInBefore()
        let a = accounts()
        a.beginAdding()
        secrets.all["proxyHeaders"] = "typed for another server"
        a.endAdding()
        #expect(secrets.all["proxyHeaders"] == "h1")
        #expect(a.active?.username == "jon")
    }

    @Test func closedInTheMiddleOfAddingTheHeadersComeBack() {
        signedInBefore()
        accounts().beginAdding()
        secrets.all["proxyHeaders"] = "typed for another server"
        _ = accounts()
        #expect(secrets.all["proxyHeaders"] == "h1")
    }

    @Test func signingOutGoesOnWithTheOther() throws {
        signedInBefore()
        var a = accounts()
        let first = try #require(a.active)
        a.signedIn(server: "https://home", userId: "u2", username: "sam", deviceId: "phone-2", token: "t2")
        let next = a.signOut()
        #expect(next?.id == first.id)
        #expect(a.active == nil)
        #expect(secrets.all["token"] == nil)
        #expect(a.list.count == 2)
        let did3 = a.makeActive(first.id)
        #expect(did3)
        // Sam is listed, signed out, and cannot be switched to without signing in.
        let sam = try #require(a.list.first { $0.username == "sam" })
        #expect(sam.signedOut)
        let did4 = a.makeActive(sam.id)
        #expect(!did4)
        #expect(a.active?.id == first.id)
        #expect(secrets.all["proxyHeaders"] == "h1")
        secrets.all["proxyHeaders.\(sam.id)"] = "sams"
        a.beginAdding(again: sam.id)
        #expect(secrets.all["proxyHeaders"] == "sams")
        // Signing in again is the same account, under its own device id.
        #expect(a.deviceId(server: "https://home", username: "Sam") == "phone-2")
        a.signedIn(server: "https://home", userId: "u2", username: "sam", deviceId: "phone-2", token: "t3")
        #expect(a.list.count == 2)
        #expect(a.active?.id == sam.id)
        #expect(a.active?.signedOut == false)
        #expect(secrets.all["token"] == "t3")
        #expect(secrets.all["proxyHeaders"] == "sams")
    }

    @Test func signingOutOfTheLastOneKeepsItsAddressAndSettings() throws {
        signedInBefore()
        var a = accounts()
        let next = a.signOut()
        #expect(next == nil)
        #expect(defaults.string(forKey: "cascade.serverUrl") == "https://home")
        #expect(defaults.string(forKey: "cascade.userId") == nil)
        #expect(secrets.all["proxyHeaders"] == "h1")
        // Someone else signs in: the device id the first account holds is not theirs to use.
        #expect(a.deviceId(server: "https://home", username: "sam") != "phone-1")
        #expect(a.deviceId(server: "https://home", username: nil) != "phone-1")
        a.signedIn(server: "https://home", userId: "u1", username: "jon", deviceId: "phone-1", token: "t4")
        #expect(a.list.count == 1)
        #expect(defaults.stringArray(forKey: "cascade.libraryIds") == ["music"])
        #expect(secrets.all["token"] == "t4")
    }

    @Test func theFirstSignInEverKeepsWhatWasThere() {
        defaults.set("phone-1", forKey: "cascade.deviceId")
        defaults.set(["p1"], forKey: "cascade.recentPlaylists")
        var a = accounts()
        #expect(a.deviceId(server: "https://home", username: "jon") == "phone-1")
        secrets.all["proxyHeaders"] = "h1"
        a.signedIn(server: "https://home", userId: "u1", username: "jon", deviceId: "phone-1", token: "t1")
        #expect(defaults.stringArray(forKey: "cascade.recentPlaylists") == ["p1"])
        #expect(secrets.all["proxyHeaders"] == "h1")
        #expect(a.active?.username == "jon")
        #expect(secrets.all["token"] == "t1")
    }

    @Test func removingForgetsEverything() throws {
        signedInBefore()
        var a = accounts()
        let first = try #require(a.active)
        a.remove(first.id)
        #expect(a.list.count == 1)   // never the one in use
        a.signedIn(server: "https://other", userId: "u9", username: "jon", deviceId: "phone-9", token: "t9")
        a.remove(first.id)
        #expect(a.list.map(\.server) == ["https://other"])
        #expect(!secrets.all.keys.contains { $0.contains(first.id) })
        #expect(!defaults.dictionaryRepresentation().keys.contains { $0.contains(first.id) })
    }
}
