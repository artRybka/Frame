import Foundation

/// People on the server (server: users.py, web/users_api.py): the owner
/// holds the server's own token; a household member ("Domownik") joined
/// with an invitation and has their own hearts, playlists and
/// notifications, without Konfiguracja; a guest ("Gość", 2026-11-19)
/// looks, searches, likes and adds works of their own, but never touches
/// the frame (no "Teraz", no "Ramka", nothing sent to it).
struct Me: Codable, Hashable, Sendable {
    var id: String
    var name: String
    /// "owner", "member" or "guest".
    var role: String
    /// This phone, when it joined with an invitation (nil: the server's token).
    var deviceId: String?
    /// Studies this person may still order today (nil: no limit).
    var studiesLeft: Int?
    /// Whether the server can have people (it has a token of its own).
    var people: Bool
    /// Works of "Restaurator Pro" this person may still order today (nil:
    /// no limit, or a server before 1.146).
    var proLeft: Int? = nil
    /// Photos this person may still have painted today ("Namaluj"; nil: no
    /// limit, or a server before 1.145.608).
    var paintLeft: Int? = nil

    /// Anything but a member or a guest is the owner (an older server).
    var isOwner: Bool { role != "member" && role != "guest" }
    var isGuest: Bool { role == "guest" }

    static let owner = Me(id: "owner", name: "Właściciel", role: "owner", deviceId: nil, studiesLeft: nil, people: false)
}

struct JoinRequest: Encodable, Sendable {
    var code: String
    var device: String
}

struct Joined: Decodable, Sendable {
    /// The phone's own token, given once: it goes to the Keychain.
    var token: String
    var me: Me
}

struct PersonDevice: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    var addedAt: String
    var lastSeenAt: String?
}

struct Person: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    var role: String
    var devices: [PersonDevice]
    var playlists: Int
    var favorites: Int
    /// Studies a day they may order (nil: the owner, or an older server).
    var studyLimit: Int?
    /// Works a day of "Restaurator Pro" (nil: the owner, or an older server).
    var proLimit: Int? = nil
    /// Photos a day painted by "Namaluj" (nil: the owner, or an older server).
    var paintLimit: Int? = nil

    var isOwner: Bool { role != "member" && role != "guest" }
    var isGuest: Bool { role == "guest" }
}

struct PendingInvite: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    var userId: String?
    /// "member" or "guest" (nil: an older server, a member).
    var role: String?
    var expiresAt: String
}

struct People: Codable, Hashable, Sendable {
    /// False without the server's own token: nobody can be invited.
    var people: Bool
    var users: [Person]
    var invites: [PendingInvite]
    var studyLimit: Int
}

struct InviteRequest: Encodable, Sendable {
    var name: String
    var userId: String?
    /// "member" or "guest" for a new person.
    var role: String = "member"
}

struct NewInvite: Decodable, Sendable {
    /// The one-time code, shown once (in the QR code and the link).
    var code: String
    var invite: PendingInvite
}

struct PersonRename: Encodable, Sendable {
    var name: String
}

struct PeopleSettings: Encodable, Sendable {
    var studyLimit: Int
}

/// Konfiguracja → Domownicy: a person made a member or a guest, the
/// studies a day they may order (server 1.145.271) and the works a day of
/// "Restaurator Pro" (Mateusz 2026-11-26).
struct PersonAccess: Encodable, Sendable {
    var role: String?
    var studyLimit: Int?
    var proLimit: Int? = nil
    /// Photos a day painted by "Namaluj" (Mateusz 2026-12-15).
    var paintLimit: Int? = nil
}

/// What an invitation's link carries: the code, where the server is and
/// who invites. `com.artrybka.frame://join?code=…&home=…&remote=…&from=…&frame=…`
struct Invitation: Hashable, Identifiable, Sendable {
    var code: String
    var home: String
    var remote: String
    var from: String
    var frame: String

    var id: String { code }

    static let scheme = "com.artrybka.frame"

    init(code: String, home: String, remote: String, from: String, frame: String) {
        self.code = code
        self.home = home
        self.remote = remote
        self.from = from
        self.frame = frame
    }

    init?(url: URL) {
        guard url.scheme == Self.scheme, url.host == "join",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else { return nil }
        func value(_ name: String) -> String { items.first { $0.name == name }?.value ?? "" }
        guard !value("code").isEmpty, !value("home").isEmpty || !value("remote").isEmpty else { return nil }
        self.init(code: value("code"), home: value("home"), remote: value("remote"), from: value("from"), frame: value("frame"))
    }

    var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = "join"
        components.queryItems = [
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "home", value: home),
            URLQueryItem(name: "remote", value: remote),
            URLQueryItem(name: "from", value: from),
            URLQueryItem(name: "frame", value: frame),
        ].filter { !($0.value ?? "").isEmpty }
        return components.url ?? URL(string: "\(Self.scheme)://join")!
    }
}

extension FrameBackend {
    // The demo: one person, the owner, and invitations that lead nowhere.
    // `-demoRole member|guest` (screenshots of what they see), with
    // `-demoLeft 0` what is left of their day of studies and "Restauracja".
    func me() async throws -> Me {
        let defaults = UserDefaults.standard
        guard let role = defaults.string(forKey: "demoRole"), role == "member" || role == "guest" else { return .owner }
        let left = defaults.object(forKey: "demoLeft") == nil ? (role == "guest" ? 1 : 3) : defaults.integer(forKey: "demoLeft")
        let name = role == "guest" ? "Ania" : "Paulina"
        return Me(id: role, name: name, role: role, deviceId: "demo", studiesLeft: left, people: true, proLeft: left, paintLeft: left)
    }
    func leave() async throws {}
    func people() async throws -> People {
        People(
            people: true,
            users: [Person(id: "owner", name: "Właściciel", role: "owner", devices: [], playlists: 6, favorites: 12, studyLimit: nil)],
            invites: [],
            studyLimit: 5
        )
    }
    func invite(_ request: InviteRequest) async throws -> NewInvite {
        let expires = ISO8601DateFormatter().string(from: .now.addingTimeInterval(1800))
        return NewInvite(
            code: "demo-\(UUID().uuidString.prefix(8))",
            invite: PendingInvite(id: "demo", name: request.name, userId: request.userId, role: request.role, expiresAt: expires)
        )
    }
    func cancelInvite(id: String) async throws -> People { try await people() }
    func removeDevice(id: String) async throws -> People { try await people() }
    func removePerson(id: String) async throws -> People { try await people() }
    func renamePerson(id: String, name: String) async throws -> People { try await people() }
    func savePeopleSettings(_ settings: PeopleSettings) async throws -> People { try await people() }
    func setAccess(id: String, _ access: PersonAccess) async throws -> People { try await people() }
}
