//
//  RealtimeKeyService.swift
//  Sonora
//
//  Created by Maxwell Man on 11/9/26.
//

// sends a POST to https://api.openai.com/v1/realtime/client_secrets
// includes the headers Authorization: Bearer (Secrets.openAIAPIKey) and Content-Type: application/json
// sends this body: {"session": {"type": "realtime", "model": "gpt-realtime-mini"}}
// decodes the JSON response and return its value field (a string starting with ek_)
// throws an error if the status code isn't 200

// When `serverURL` is set, the key comes from sonora-ai-server instead (the signed-in
// user's Firebase ID token proves who's asking), so release builds don't need
// OPENAI_API_KEY in Secrets.plist. The direct call below stays as the dev fallback.

import Foundation
import FirebaseAuth

struct RealtimeKeyService {
    /// sonora-ai-server's /api/realtime-key. Nil until it's deployed (see INFRA_TODO.md).
    static let serverURL: URL? = nil

    static func fetchEphemeralKey() async throws -> String {
        if let serverURL, let user = Auth.auth().currentUser {
            return try await fetchFromServer(serverURL, idToken: try await user.getIDToken())
        }

        // Building the Request
        let url = URL(string: "https://api.openai.com/v1/realtime/client_secrets")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        
        // Setting the Headers for the Request
        request.setValue("Bearer \(Secrets.openAIAPIKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        
        // JSON body for the Request
        let body: [String: Any] = [
            "session": [
                "type": "realtime",
                "model": "gpt-realtime-mini"
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        
        // Sending the request and checking status code
        let (data, response) = try await URLSession.shared.data(for: request)

        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        
        // Decoding the returned JSON and returning the ephemeral key
        struct ClientSecretResponse: Decodable {
            let value: String
        }

        let decoded = try JSONDecoder().decode(ClientSecretResponse.self, from: data)
        return decoded.value
    }

    private static func fetchFromServer(_ url: URL, idToken: String) async throws -> String {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }

        struct ServerResponse: Decodable {
            let value: String
        }
        return try JSONDecoder().decode(ServerResponse.self, from: data).value
    }
}

