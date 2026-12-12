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
import com.google.android.gms.fitness.data.LocalField;
import com.google.android.gms.fitness.request.LocalDataReadRequest;
import com.google.android.gms.fitness.result.LocalDataReadResponse;

import java.util.ArrayList;
import java.util.Collections;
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
    private static final String KEY_PERMISSION_REQUESTED = "permission_requested";

    private static boolean pendingLaunch;
    private static QueryRequest inFlight;
    private static QueryResult result;
    // Subscription truth is process-verified, never a stored Boolean:
    // permission loss drops the platform registration, and a restart
    // re-proves it through the idempotent subscribe below.
    private static boolean subscribing;
    private static boolean subscribeVerified;
    private static boolean subscribeAttempted;
    private static String subscribeError;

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
                .isGooglePlayServicesAvailable(
                        context, LocalRecordingClient.LOCAL_RECORDING_CLIENT_MIN_VERSION_CODE)
                == ConnectionResult.SUCCESS;
    }

    private static boolean permissionGranted(Activity activity) {
        // ACTIVITY_RECOGNITION is a runtime permission only from API 29.
        return Build.VERSION.SDK_INT < 29
                || activity.checkSelfPermission(Manifest.permission.ACTIVITY_RECOGNITION)
                        == PackageManager.PERMISSION_GRANTED;
    }

    private static SharedPreferences preferences(Context context) {
        return context.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }

    private static void forgetSubscription() {
        synchronized (LOCK) {
            subscribing = false;
            subscribeVerified = false;
            subscribeAttempted = false;
            subscribeError = null;
        }
    }

    // Idempotent recording registration: subscribe() on an existing
    // subscription succeeds without duplicating it, so re-establishing
    // after reauthorization (and after process restart, when no attempt
    // has verified yet) is always safe.
    private static void ensureSubscription(Activity activity, boolean force) {
        synchronized (LOCK) {
            if (subscribeVerified || subscribing) {
                return;
            }
            if (subscribeAttempted && !force) {
                return;
            }
            subscribing = true;
            subscribeAttempted = true;
            subscribeError = null;
        }
        Context context = activity.getApplicationContext();
        try {
            LocalRecordingClient client = FitnessLocal.getLocalRecordingClient(context);
            client.subscribe(LocalDataType.TYPE_STEP_COUNT_DELTA)
                    .addOnCompleteListener(task -> {
                        synchronized (LOCK) {
                            subscribing = false;
                            if (task.isSuccessful()) {
                                subscribeVerified = true;
                                subscribeError = null;
                            } else {
                                Exception error = task.getException();
                                subscribeError = error == null ? "step recording subscription failed" : message(error);
                            }
                        }
                    });
        } catch (Exception error) {
            synchronized (LOCK) {
                subscribing = false;
                subscribeError = message(error);
            }
        }
    }

    private static String[] statusOf(Activity activity) {
        Context context = activity.getApplicationContext();
        if (!servicesAvailable(context)) {
            return new String[] { "unavailable" };
        }
        if (!permissionGranted(activity)) {
            // Permission loss removes the recording registration: forget
            // any verified state so a later regrant re-subscribes.
            forgetSubscription();
            boolean requested = preferences(context).getBoolean(KEY_PERMISSION_REQUESTED, false);
            return new String[] { requested ? "denied" : "not_determined" };
        }
        ensureSubscription(activity, false);
        synchronized (LOCK) {
            if (subscribeVerified) {
                return new String[] { "authorized" };
            }
            if (subscribeError != null) {
                return new String[] { "error", subscribeError };
            }
            return new String[] { "pending" };
        }
    }

    @Keep
    public static String[] status(Activity activity) {
        try {
            return statusOf(activity);
        } catch (Exception error) {
            return new String[] { "unavailable", message(error) };
        }
    }

    @Keep
    public static String[] requestPermission(Activity activity) {
        try {
            Context context = activity.getApplicationContext();
            if (!servicesAvailable(context)) {
                return new String[] { "unavailable" };
            }
            if (permissionGranted(activity)) {
                signalsSubscribeRetry();
                ensureSubscription(activity, true);
                synchronized (LOCK) {
                    if (subscribeVerified) {
                        return new String[] { "authorized" };
                    }
                    return new String[] { "pending" };
                }
            }
            if (Build.VERSION.SDK_INT >= 23) {
                preferences(context).edit().putBoolean(KEY_PERMISSION_REQUESTED, true).apply();
                activity.requestPermissions(
                        new String[] { Manifest.permission.ACTIVITY_RECOGNITION },
                        PERMISSION_REQUEST_CODE);
            }
            return new String[] { "not_determined" };
        } catch (Exception error) {
            return new String[] { "error", message(error) };
        }
    }

    private static void signalsSubscribeRetry() {
        synchronized (LOCK) {
            if (!subscribeVerified && !subscribing) {
                subscribeAttempted = false;
                subscribeError = null;
            }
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
            // The grant only arms re-subscription (idempotent); status
            // stays pending until the subscription itself verifies.
            ensureSubscription(activity, true);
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
            boolean verified;
            synchronized (LOCK) {
                verified = subscribeVerified;
            }
            if (!servicesAvailable(context) || !permissionGranted(activity) || !verified) {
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
                    LocalDataReadResponse readResult = task.getResult();
                    long total = 0;
                    LocalDataSet dataSet = readResult.getDataSet(LocalDataType.TYPE_STEP_COUNT_DELTA);
                    if (dataSet != null) {
                        for (LocalDataPoint point : dataSet.getDataPoints()) {
                            total += point.getValue(LocalField.FIELD_STEPS).asInt();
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

    // Generation-aware abandonment: clearing the single in-flight slot
    // makes the outstanding completion's publish a no-op (it no longer
    // matches), so a superseded query can neither be adopted nor wedge
    // later begins behind its unconsumed result.
    @Keep
    public static boolean cancelQuery() {
        synchronized (LOCK) {
            inFlight = null;
            result = null;
        }
        return true;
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
