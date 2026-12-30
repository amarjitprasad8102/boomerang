import CryptoKit
import Foundation

/// Redeems the short-lived code created by the signed-in portal. The website session and
/// OpenAI API key never travel through this URL. Only the verified portal user ID is saved.
enum AccountLink {
    private static let accountKey = "linkedPortalAccountID"

    static var linkedAccountID: String? {
        UserDefaults.standard.string(forKey: accountKey)
    }

    static func unlink() {
        UserDefaults.standard.removeObject(forKey: accountKey)
    }

    static func redeem(_ url: URL) async throws -> String {
        guard url.scheme == "boomerang", url.host == "auth", url.path == "/callback",
              let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "code" })?.value,
              code.count == 64,
              let backendURL = Bundle.main.object(forInfoDictionaryKey: "AmplifyBackendURL") as? String,
              let publishableKey = Bundle.main.object(forInfoDictionaryKey: "AmplifyPublishableKey") as? String,
              !backendURL.isEmpty, !publishableKey.isEmpty,
              let endpoint = URL(string: backendURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/rest/rpc/redeem_app_handoff")
        else { throw LinkError.configuration }

        let digest = SHA256.hash(data: Data(code.utf8)).map { String(format: "%02x", $0) }.joined()
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue(publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["p_code_hash": digest])

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let result = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let userID = result.first?["user_id"] as? String, !userID.isEmpty
        else { throw LinkError.expired }

        UserDefaults.standard.set(userID, forKey: accountKey)
        return userID
    }

    enum LinkError: LocalizedError {
        case configuration
        case expired

        var errorDescription: String? {
            switch self {
            case .configuration: "Boomerang account linking is not configured for this build."
            case .expired: "That sign-in link expired or was already used. Start a fresh link from the Boomerang website."
            }
        }
    }
}
