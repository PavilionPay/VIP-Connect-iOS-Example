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

/// Your operator's settings: `VIP_ENVIRONMENT`, `VIP_ISSUER` and `VIP_SECRET` from Config/App.xcconfig and your own
/// Config/Local.xcconfig, passed in through Info.plist. Config/Local.xcconfig is ignored by git, so your values are never committed.
struct BuildEnvironment {
    let Secret: String
    let Issuer: String
    let Environment: String

    static let shared: BuildEnvironment = {
        func value(_ key: String) -> String {
            (Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "").trimmingCharacters(in: .whitespaces)
        }
        return BuildEnvironment(Secret: value("VIPSecret"), Issuer: value("VIPIssuer"), Environment: value("VIPEnvironment"))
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
    ///   - testSSN: For `.existing` only: a test SSN that Pavilion gave you for a patron already enrolled in the
    ///     test environment. The patron is found with an account lookup. Empty uses the built-in test patron.
    ///
    /// - Returns: The session id for the patron session.
    static func getPatronSession(patronType: PatronType, transactionType: String, testSSN: String = "") async throws -> String {

        // VIP_ENVIRONMENT comes set to "cert"; VIP_ISSUER and VIP_SECRET are yours to set in Config/Local.xcconfig.
        if BuildEnvironment.shared.Issuer.isEmpty || BuildEnvironment.shared.Secret.isEmpty || BuildEnvironment.shared.Environment.isEmpty {
            throw SessionCreationError.badToken("Build Environment variables not set; please set VIP_ISSUER and VIP_SECRET in Config/Local.xcconfig with the values for your operator provided by Pavilion.")
        }
        if Data(base64Encoded: BuildEnvironment.shared.Secret) == nil {
            throw SessionCreationError.badToken("VIP_SECRET is not a valid Base64 string. If it contains \"//\", write each one as \"/$()/\" in Config/Local.xcconfig.")
        }

        let patronData: Data
        switch patronType {
        case .existing:
            let patron = testSSN.isEmpty ? ExistingPatron.builtIn : try await lookUpPatron(ssn: testSSN)
            patronData = OperatorServer.patronTransactionData(for: patron, withAmount: "10.0", type: transactionType, productType: "0")
        case .new:
            patronData = OperatorServer.newPatronTransactionData(withAmount: "10.0", type: transactionType, productType: "0")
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

    /// Finds an enrolled patron by SSN with an account lookup, and returns what `patronsession/existing` needs.
    ///
    /// - Warning: The SSN is sent only in this request's body. It is never logged or stored, and nor is the lookup
    ///   response, which holds the patron's details. In a real app the lookup runs on your backend.
    static func lookUpPatron(ssn: String) async throws -> ExistingPatron {
        let digits = ssn.filter(\.isNumber)
        guard digits.count == 9 else {
            throw SessionCreationError.badToken("Enter the 9-digit test SSN, or leave it empty to use the built-in test patron.")
        }

        var request = URLRequest(url: URL(string: "\(baseUrl)/api/patronsession/accountlookup")!)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(AccountLookupRequest(idType: "SS", idNumber: digits, productType: "0"))
        request.addValue("Bearer \(TokenGenerator.generate()!)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let res = response as? HTTPURLResponse, res.statusCode >= 400 {
            print("Account lookup failed: HTTP \(res.statusCode)")
            switch res.statusCode {
            case 404: throw SessionCreationError.badToken("No enrolled patron was found for that test SSN in this environment.")
            case 401, 403: throw SessionCreationError.badToken("Operator token invalid; please check Build Environment variables.")
            default: throw SessionCreationError.badToken("Account lookup failed (HTTP \(res.statusCode)).")
            }
        }

        let account = try JSONDecoder().decode(AccountLookupResponse.self, from: data)
        // The lookup returns the date of birth as MMddyyyy; patronsession/existing needs a date such as MM/dd/yyyy.
        let dob = account.dateOfBirth.filter(\.isNumber)
        guard dob.count == 8 else {
            throw SessionCreationError.badToken("The account lookup returned a date of birth in an unexpected format.")
        }
        let dateOfBirth = "\(dob.prefix(2))/\(dob.dropFirst(2).prefix(2))/\(dob.suffix(4))"
        // patronID is your own id for the player. The sample makes a stable one from the VIP card number.
        return ExistingPatron(patronID: "demo-\(account.vipCardNumber)", vipCardNumber: account.vipCardNumber, dateOfBirth: dateOfBirth)
    }

    /// Where VIP Connect goes when the session ends. Sent as `returnURL` when the session is created; the app
    /// watches for it to close VIP Connect. Use a scheme unique to your app.
    static let returnURL = "closevip://done"

    /// The Universal Link that brings the patron back from their bank's app. Built from Config/App.xcconfig
    /// (through Info.plist); see "Returning from the patron's bank app" in README.md.
    static let bankReturnURL: String = {
        let host = Bundle.main.object(forInfoDictionaryKey: "VIPBankReturnHost") as? String ?? ""
        let path = Bundle.main.object(forInfoDictionaryKey: "VIPBankReturnPath") as? String ?? ""
        return "https://\(host)\(path)"
    }()

    /// The VIP Connect url to open.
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
    ///   - patron: The enrolled patron: the built-in test patron, or one found by `lookUpPatron(ssn:)`.
    ///   - amount: The amount of the transaction.
    ///   - type: The type of the transaction.
    ///
    /// - Returns: A `Data` object containing the encoded patron data.
    static func patronTransactionData(for patron: ExistingPatron, withAmount amount: String, type: String, productType: String) -> Data {
        try! JSONEncoder().encode(
            ExistingUserSessionRequest(
                patronID: patron.patronID,
                vipCardNumber: patron.vipCardNumber,
                dateOfBirth: patron.dateOfBirth,
                remainingDailyDeposit: 999.99,
                walletBalance: 1000,
                transactionID: String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(24)),
                transactionAmount: Double(amount)!,
                transactionType: type == "deposit" ? 0 : 1,
                returnURL: returnURL,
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
                returnURL: returnURL,
                productType: productType
            )
        )
    }

    /// A made-up 9-digit test ID number: "5555" followed by 5 random digits, new on every call.
    private static func testIdNumber() -> String {
        "5555" + String(format: "%05d", Int.random(in: 10000...99999))
    }
}

/// What `patronsession/existing` needs to identify an enrolled patron.
struct ExistingPatron {
    let patronID: String
    let vipCardNumber: String
    let dateOfBirth: String

    /// The built-in test patron, used when no test SSN is entered.
    static let builtIn = ExistingPatron(patronID: "cb7c887d-6687-4aa5-a664-31cf6c810df7", vipCardNumber: "7210806973", dateOfBirth: "04/15/1980")
}

struct AccountLookupRequest: Codable {
    var idType: String
    var idNumber: String
    var productType: String
}

/// The two fields the sample uses from the account lookup response; the rest is ignored.
struct AccountLookupResponse: Codable {
    let vipCardNumber: String
    let dateOfBirth: String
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
        return token
    }
    
    static func urlSafeBase64EncodedString(_ data: Data) -> String {
        return  data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
