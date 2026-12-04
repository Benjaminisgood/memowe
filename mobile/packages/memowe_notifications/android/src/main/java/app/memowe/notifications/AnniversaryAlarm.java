package app.memowe.notifications;

import android.app.AlarmManager;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Build;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.util.List;
import java.util.Map;
import java.util.TimeZone;

public final class AnniversaryAlarm extends BroadcastReceiver {
    private static final String PREFS = "memowe_local_anniversaries";
    private static final String FIRE = "app.memowe.notifications.ANNIVERSARY";
    private static final String CHANNEL = "memowe_anniversaries";
    private static final int ALARM = 5915;

    static void save(Context app, List<?> entries) throws JSONException {
        JSONArray dates = new JSONArray();
        for (Object raw : entries) {
            if (!(raw instanceof Map)) continue;
            Map<?, ?> entry = (Map<?, ?>)raw;
            Object date = entry.get("date"), yearly = entry.get("annual");
            if (date instanceof String && yearly instanceof Boolean) {
                dates.put(new JSONObject().put("date", date).put("annual", yearly));
            }
        }
        // No titles, member ids or login credentials are needed to schedule the next local alarm.
        app.getSharedPreferences(PREFS, 0).edit().putString("dates", dates.toString()).apply();
        schedule(app, System.currentTimeMillis());
    }

    static void clear(Context app) {
        app.getSharedPreferences(PREFS, 0).edit().clear().apply();
        app.getSystemService(AlarmManager.class).cancel(intent(app, 0));
        app.getSystemService(NotificationManager.class).cancel(ALARM);
    }

    private static PendingIntent intent(Context app, long time) {
        Intent event = new Intent(app, AnniversaryAlarm.class).setAction(FIRE).putExtra("at", time);
        return PendingIntent.getBroadcast(app, ALARM, event, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
    }

    private static void schedule(Context app, long now) {
        SharedPreferences prefs = app.getSharedPreferences(PREFS, 0);
        AlarmManager alarms = app.getSystemService(AlarmManager.class);
        long first = Long.MAX_VALUE;
        try {
            JSONArray dates = new JSONArray(prefs.getString("dates", "[]"));
            for (int i = 0; i < dates.length(); i++) {
                JSONObject row = dates.getJSONObject(i);
                long next = AnniversaryDate.next(row.getString("date"), row.getBoolean("annual"), now, TimeZone.getDefault());
                if (next > now && next < first) first = next;
            }
        } catch (JSONException badCache) {
            clear(app);
            return;
        }
        alarms.cancel(intent(app, 0));
        if (first == Long.MAX_VALUE) {
            prefs.edit().remove("next").apply();
        } else {
            prefs.edit().putLong("next", first).apply();
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, first, intent(app, first));
        }
    }

    @Override public void onReceive(Context context, Intent event) {
        Context app = context.getApplicationContext();
        SharedPreferences prefs = app.getSharedPreferences(PREFS, 0);
        if (!prefs.contains("dates")) return;
        long now = System.currentTimeMillis();
        if (FIRE.equals(event.getAction())) {
            long expected = prefs.getLong("next", -1);
            if (expected <= 0 || expected != event.getLongExtra("at", 0)) return;
            if (now >= expected && now - expected < 20 * 60 * 60 * 1000L) notifyUser(app);
            now = Math.max(now, expected);
        }
        schedule(app, now);
    }

    private static void notifyUser(Context app) {
        NotificationManager manager = app.getSystemService(NotificationManager.class);
        if (!manager.areNotificationsEnabled()) return;
        Notification.Builder note;
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(new NotificationChannel(CHANNEL, "纪念日", NotificationManager.IMPORTANCE_DEFAULT));
            note = new Notification.Builder(app, CHANNEL);
        } else {
            note = new Notification.Builder(app);
        }
        Intent open = app.getPackageManager().getLaunchIntentForPackage(app.getPackageName());
        if (open != null) note.setContentIntent(PendingIntent.getActivity(app, ALARM, open, PendingIntent.FLAG_IMMUTABLE));
        note.setContentTitle("Memowe").setContentText("今天有你们的纪念日").setAutoCancel(true)
            .setSmallIcon(app.getApplicationInfo().icon).setVisibility(Notification.VISIBILITY_PRIVATE);
        try { manager.notify(ALARM, note.build()); }
        catch (SecurityException denied) { /* The owner can revoke notification permission between checks. */ }
    }
}
