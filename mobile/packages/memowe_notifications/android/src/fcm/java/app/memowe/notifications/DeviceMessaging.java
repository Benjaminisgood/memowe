package app.memowe.notifications;

import android.content.Context;
import com.google.firebase.FirebaseApp;
import android.content.SharedPreferences;
import com.google.firebase.messaging.FirebaseMessaging;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.util.HashMap;
import java.util.Map;

final class DeviceMessaging {
    static boolean available(MethodCall call) {
        for (String key : new String[]{"fcmAppId", "fcmSenderId", "fcmApiKey", "fcmProjectId"}) {
            Object value = call.argument(key);
            if (!(value instanceof String) || ((String)value).isEmpty()) return false;
        }
        return true;
    }
    static void enable(Context app, MethodCall call, MethodChannel.Result result) {
        try {
            SharedPreferences.Editor options = app.getSharedPreferences(MemoweFirebaseProvider.PREFS, Context.MODE_PRIVATE).edit();
            for (String key : new String[]{"fcmAppId", "fcmSenderId", "fcmApiKey", "fcmProjectId"}) {
                options.putString(key, call.<String>argument(key));
            }
            options.apply();
            MemoweFirebaseProvider.restore(app);
            FirebaseMessaging messaging = FirebaseMessaging.getInstance();
            messaging.setAutoInitEnabled(true);
            messaging.getToken().addOnCompleteListener(task -> {
                if (!task.isSuccessful()) {
                    result.error("registration", "未取得 FCM 设备令牌，请检查 Google Play 服务和网络", null);
                    return;
                }
                Map<String, String> data = new HashMap<>();
                data.put("platform", "android"); data.put("provider", "fcm"); data.put("token", task.getResult());
                result.success(data);
            });
        } catch (RuntimeException unavailable) {
            result.error("unavailable", "Firebase 配置或设备服务不可用", null);
        }
    }
    static void revoke(Context app, MethodChannel.Result result) {
        app.getSharedPreferences(MemoweFirebaseProvider.PREFS, Context.MODE_PRIVATE).edit().clear().apply();
        if (FirebaseApp.getApps(app).isEmpty()) { result.success(null); return; }
        FirebaseMessaging messaging = FirebaseMessaging.getInstance();
        messaging.setAutoInitEnabled(false);
        messaging.deleteToken().addOnCompleteListener(task -> {
            if (task.isSuccessful()) result.success(null);
            else result.error("unregister", "暂时无法注销设备令牌", null);
        });
    }
}
