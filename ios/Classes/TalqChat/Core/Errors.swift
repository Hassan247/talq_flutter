import Foundation

/// Something that went wrong, in words that can be shown to a customer.
public struct TalqError: Error, Equatable, LocalizedError {
    public enum Code: String {
        case network = "NETWORK"
        case identityRequired = "IDENTITY_REQUIRED"
        case invalidIdentity = "INVALID_IDENTITY"
        case invalidApiKey = "INVALID_API_KEY"
        case sessionExpired = "SESSION_EXPIRED"
        case uploadFailed = "UPLOAD_FAILED"
        case fileTooLarge = "FILE_TOO_LARGE"
        case unsupportedFile = "UNSUPPORTED_FILE"
        case unknown = "UNKNOWN"
    }

    public let code: Code
    public var message: String {
        switch code {
        case .network: return "No connection. Check your internet and try again."
        case .identityRequired: return "Please sign in to chat with us."
        case .invalidIdentity: return "We could not confirm your account. Please sign in again."
        case .invalidApiKey: return "Chat is not set up correctly in this app."
        case .sessionExpired: return "Your chat session expired. Please try again."
        case .uploadFailed: return "The file could not be sent."
        case .fileTooLarge: return "This file is too large. Please choose a smaller one."
        case .unsupportedFile: return "This file type is not supported."
        case .unknown: return "Something went wrong. Please try again."
        }
    }

    public var errorDescription: String? { message }

    /// What was asked never got off this phone, so asking again cannot do it twice.
    let neverLeft: Bool

    init(_ code: Code, neverLeft: Bool = false) { self.code = code; self.neverLeft = neverLeft }

    /// Reads what the server said.
    init(server text: String) {
        neverLeft = false
        let said = text.lowercased()
        func has(_ words: String...) -> Bool { words.contains { said.contains($0) } }
        if has("signed identity token is required") {
            code = .identityRequired
        } else if has("invalid identity token", "visitor identity is not set up") {
            code = .invalidIdentity
        } else if has("invalid workspace context") {
            code = .invalidApiKey
        } else if has("api key", "revoked") {
            code = has("visitor token") ? .sessionExpired : .invalidApiKey
        } else if has("not authenticated", "unauthorized", "unauthenticated", "token expired", "invalid token", "session") {
            code = .sessionExpired
        } else if has("too large", "payload", "exceeds") {
            code = .fileTooLarge
        } else if has("unsupported", "file type") {
            code = .unsupportedFile
        } else {
            code = .unknown
        }
    }

    init(_ error: Error, otherwise: Code = .unknown) {
        if let known = error as? TalqError {
            self = known.code == .unknown ? TalqError(otherwise) : known
        } else {
            code = error is URLError ? .network : otherwise
            // a line that broke or took too long may still have carried it over
            let noLine: Set<URLError.Code> = [.notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff]
            neverLeft = (error as? URLError).map { noLine.contains($0.code) } ?? false
        }
    }

    /// Trying again later can help.
    var isPassing: Bool { code == .network }
}
