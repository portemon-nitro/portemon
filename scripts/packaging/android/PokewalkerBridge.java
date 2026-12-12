package org.love2d.android;

import android.Manifest;
import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.IntentSender;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.content.pm.ShortcutInfo;
import android.content.pm.ShortcutManager;
import android.graphics.drawable.Icon;
import android.os.Build;

import androidx.annotation.Keep;

import com.google.android.gms.common.ConnectionResult;
import com.google.android.gms.common.GoogleApiAvailability;
import com.google.android.gms.fitness.FitnessLocal;
import com.google.android.gms.fitness.LocalRecordingClient;
import com.google.android.gms.fitness.data.LocalDataPoint;
import com.google.android.gms.fitness.data.LocalDataSet;
import com.google.android.gms.fitness.data.LocalDataType;
import com.google.android.gms.fitness.field.LocalField;
import com.google.android.gms.fitness.request.LocalDataReadRequest;
import com.google.android.gms.fitness.request.LocalDataResult;

import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.TimeUnit;


/** Accountless Recording API step bridge and the walker launcher route. */
@Keep
public final class PokewalkerBridge {
    static final String ROUTE = "pokewalker";
    static final String ACTION_WALKER = "io.github.portemonnitro.portemon.WALKER";
    static final String EXTRA_ROUTE = "io.github.portemonnitro.portemon.ROUTE";
    private static final int PERMISSION_REQUEST_CODE = 0x5042;
    private static final Object LOCK = new Object();
    private static final String PREFS = "portemon_pokewalker";
    private static final String KEY_SUBSCRIBED = "subscribed";

    private static boolean pendingLaunch;
    private static QueryRequest inFlight;
    private static QueryResult result;

    private static final class QueryRequest {
        final String requestId;
        final long startMs;
        final long endMs;

        QueryRequest(String requestId, long startMs, long endMs) {
            this.requestId = requestId;
            this.startMs = startMs;
            this.endMs = endMs;
        }
    }

    private static final class QueryResult {
        final String requestId;
        final long startMs;
        final long endMs;
        final String status;
        final String payload;

        QueryResult(QueryRequest request, String status, String payload) {
            this.requestId = request.requestId;
            this.startMs = request.startMs;
            this.endMs = request.endMs;
            this.status = status;
            this.payload = payload;
        }
    }

    private PokewalkerBridge() {}

    private static boolean servicesAvailable(Context context) {
        return GoogleApiAvailability.getInstance()
                .isGooglePlayServicesAvailable(context) == ConnectionResult.SUCCESS;
    }

    private static boolean permissionGranted(Activity activity) {
        // ACTIVITY_RECOGNITION is a runtime permission only from API 29.
        return Build.VERSION.SDK_INT < 29
                || activity.checkSelfPermission(Manifest.permission.ACTIVITY_RECOGNITION)
                        == PackageManager.PERMISSION_GRANTED;
    }

    private static boolean isSubscribed(Context context) {
        SharedPreferences preferences = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        return preferences.getBoolean(KEY_SUBSCRIBED, false);
    }

    private static void markSubscribed(Context context) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .putBoolean(KEY_SUBSCRIBED, true).apply();
    }

    private static String[] statusOf(Activity activity) {
        Context context = activity.getApplicationContext();
        if (!servicesAvailable(context)) {
            return new String[] { "unavailable" };
        }
        if (!permissionGranted(activity)) {
            return new String[] { isSubscribed(context) ? "denied" : "not_determined" };
        }
        if (!isSubscribed(context)) {
            return new String[] { "not_determined" };
        }
        return new String[] { "authorized" };
    }

    @Keep
    public static String[] status(Activity activity) {
        try {
            return statusOf(activity);
        } catch (Exception error) {
            return new String[] { "unavailable", message(error) };
        }
    }

    private static void subscribe(Activity activity) {
        Context context = activity.getApplicationContext();
        LocalRecordingClient client = FitnessLocal.getLocalRecordingClient(context);
        client.subscribe(LocalDataType.TYPE_STEP_COUNT_DELTA)
                .addOnCompleteListener(task -> {
                    if (task.isSuccessful()) {
                        markSubscribed(context);
                    }
                });
    }

    @Keep
    public static String[] requestPermission(Activity activity) {
        try {
            Context context = activity.getApplicationContext();
            if (!servicesAvailable(context)) {
                return new String[] { "unavailable" };
            }
            if (permissionGranted(activity)) {
                if (!isSubscribed(context)) {
                    subscribe(activity);
                }
                return new String[] { "authorized" };
            }
            if (Build.VERSION.SDK_INT >= 23) {
                activity.requestPermissions(
                        new String[] { Manifest.permission.ACTIVITY_RECOGNITION },
                        PERMISSION_REQUEST_CODE);
            }
            return new String[] { "not_determined" };
        } catch (Exception error) {
            return new String[] { "error", message(error) };
        }
    }

    @Keep
    public static void onRequestPermissionsResult(
            Activity activity, int requestCode, String[] permissions, int[] grantResults) {
        if (requestCode != PERMISSION_REQUEST_CODE) {
            return;
        }
        // The choice is re-read from the platform on the next status call;
        // a grant only arms the one-time recording subscription.
        if (grantResults.length > 0
                && grantResults[0] == PackageManager.PERMISSION_GRANTED
                && permissionGranted(activity)) {
            try {
                Context context = activity.getApplicationContext();
                if (!isSubscribed(context)) {
                    subscribe(activity);
                }
            } catch (Exception ignored) {
                // Status stays truthful without the subscription.
            }
        }
    }

    private static void publish(QueryRequest request, String status, String payload) {
        synchronized (LOCK) {
            if (inFlight == request) {
                inFlight = null;
                result = new QueryResult(request, status, payload);
            }
        }
    }

    @Keep
    public static boolean beginQuery(Activity activity, String requestId, long startMs, long endMs) {
        QueryRequest request = new QueryRequest(requestId, startMs, endMs);
        synchronized (LOCK) {
            if (inFlight != null || result != null) {
                return false;
            }
            inFlight = request;
        }
        try {
            Context context = activity.getApplicationContext();
            if (!servicesAvailable(context) || !permissionGranted(activity) || !isSubscribed(context)) {
                publish(request, "error", "step recording is not available");
                return true;
            }
            LocalDataReadRequest readRequest = new LocalDataReadRequest.Builder()
                    .read(LocalDataType.TYPE_STEP_COUNT_DELTA)
                    .setTimeRange(startMs, endMs, TimeUnit.MILLISECONDS)
                    .build();
            LocalRecordingClient client = FitnessLocal.getLocalRecordingClient(context);
            client.readData(readRequest).addOnCompleteListener(task -> {
                if (!task.isSuccessful()) {
                    Exception error = task.getException();
                    publish(request, "error", error == null ? "step read failed" : message(error));
                    return;
                }
                try {
                    LocalDataResult readResult = task.getResult();
                    long total = 0;
                    List<LocalDataSet> dataSets = readResult.getDataSets();
                    if (dataSets != null) {
                        for (LocalDataSet dataSet : dataSets) {
                            for (LocalDataPoint point : dataSet.getDataPoints()) {
                                total += point.getValue(LocalField.STEP_COUNT).asInt();
                            }
                        }
                    }
                    publish(request, "ok", Long.toString(total));
                } catch (Exception error) {
                    publish(request, "error", message(error));
                }
            });
            return true;
        } catch (Exception error) {
            publish(request, "error", message(error));
            return true;
        }
    }

    @Keep
    public static String[] pollQuery() {
        synchronized (LOCK) {
            if (result == null) {
                return null;
            }
            QueryResult consumed = result;
            result = null;
            return new String[] {
                consumed.requestId,
                Long.toString(consumed.startMs),
                Long.toString(consumed.endMs),
                consumed.status,
                consumed.payload,
            };
        }
    }

    @Keep
    public static void onNewIntent(Activity activity, Intent intent) {
        if (intent == null) {
            return;
        }
        boolean walker = ACTION_WALKER.equals(intent.getAction())
                || ROUTE.equals(intent.getStringExtra(EXTRA_ROUTE));
        if (walker) {
            synchronized (LOCK) {
                // Repeated and duplicate deliveries of one activation coalesce.
                pendingLaunch = true;
            }
        }
    }

    @Keep
    public static String[] takeLaunch() {
        synchronized (LOCK) {
            if (!pendingLaunch) {
                return null;
            }
            pendingLaunch = false;
            return new String[] { ROUTE };
        }
    }

    private static ShortcutInfo walkerShortcut(Activity activity) {
        Context context = activity.getApplicationContext();
        Intent intent = new Intent(activity, GameActivity.class);
        intent.setAction(ACTION_WALKER);
        intent.putExtra(EXTRA_ROUTE, ROUTE);
        intent.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        Icon icon = null;
        try {
            icon = Icon.createWithResource(context, context.getApplicationInfo().icon);
        } catch (Exception ignored) {
            icon = null;
        }
        ShortcutInfo.Builder builder = new ShortcutInfo.Builder(context, ROUTE)
                .setShortLabel("Pokéwalker")
                .setLongLabel("Pokéwalker")
                .setIntent(intent);
        if (icon != null) {
            builder.setIcon(icon);
        }
        return builder.build();
    }

    @Keep
    public static boolean canPin(Activity activity) {
        if (Build.VERSION.SDK_INT < 26) {
            return false;
        }
        try {
            ShortcutManager manager = activity.getSystemService(ShortcutManager.class);
            return manager != null && manager.isRequestPinShortcutSupported();
        } catch (Exception error) {
            return false;
        }
    }

    @Keep
    public static String[] requestPin(Activity activity) {
        if (!canPin(activity)) {
            return new String[] { "unsupported", null };
        }
        try {
            ShortcutManager manager = activity.getSystemService(ShortcutManager.class);
            if (manager == null) {
                return new String[] { "unsupported", null };
            }
            boolean requested = manager.requestPinShortcut(walkerShortcut(activity), (IntentSender) null);
            return requested
                    ? new String[] { "requested", null }
                    : new String[] { "error", "the launcher refused the pin request" };
        } catch (Exception error) {
            return new String[] { "error", message(error) };
        }
    }

    @Keep
    public static boolean setShortcutEnabled(Activity activity, boolean enabled) {
        if (Build.VERSION.SDK_INT < 25) {
            return false;
        }
        try {
            ShortcutManager manager = activity.getSystemService(ShortcutManager.class);
            if (manager == null) {
                return false;
            }
            if (enabled) {
                List<ShortcutInfo> shortcuts = new ArrayList<>();
                shortcuts.add(walkerShortcut(activity));
                manager.setDynamicShortcuts(shortcuts);
            } else {
                manager.removeDynamicShortcuts(Collections.singletonList(ROUTE));
            }
            return true;
        } catch (Exception error) {
            return false;
        }
    }

    private static String message(Exception error) {
        String message = error.getMessage();
        return message == null || message.isEmpty() ? "native step bridge failed" : message;
    }
}
