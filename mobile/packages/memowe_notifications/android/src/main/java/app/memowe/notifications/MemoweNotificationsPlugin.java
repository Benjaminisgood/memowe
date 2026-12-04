package app.memowe.notifications;

import android.app.Activity;
import android.app.NotificationManager;
import android.content.Context;
import android.content.pm.PackageManager;
import android.os.Build;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.PluginRegistry;

public final class MemoweNotificationsPlugin implements FlutterPlugin, ActivityAware,
        MethodChannel.MethodCallHandler, PluginRegistry.RequestPermissionsResultListener {
    private static final int REQUEST_ID = 5914;
    private ActivityPluginBinding binding;
    private MethodChannel channel;
    private Context app;
    private MethodCall pendingCall;
    private MethodChannel.Result pending;

    @Override public void onAttachedToEngine(FlutterPluginBinding engine) {
        app = engine.getApplicationContext();
        channel = new MethodChannel(engine.getBinaryMessenger(), "app.memowe/notifications");
        channel.setMethodCallHandler(this);
    }
    @Override public void onDetachedFromEngine(FlutterPluginBinding engine) {
        cancel();
        channel.setMethodCallHandler(null);
    }
    @Override public void onAttachedToActivity(ActivityPluginBinding next) {
        binding = next;
        binding.addRequestPermissionsResultListener(this);
    }
    @Override public void onDetachedFromActivityForConfigChanges() {
        detach();
    }
    @Override public void onReattachedToActivityForConfigChanges(ActivityPluginBinding next) {
        onAttachedToActivity(next);
    }
    @Override public void onDetachedFromActivity() { detach(); cancel(); }
    private void detach() {
        if (binding != null) binding.removeRequestPermissionsResultListener(this);
        binding = null;
    }
    private void cancel() {
        if (pending != null) pending.error("cancelled", "设备注册已取消", null);
        pending = null;
        pendingCall = null;
    }
    @Override public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        if ("revoke".equals(call.method)) {
            cancel();
            DeviceMessaging.revoke(app, result);
            return;
        }
        if ("clearAnniversaries".equals(call.method)) {
            AnniversaryAlarm.clear(app);
            result.success(null);
            return;
        }
        boolean local = "scheduleAnniversaries".equals(call.method);
        if (!local && !"enable".equals(call.method)) { result.notImplemented(); return; }
        if (!local && !DeviceMessaging.available(call)) {
            result.error("unconfigured", "这个安装包尚未配置 Android 系统推送", null);
            return;
        }
        if (binding == null || pending != null) {
            result.error("unavailable", "请回到应用并稍后重试", null);
            return;
        }
        Activity activity = binding.getActivity();
        if (Build.VERSION.SDK_INT >= 33 && activity.checkSelfPermission("android.permission.POST_NOTIFICATIONS")
                != PackageManager.PERMISSION_GRANTED) {
            if (Boolean.FALSE.equals(call.argument("requestPermission"))) {
                result.error("permission", "系统通知权限未开启", null);
                return;
            }
            pending = result;
            pendingCall = call;
            activity.requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"}, REQUEST_ID);
            return;
        }
        if (!app.getSystemService(NotificationManager.class).areNotificationsEnabled()) {
            result.error("permission", "请在系统设置中允许通知", null);
            return;
        }
        register(call, result);
    }
    private void register(MethodCall call, MethodChannel.Result result) {
        if ("scheduleAnniversaries".equals(call.method)) {
            java.util.List<?> entries = call.argument("anniversaries");
            if (entries == null) { result.error("invalid", "缺少纪念日列表", null); return; }
            try {
                AnniversaryAlarm.save(app, entries);
                result.success(null);
            } catch (org.json.JSONException invalid) {
                result.error("invalid", "纪念日格式错误", null);
            }
            return;
        }
        DeviceMessaging.enable(app, call, result);
    }
    @Override public boolean onRequestPermissionsResult(int id, String[] permissions, int[] grants) {
        if (id != REQUEST_ID || pending == null) return false;
        MethodChannel.Result result = pending;
        MethodCall call = pendingCall;
        pending = null;
        pendingCall = null;
        if (grants.length == 0 || grants[0] != PackageManager.PERMISSION_GRANTED)
            result.error("permission", "系统未允许通知", null);
        else register(call, result);
        return true;
    }
}
