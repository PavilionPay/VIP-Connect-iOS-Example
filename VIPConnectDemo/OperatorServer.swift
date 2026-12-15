//
//  OperatorServer.swift
//
//  Created by Pavilion Payments
//

import Foundation
import CryptoKit

enum SessionCreationError: LocalizedError {
    case badToken(String)
    
    public var errorDescription: String? {
        switch self {
        case .badToken(let errorString): return errorString
        }
    }
}

struct BuildEnvironment: Codable {
    let Secret: String
    let Issuer: String
    let Environment: String
    
    static let shared: BuildEnvironment = {
        let path = Bundle.main.path(forResource: "BuildEnvironmentVariables", ofType: "plist")!
        let data = FileManager.default.contents(atPath: path)!
        return try! PropertyListDecoder().decode(BuildEnvironment.self, from: data)
    }()
}

/// Operator Server
///
/// This class is responsible for initializing a patron session and generating patron data.
///
/// - Note: You can provide the values above to generate a token locally, or provide a token from another source, such as an SDK backend here.
///
/// - Warning: Do not generate tokens locally in a production application. This can expose sensitive information and lead to security vulnerabilities. Always use a secure server-side process to generate tokens.
class OperatorServer {
    
    static let baseUrl = "https://\(BuildEnvironment.shared.Environment).api-gaming.paviliononline.io/sdk"
    
    /// Initializes a patron session for a given patron type and transaction type.
    ///
    /// - Parameters:
    ///   - patronType: `.existing` for a patron already enrolled in VIP Preferred, `.new` to enroll a new one.
    ///   - transactionType: The type of the transaction. This can be "deposit" or "withdraw".
    ///
    /// - Returns: The session id for the patron session.
    static func getPatronSession(patronType: PatronType, transactionType: String) async throws -> String {

        // Environment comes filled in as "cert"; Issuer and Secret are yours to fill in.
        if BuildEnvironment.shared.Issuer.isEmpty || BuildEnvironment.shared.Secret.isEmpty || BuildEnvironment.shared.Environment.isEmpty {
            throw SessionCreationError.badToken("Build Environment variables not set; please fill in Issuer and Secret with the values for your operator provided by Pavilion.")
        }

        let patronData = switch patronType {
        case .existing: OperatorServer.patronTransactionData(withAmount: "10.0", type: transactionType, productType: "0")
        case .new: OperatorServer.newPatronTransactionData(withAmount: "10.0", type: transactionType, productType: "0")
        }

        let url = URL(string: "\(baseUrl)/api/patronsession/\(patronType.rawValue)")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = patronData
        let token = TokenGenerator.generate()!
        request.addValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let res = response as? HTTPURLResponse, res.statusCode >= 400 {
            // Log the status and the API's error body (validation messages; no session or patron data) so a
            // failure can be told apart from a bad operator token.
            print("Create \(patronType.rawValue) patron session failed: HTTP \(res.statusCode) \(String(decoding: data, as: UTF8.self))")
            if res.statusCode == 401 || res.statusCode == 403 {
                throw SessionCreationError.badToken("Operator token invalid; please check Build Environment variables.")
            }
            throw SessionCreationError.badToken("Session could not be created (HTTP \(res.statusCode)); see the console for the API's response.")
        }
        
        let patron = try JSONDecoder().decode(PatronResponse.self, from: data)
        return patron.sessionId
    }
    
    /// The Universal Link that brings the patron back from their bank's app. Built from Config/App.xcconfig
    /// (through Info.plist); see "Returning from the patron's bank app" in README.md.
    static let bankReturnURL: String = {
        let host = Bundle.main.object(forInfoDictionaryKey: "VIPBankReturnHost") as? String ?? ""
        let path = Bundle.main.object(forInfoDictionaryKey: "VIPBankReturnPath") as? String ?? ""
        return "https://\(host)\(path)"
    }()

    /// The VIP Connect url to open in the `ASWebAuthenticationSession`.
    ///
    /// The bank-return link goes in both `finicityRedirectUrl` and `plaidRedirectUrl`: VIP Connect uses the one
    /// that matches your operator's provider.
    static func createPatronSessionUrl(transactionType: String, sessionId: String) -> URL {
        var components = URLComponents(string: baseUrl)!
        components.queryItems = [
            URLQueryItem(name: "mode", value: transactionType),
            URLQueryItem(name: "finicityRedirectUrl", value: bankReturnURL),
            URLQueryItem(name: "plaidRedirectUrl", value: bankReturnURL),
        ]
        components.fragment = sessionId
        return components.url!
    }
    
}


/// Example Patron Data
///
/// This extension provides methods for generating patron data.
extension OperatorServer {
    
    /// Generates data for an existing patron transaction.
    ///
    /// - Parameters:
    ///   - amount: The amount of the transaction.
    ///   - type: The type of the transaction.
    ///
    /// - Returns: A `Data` object containing the encoded patron data.
    static func patronTransactionData(withAmount amount: String, type: String, productType: String) -> Data {
        try! JSONEncoder().encode(
            ExistingUserSessionRequest(
                patronID: "cb7c887d-6687-4aa5-a664-31cf6c810df7",
                vipCardNumber: "7210806973",
                dateOfBirth: "04/15/1980",
                remainingDailyDeposit: 999.99,
                walletBalance: 1000,
                transactionID: String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(24)),
                transactionAmount: Double(amount)!,
                transactionType: type == "deposit" ? 0 : 1,
                returnURL: "closevip://done",
                productType: productType
            )
        )
    }

    /// Generates data for a new patron transaction: a patron VIP Preferred hasn't seen, who enrolls in this session.
    ///
    /// Every call makes a different patron: a fresh patron id and a generated test ID number, so each run
    /// enrolls from scratch (for example, to link a bank account for the first time).
    ///
    /// - Warning: These are made-up test values for a test environment. A real app sends the patron's own
    ///   details from your backend; never hardcode or log real ones.
    static func newPatronTransactionData(withAmount amount: String, type: String, productType: String) -> Data {
        try! JSONEncoder().encode(
            NewUserSessionRequest(
                patronID: UUID().uuidString.lowercased(),
                dateOfBirth: "07/03/1964",
                firstName: "Demo",
                middleInitial: "B",
                lastName: "App",
                email: "demo@example.com",
                mobilePhone: "8434811326",
                streetName: "100 B St",
                city: "Demo",
                state: "ME",
                zip: "12345",
                country: "USA",
                idType: "SS",
                idNumber: testIdNumber(),
                remainingDailyDeposit: 999.99,
                walletBalance: 1000,
                transactionID: String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(24)),
                transactionAmount: Double(amount)!,
                transactionType: type == "deposit" ? 0 : 1,
                returnURL: "closevip://done",
                productType: productType
            )
        )
    }

    /// A made-up 9-digit test ID number: "5555" followed by 5 random digits, new on every call.
    private static func testIdNumber() -> String {
        "5555" + String(format: "%05d", Int.random(in: 10000...99999))
    }
}

struct ExistingUserSessionRequest: Codable {
    var patronID: String
    var vipCardNumber: String
    var dateOfBirth: String
    var remainingDailyDeposit: Double
    var walletBalance: Double
    var transactionID: String
    var transactionAmount: Double
    var transactionType: Double
    var returnURL: String
    var productType: String
}

struct NewUserSessionRequest: Codable {
    var patronID: String
    var dateOfBirth: String
    var firstName: String
    var middleInitial: String
    var lastName: String
    var email: String
    var mobilePhone: String
    var streetName: String
    var city: String
    var state: String
    var zip: String
    var country: String
    var idType: String
    var idNumber: String
    var remainingDailyDeposit: Double
    var walletBalance: Double
    var transactionID: String
    var transactionAmount: Double
    var transactionType: Double
    var returnURL: String
    var productType: String
}

/// Whether the session is for a patron already enrolled in VIP Preferred or a new one.
/// The raw value is the last segment of the create-session path: `/api/patronsession/<rawValue>`.
enum PatronType: String {
    case existing
    case new
}

struct PatronResponse: Codable {
    let sessionId: String
}

/// Token Generator
///
/// This enum provides a method for generating a JWT token.
fileprivate enum TokenGenerator {
    struct Header: Encodable {
        let typ = "JWT"
        let alg = "HS256"
    }
    
    struct Payload: Encodable {
        var nbf: Int
        var exp: Int
        var iat: Int
        var iss = BuildEnvironment.shared.Issuer
        var aud = "vip-api-\(BuildEnvironment.shared.Environment)"
    }
    
    /// Generates a JWT token.
    ///
    /// - Returns: A JWT token, or `nil` if an error occurs.
    static func generate() -> String? {
        let now = Int(Date.now.timeIntervalSince1970)
        let payload = Payload(nbf: now - 300, exp: now + 1200, iat: now)
        
        let decoded = Data(base64Encoded: Data(BuildEnvironment.shared.Secret.utf8))!
        let privateKey = SymmetricKey(data: decoded)
        
        let headerJSONData = try! JSONEncoder().encode(Header())
        let headerBase64String = urlSafeBase64EncodedString(headerJSONData)
        
        let payloadJSONData = try! JSONEncoder().encode(payload)
        let payloadBase64String = urlSafeBase64EncodedString(payloadJSONData)
        
        let toSign = Data((headerBase64String + "." + payloadBase64String).utf8)
        
        let signature = HMAC<SHA256>.authenticationCode(for: toSign, using: privateKey)
        let signatureBase64String = urlSafeBase64EncodedString(Data(signature))
        
        let token = [headerBase64String, payloadBase64String, signatureBase64String].joined(separator: ".")
        
        print("")
        return token
    }
    
    static func urlSafeBase64EncodedString(_ data: Data) -> String {
        return  data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
