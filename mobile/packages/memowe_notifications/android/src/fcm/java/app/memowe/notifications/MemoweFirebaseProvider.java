package app.memowe.notifications;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Context;
import android.content.SharedPreferences;
import android.database.Cursor;
import android.net.Uri;
import com.google.firebase.FirebaseApp;
import com.google.firebase.FirebaseOptions;

/** Recreates the public SDK setup in a cold process only after the owner enabled notifications. */
public final class MemoweFirebaseProvider extends ContentProvider {
    static final String PREFS = "memowe_push_configuration";

    static void restore(Context app) {
        if (!FirebaseApp.getApps(app).isEmpty()) return;
        SharedPreferences prefs = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        String appId = prefs.getString("fcmAppId", "");
        if (appId.isEmpty()) return;
        FirebaseOptions options = new FirebaseOptions.Builder().setApplicationId(appId)
            .setApiKey(prefs.getString("fcmApiKey", "")).setProjectId(prefs.getString("fcmProjectId", ""))
            .setGcmSenderId(prefs.getString("fcmSenderId", "")).build();
        FirebaseApp.initializeApp(app, options);
    }

    @Override public boolean onCreate() {
        Context context = getContext();
        if (context != null) restore(context);
        return true;
    }
    @Override public Cursor query(Uri uri, String[] projection, String selection, String[] args, String sort) { return null; }
    @Override public String getType(Uri uri) { return null; }
    @Override public Uri insert(Uri uri, ContentValues values) { return null; }
    @Override public int delete(Uri uri, String selection, String[] args) { return 0; }
    @Override public int update(Uri uri, ContentValues values, String selection, String[] args) { return 0; }
}
