import Flutter
import NetworkExtension
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {

    private static let channelName = "com.guardapp.family_screen_guard/vpn"
    private static let appGroupId  = "group.com.guardapp.familyScreenGuard"
    private static let blocklistKey = "dns_blocklist"
    private static let extensionBundleId = "com.guardapp.familyScreenGuard.dns-proxy"

    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        GeneratedPluginRegistrant.register(with: self)
        setupVpnChannel()
        return super.application(application, didFinishLaunchingWithOptions: launchOptions)
    }

    // MARK: - Method channel

    private func setupVpnChannel() {
        guard let controller = window?.rootViewController as? FlutterViewController else { return }

        let channel = FlutterMethodChannel(
            name: Self.channelName,
            binaryMessenger: controller.binaryMessenger
        )

        channel.setMethodCallHandler { [weak self] call, result in
            guard let self else { return }
            switch call.method {

            case "startVpn":
                guard let args = call.arguments as? [String: Any],
                      let domains = args["blocklist"] as? [String] else {
                    result(FlutterError(code: "INVALID_ARGS", message: nil, details: nil))
                    return
                }
                self.saveBlocklist(domains)
                self.startProxy(result: result)

            case "stopVpn":
                self.stopProxy(result: result)

            case "updateBlocklist":
                guard let args = call.arguments as? [String: Any],
                      let domains = args["blocklist"] as? [String] else {
                    result(FlutterError(code: "INVALID_ARGS", message: nil, details: nil))
                    return
                }
                self.saveBlocklist(domains)
                // 익스텐션에 즉시 알림 — UserDefaults + Darwin notification
                CFNotificationCenterPostNotification(
                    CFNotificationCenterGetDarwinNotifyCenter(),
                    CFNotificationName("com.guardapp.blocklistChanged" as CFString),
                    nil, nil, true
                )
                result(nil)

            case "isRunning":
                self.isProxyRunning(result: result)

            default:
                result(FlutterMethodNotImplemented)
            }
        }
    }

    // MARK: - Blocklist (App Group UserDefaults)

    private func saveBlocklist(_ domains: [String]) {
        UserDefaults(suiteName: Self.appGroupId)?
            .set(domains, forKey: Self.blocklistKey)
    }

    // MARK: - NEDNSProxyManager helpers

    private func startProxy(result: @escaping FlutterResult) {
        NEDNSProxyManager.shared().loadFromPreferences { [weak self] error in
            guard let self else { return }
            if let error {
                result(FlutterError(code: "LOAD_FAILED",
                                    message: error.localizedDescription, details: nil))
                return
            }

            let proto = NEDNSProxyProviderProtocol()
            proto.providerBundleIdentifier = Self.extensionBundleId
            proto.serverAddress = "Family Screen Guard"

            let mgr = NEDNSProxyManager.shared()
            mgr.providerProtocol = proto
            mgr.localizedDescription = "Family Screen Guard"
            mgr.isEnabled = true

            mgr.saveToPreferences { error in
                if let error {
                    result(FlutterError(code: "SAVE_FAILED",
                                        message: error.localizedDescription, details: nil))
                    return
                }
                // Reload to verify the proxy actually started
                NEDNSProxyManager.shared().loadFromPreferences { error in
                    result(error == nil ? true :
                        FlutterError(code: "START_FAILED",
                                     message: error?.localizedDescription, details: nil))
                }
            }
        }
    }

    private func stopProxy(result: @escaping FlutterResult) {
        NEDNSProxyManager.shared().loadFromPreferences { error in
            if let error {
                result(FlutterError(code: "LOAD_FAILED",
                                    message: error.localizedDescription, details: nil))
                return
            }
            NEDNSProxyManager.shared().isEnabled = false
            NEDNSProxyManager.shared().saveToPreferences { error in
                result(error == nil ? nil :
                    FlutterError(code: "STOP_FAILED",
                                 message: error?.localizedDescription, details: nil))
            }
        }
    }

    private func isProxyRunning(result: @escaping FlutterResult) {
        NEDNSProxyManager.shared().loadFromPreferences { _ in
            let mgr = NEDNSProxyManager.shared()
            let running = mgr.isEnabled
                && mgr.connection.status == .connected
            result(running)
        }
    }
}
