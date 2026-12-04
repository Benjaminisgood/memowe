import Flutter
import UIKit
import UserNotifications

public final class MemoweNotificationsPlugin: NSObject, FlutterPlugin {
    private let local = LocalAnniversaries()
    private var pending: FlutterResult?
    private var requestID: UUID?

    public static func register(with registrar: FlutterPluginRegistrar) {
        let plugin = MemoweNotificationsPlugin()
        let channel = FlutterMethodChannel(name: "app.memowe/notifications", binaryMessenger: registrar.messenger())
        registrar.addMethodCallDelegate(plugin, channel: channel)
        registrar.addApplicationDelegate(plugin)
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "scheduleAnniversaries", "clearAnniversaries":
            local.handle(call, result: result)
        case "revoke":
            UIApplication.shared.unregisterForRemoteNotifications()
            finish(FlutterError(code: "cancelled", message: "系统通知注册已取消", details: nil))
            result(nil)
        case "enable":
            guard pending == nil else {
                result(FlutterError(code: "busy", message: "正在申请通知权限", details: nil))
                return
            }
            let id = UUID()
            requestID = id
            pending = result
            let accept: (Bool, Error?) -> Void = { allowed, error in
                DispatchQueue.main.async {
                    guard self.requestID == id else { return }
                    if error != nil || !allowed {
                        self.finish(FlutterError(code: "permission", message: "系统未允许通知，可在设置中更改", details: nil))
                        return
                    }
                    UIApplication.shared.registerForRemoteNotifications()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 25) {
                        if self.requestID == id {
                            self.finish(FlutterError(code: "timeout", message: "暂时未取得 APNs 设备令牌", details: nil))
                        }
                    }
                }
            }
            let center = UNUserNotificationCenter.current()
            if (call.arguments as? [String: Any])?["requestPermission"] as? Bool == false {
                center.getNotificationSettings { settings in
                    accept(settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional, nil)
                }
            } else {
                center.requestAuthorization(options: [.alert, .badge, .sound], completionHandler: accept)
            }
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    public func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        let text = token.map { String(format: "%02x", $0) }.joined()
        finish(["platform": "ios", "provider": "apns", "token": text])
    }

    public func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        finish(FlutterError(code: "registration", message: error.localizedDescription, details: nil))
    }

    private func finish(_ answer: Any?) {
        let callback = pending
        pending = nil
        requestID = nil
        callback?(answer)
    }
}
