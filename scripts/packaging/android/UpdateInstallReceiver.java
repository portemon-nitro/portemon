package org.love2d.android;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageInstaller;

import androidx.annotation.Keep;


/** Nonexported commit callback for exactly one owned installer session.
 *
 * <p>The receiver validates the callback identity (action, attempt token,
 * session identity) against the record owned by {@link UpdateInstaller} and
 * ignores foreign or stale callbacks. It never launches an Activity from the
 * background and never executes externally supplied input; the pending system
 * confirmation Intent is only retained in process memory for an explicit
 * foreground launch. Declared {@code android:exported="false"} so only the
 * installer PendingIntent created for the owned session can reach it. */
@Keep
public final class UpdateInstallReceiver extends BroadcastReceiver {
    private static final String EXTRA_ATTEMPT = "portemon_update_attempt";
    private static final String EXTRA_SESSION = "portemon_update_session";

    @Keep
    public UpdateInstallReceiver() {}

    @Override
    @Keep
    public void onReceive(Context context, Intent intent) {
        if (context == null || intent == null) {
            return;
        }
        if (!UpdateInstaller.ACTION_STATUS.equals(intent.getAction())) {
            return;
        }
        String attemptId = intent.getStringExtra(EXTRA_ATTEMPT);
        int sessionId = intent.getIntExtra(EXTRA_SESSION, -1);
        if (attemptId == null || sessionId < 0) {
            return;
        }
        int status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS,
                PackageInstaller.STATUS_FAILURE);
        String message = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE);
        Intent confirm = null;
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            @SuppressWarnings("deprecation")
            Intent supplied = intent.getParcelableExtra(Intent.EXTRA_INTENT);
            if (supplied == null) {
                return;
            }
            confirm = supplied;
        }
        UpdateInstaller.acceptStatusWithContext(context, attemptId, sessionId, status, message, confirm);
    }
}
