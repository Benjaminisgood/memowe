package app.memowe.notifications;

import android.content.Context;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

final class DeviceMessaging {
    static boolean available(MethodCall call) { return false; }
    static void enable(Context app, MethodCall call, MethodChannel.Result result) {
        result.error("unconfigured", "这个安装包尚未启用 FCM", null);
    }
    static void revoke(Context app, MethodChannel.Result result) { result.success(null); }
}
