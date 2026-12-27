import Flutter
import UIKit

/// Lets the Dart side open and steer the chat, which is all in `TalqChat`.
public final class TalqFlutterPlugin: NSObject, FlutterPlugin {
    private let channel: FlutterMethodChannel

    private init(channel: FlutterMethodChannel) { self.channel = channel }

    /// Asks the app for a token its server signed.
    @MainActor
    private func identityToken() async throws -> String? {
        try await withCheckedThrowingContinuation { next in
            channel.invokeMethod("identityToken", arguments: nil) { answer in
                if answer is FlutterError || (answer as? NSObject) === FlutterMethodNotImplemented {
                    next.resume(throwing: TalqError(.network))
                } else {
                    next.resume(returning: answer as? String)
                }
            }
        }
    }

    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: "app.usetalq/talq", binaryMessenger: registrar.messenger())
        let plugin = TalqFlutterPlugin(channel: channel)
        registrar.addMethodCallDelegate(plugin, channel: channel)
        MainActor.assumeIsolated {
            Talq.shared.onUnreadChange = { [weak channel] in channel?.invokeMethod("unread", arguments: $0) }
            Talq.shared.onBrandColorChange = { [weak channel] in channel?.invokeMethod("brandColor", arguments: $0) }
            Talq.shared.onClose = { [weak channel] in channel?.invokeMethod("closed", arguments: nil) }
            Talq.shared.onError = { [weak channel] in channel?.invokeMethod("error", arguments: ["code": $0.code.rawValue, "message": $0.message]) }
        }
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let values = call.arguments as? [String: Any] ?? [:]
        func text(_ key: String) -> String? { (values[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        // Flutter calls plugins on the main thread
        MainActor.assumeIsolated {
            let talq = Talq.shared
            switch call.method {
            case "configure":
                guard let apiKey = text("apiKey") else {
                    return result(FlutterError(code: "INVALID_API_KEY", message: "The API key is missing.", details: nil))
                }
                talq.showsBanners = values["banners"] as? Bool ?? true
                let asks = values["asksForIdentity"] as? Bool == true
                talq.configure(
                    apiKey: apiKey, server: text("server").flatMap(URL.init) ?? Talq.defaultServer,
                    identityToken: asks ? { [weak self] in try await self?.identityToken() } : nil
                )
                result(talq.unreadCount)
            case "identify":
                talq.identify(
                    email: text("email"), firstName: text("firstName"), lastName: text("lastName"),
                    metadata: values["metadata"] as? [String: String], pushToken: text("pushToken")
                )
                result(nil)
            case "open":
                switch text("appearance") {
                case "light": talq.appearance = .light
                case "dark": talq.appearance = .dark
                default: talq.appearance = .unspecified
                }
                talq.open(roomId: text("roomId")) { result($0) }
            case "screen":
                if let name = text("name") { talq.screen(name) }
                result(nil)
            case "close":
                talq.close()
                result(nil)
            case "refresh":
                Task { await talq.refresh(); result(nil) }
            case "reset":
                talq.reset()
                result(nil)
            default:
                result(FlutterMethodNotImplemented)
            }
        }
    }
}
