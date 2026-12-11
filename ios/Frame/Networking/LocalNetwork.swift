import Foundation
import Network

/// iOS asks once whether an app may reach devices on the home network
/// ("Sieć lokalna"). The first request to the home server shows that
/// question and fails at once; after a "no" every such request fails the
/// same way until the switch in Ustawienia → Frame is turned on. A phone
/// that joins with an invitation meets it on "Dołącz" (Paulina 2026-12-11:
/// "Serwer nie odpowiada" in the home Wi-Fi).
enum LocalNetwork {
    /// One short request to `base`, only to have iOS ask the question
    /// before it matters (the invitation's screen opens).
    static func ask(_ base: URL) async {
        _ = try? await URLSession.shared.data(for: request(base, timeout: 3))
    }

    /// Whether a request to `base` is refused because this app may not use
    /// the local network (or the question is still waiting for an answer).
    static func denied(_ base: URL) async -> Bool {
        do {
            _ = try await URLSession.shared.data(for: request(base, timeout: 3))
            return false
        } catch {
            return denied(by: error)
        }
    }

    /// Whether `error` says the local network is closed to this app.
    static func denied(by error: Error) -> Bool {
        let info = (error as NSError).userInfo
        guard let path = info["_NSURLErrorNWPathKey"] as? NWPath else { return false }
        return path.unsatisfiedReason == .localNetworkDenied
    }

    private static func request(_ base: URL, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: base.appending(path: "api/health"))
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return request
    }
}
