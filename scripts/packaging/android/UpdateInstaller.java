package org.love2d.android;

import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageInfo;
import android.content.pm.PackageInstaller;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.content.pm.SigningInfo;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;

import androidx.annotation.Keep;

import java.io.File;
import java.io.FileInputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.lang.ref.WeakReference;
import java.security.MessageDigest;
import java.util.Arrays;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;


/** One process-owned full-package replacement session for the launcher updater.
 *
 * <p>The operating system owns package replacement and signature enforcement.
 * This owner validates the staged package against the production identity
 * (exact package name, strictly greater version code, exact version name,
 * exact signer set), stages it through exactly one {@link PackageInstaller}
 * session per explicit attempt, and reports the durable session status back
 * to the Lua bridge. It never uninstalls, never downgrades, never rotates
 * keys, and never touches user data. Work runs off the UI thread; only the
 * application context is retained, so Activity recreation is safe. */
@Keep
public final class UpdateInstaller {
    private static final String PRODUCTION_ID = "io.github.portemonnitro.portemon";
    static final String ACTION_STATUS = "org.love2d.android.UPDATE_INSTALL_STATUS";
    private static final String EXTRA_ATTEMPT = "portemon_update_attempt";
    private static final String EXTRA_SESSION = "portemon_update_session";
    private static final String RECORD_NAME = "portemon_update_install";
    private static final String KEY_SCHEMA = "schema";
    private static final int SCHEMA = 1;
    private static final String KEY_ATTEMPT = "attempt";
    private static final String KEY_SESSION = "session";
    private static final String KEY_INSTALLED_CODE = "installed_code";
    private static final String KEY_EXPECTED_CODE = "expected_code";
    private static final String KEY_VERSION = "version";
    private static final String KEY_RELATIVE = "relative";
    private static final String KEY_STATUS = "status";
    private static final String KEY_MESSAGE = "message";
    private static final String KEY_COMMITTED = "committed";
    private static final String KEY_SIZE = "size";
    private static final String KEY_SHA = "sha256";
    private static final String KEY_SAVE = "save";
    private static final String WRITE_NAME = "base.apk";
    private static final int COPY_BUFFER = 32768;
    private static final int MAX_MESSAGE = 160;
    private static final Object LOCK = new Object();
    private static final ExecutorService WORKER = Executors.newSingleThreadExecutor();
    private static UpdateInstaller instance;
    private Pending pending;
    private WeakReference<GameActivity> foreground;
    private boolean foregroundResumed;

    private static final class Pending {
        final String attemptId;
        final String version;
        final long size;
        final String sha256;
        final String relativePath;
        final String saveDirectory;
        Context application;
        long installedCode = -1;
        long expectedCode = -1;
        int sessionId = -1;
        boolean committed;
        boolean terminal;
        boolean staging;
        String status = "working";
        String message = "";
        Intent confirmIntent;

        Pending(String attemptId, String version, long size, String sha256,
                String relativePath, String saveDirectory, Context application) {
            this.attemptId = attemptId;
            this.version = version;
            this.size = size;
            this.sha256 = sha256;
            this.relativePath = relativePath;
            this.saveDirectory = saveDirectory;
            this.application = application;
        }
    }

    private UpdateInstaller() {}

    private static UpdateInstaller get() {
        synchronized (LOCK) {
            if (instance == null) {
                instance = new UpdateInstaller();
            }
            return instance;
        }
    }

    /** Commit-callback flags for the running platform: mutable above 31, plain below. */
    static int pendingIntentFlags(int sdkInt) {
        int flags = PendingIntent.FLAG_UPDATE_CURRENT;
        if (sdkInt >= Build.VERSION_CODES.S) {
            flags |= PendingIntent.FLAG_MUTABLE;
        }
        return flags;
    }

    /** Whether the platform accepts the no-user-action session request. */
    static boolean requestsNoUserAction(int sdkInt) {
        return sdkInt >= Build.VERSION_CODES.S;
    }

    /** Maps one installer status onto the narrow bridge vocabulary. */
    static String mapStatus(int status) {
        switch (status) {
            case PackageInstaller.STATUS_PENDING_USER_ACTION:
                return "confirm";
            case PackageInstaller.STATUS_SUCCESS:
                return "complete";
            case PackageInstaller.STATUS_FAILURE_ABORTED:
                return "aborted";
            case PackageInstaller.STATUS_FAILURE_BLOCKED:
                return "blocked";
            case PackageInstaller.STATUS_FAILURE_CONFLICT:
                return "conflict";
            case PackageInstaller.STATUS_FAILURE_INCOMPATIBLE:
                return "incompatible";
            case PackageInstaller.STATUS_FAILURE_INVALID:
                return "invalid";
            case PackageInstaller.STATUS_FAILURE_STORAGE:
                return "storage";
            default:
                return "failure";
        }
    }

    /** Attaches a live Activity; only a weak reference is retained. */
    @Keep
    public static void attach(GameActivity activity) {
        if (activity == null) {
            return;
        }
        UpdateInstaller installer = get();
        synchronized (LOCK) {
            installer.foreground = new WeakReference<>(activity);
            installer.foregroundResumed = true;
        }
    }

    /** Marks the foreground Activity resumed so confirmation can launch on it. */
    @Keep
    public static void resumed(GameActivity activity) {
        if (activity == null) {
            return;
        }
        UpdateInstaller installer = get();
        synchronized (LOCK) {
            installer.foreground = new WeakReference<>(activity);
            installer.foregroundResumed = true;
        }
    }

    /** Marks the foreground Activity gone; confirmation waits for its return. */
    @Keep
    public static void paused() {
        synchronized (LOCK) {
            get().foregroundResumed = false;
        }
    }

    private static boolean validAttempt(String attemptId) {
        return attemptId != null && attemptId.matches("[0-9a-f]+");
    }

    private static boolean validDigest(String sha256) {
        return sha256 != null && sha256.matches("[0-9a-fA-F]{64}");
    }

    private static boolean validVersion(String version) {
        return version != null && !version.isEmpty() && !version.contains("/")
                && !version.contains("\0");
    }

    private static String expectedAsset(String version) {
        return "portemon-nitro-" + version + "-android.apk";
    }

    private static boolean validRelativePath(String relativePath, String attemptId,
            String version) {
        return relativePath != null
                && relativePath.equals("updates/" + attemptId + "/" + expectedAsset(version));
    }

    private static File canonicalTarget(String saveDirectory, String relativePath) {
        try {
            File root = new File(saveDirectory).getCanonicalFile();
            File target = new File(root, relativePath).getCanonicalFile();
            if (!target.getPath().startsWith(root.getPath() + File.separator)) {
                return null;
            }
            if (!target.isFile()) {
                return null;
            }
            return target;
        } catch (Exception error) {
            return null;
        }
    }

    private static String hex(byte[] digest) {
        StringBuilder out = new StringBuilder(digest.length * 2);
        for (byte b : digest) {
            out.append(Character.forDigit((b >> 4) & 0xf, 16));
            out.append(Character.forDigit(b & 0xf, 16));
        }
        return out.toString();
    }

    private static String[] signerDigests(Signature[] signatures) throws Exception {
        if (signatures == null || signatures.length == 0) {
            return null;
        }
        MessageDigest sha256 = MessageDigest.getInstance("SHA-256");
        String[] digests = new String[signatures.length];
        for (int i = 0; i < signatures.length; i++) {
            sha256.reset();
            digests[i] = hex(sha256.digest(signatures[i].toByteArray()));
        }
        Arrays.sort(digests);
        return digests;
    }

    private static String[] currentSigners(PackageManager manager, String packageName)
            throws Exception {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageInfo info = manager.getPackageInfo(packageName,
                    PackageManager.GET_SIGNING_CERTIFICATES);
            if (info == null || info.signingInfo == null) {
                return null;
            }
            SigningInfo signing = info.signingInfo;
            Signature[] signatures = signing.hasMultipleSigners()
                    ? signing.getApkContentsSigners()
                    : signing.getSigningCertificateHistory();
            return signerDigests(signatures);
        }
        PackageInfo info = manager.getPackageInfo(packageName, PackageManager.GET_SIGNATURES);
        if (info == null || info.signatures == null) {
            return null;
        }
        return signerDigests(info.signatures);
    }

    private static long installedCode(PackageManager manager, String packageName) {
        try {
            PackageInfo info = manager.getPackageInfo(packageName, 0);
            if (info == null) {
                return -1;
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                return info.getLongVersionCode();
            }
            return info.versionCode;
        } catch (Exception error) {
            return -1;
        }
    }

    private static String trimmed(String message) {
        if (message == null) {
            return "";
        }
        String text = message.trim();
        if (text.length() > MAX_MESSAGE) {
            text = text.substring(0, MAX_MESSAGE);
        }
        return text;
    }

    private SharedPreferences record(Context application) {
        return application.getSharedPreferences(RECORD_NAME, Context.MODE_PRIVATE);
    }

    private boolean persist(Pending request) {
        try {
            return record(request.application).edit()
                    .putInt(KEY_SCHEMA, SCHEMA)
                    .putString(KEY_ATTEMPT, request.attemptId)
                    .putInt(KEY_SESSION, request.sessionId)
                    .putLong(KEY_INSTALLED_CODE, request.installedCode)
                    .putLong(KEY_EXPECTED_CODE, request.expectedCode)
                    .putString(KEY_VERSION, request.version)
                    .putString(KEY_RELATIVE, request.relativePath)
                    .putString(KEY_STATUS, request.status)
                    .putString(KEY_MESSAGE, request.message)
                    .putBoolean(KEY_COMMITTED, request.committed)
                    .putLong(KEY_SIZE, request.size)
                    .putString(KEY_SHA, request.sha256 != null ? request.sha256 : "")
                    .putString(KEY_SAVE, request.saveDirectory != null ? request.saveDirectory : "")
                    .commit();
        } catch (Exception error) {
            return false;
        }
    }

    private Pending load(Context application) {
        try {
            SharedPreferences stored = record(application);
            if (stored.getInt(KEY_SCHEMA, 0) != SCHEMA) {
                return null;
            }
            String attemptId = stored.getString(KEY_ATTEMPT, null);
            String version = stored.getString(KEY_VERSION, null);
            String relativePath = stored.getString(KEY_RELATIVE, null);
            if (!validAttempt(attemptId) || !validVersion(version) || relativePath == null
                    || !validRelativePath(relativePath, attemptId, version)) {
                return null;
            }
            long size = stored.getLong(KEY_SIZE, 0);
            String sha = stored.getString(KEY_SHA, "");
            String save = stored.getString(KEY_SAVE, "");
            if (sha == null) {
                sha = "";
            }
            if (save == null) {
                save = "";
            }
            Pending request = new Pending(attemptId, version, size, sha, relativePath, save,
                    application);
            request.sessionId = stored.getInt(KEY_SESSION, -1);
            request.installedCode = stored.getLong(KEY_INSTALLED_CODE, -1);
            request.expectedCode = stored.getLong(KEY_EXPECTED_CODE, -1);
            request.status = stored.getString(KEY_STATUS, "working");
            request.message = stored.getString(KEY_MESSAGE, "");
            if (request.message == null) {
                request.message = "";
            }
            request.committed = stored.getBoolean(KEY_COMMITTED, false);
            request.terminal = isTerminalStatus(request.status);
            return request;
        } catch (Exception error) {
            return null;
        }
    }

    private void clear(Context application) {
        try {
            record(application).edit().clear().commit();
        } catch (Exception ignored) {
            // Best effort cleanup only.
        }
    }

    private static boolean isTerminalStatus(String status) {
        return status.equals("complete") || status.equals("aborted") || status.equals("blocked")
                || status.equals("conflict") || status.equals("incompatible")
                || status.equals("invalid") || status.equals("storage")
                || status.equals("failure") || status.equals("cancelled");
    }

    private static boolean authorizationMissing(Context application) {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                && !application.getPackageManager().canRequestPackageInstalls();
    }

    /** Launches the per-source settings screen for this app on the foreground host. */
    private boolean launchSettings(Pending request) {
        final GameActivity activity;
        synchronized (LOCK) {
            activity = foreground != null ? foreground.get() : null;
            if (activity == null || !foregroundResumed || activity.isFinishing()) {
                return false;
            }
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return false;
        }
        final Intent settings = new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:" + request.application.getPackageName()));
        activity.runOnUiThread(() -> {
            try {
                activity.startActivity(settings);
            } catch (Exception ignored) {
                // The settings gate stays; the next explicit resume retries.
            }
        });
        return true;
    }

    /** Validates identity preflight; returns a refusal, or null when staging may proceed. */
    private String preflight(Pending request, File archive) {
        PackageManager manager = request.application.getPackageManager();
        String installedId = request.application.getPackageName();
        if (!PRODUCTION_ID.equals(installedId)) {
            return "only the production package replaces itself";
        }
        request.installedCode = installedCode(manager, installedId);
        if (request.installedCode < 0) {
            return "the installed package could not be read";
        }
        int archiveFlags;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            archiveFlags = PackageManager.GET_SIGNING_CERTIFICATES;
        } else {
            archiveFlags = PackageManager.GET_SIGNATURES;
        }
        PackageInfo candidate;
        try {
            candidate = manager.getPackageArchiveInfo(archive.getPath(), archiveFlags);
        } catch (Exception error) {
            candidate = null;
        }
        if (candidate == null) {
            return "the staged package is not an exact update for this app";
        }
        if (!PRODUCTION_ID.equals(candidate.packageName)) {
            return "the staged package is not an exact update for this app";
        }
        long candidateCode;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            candidateCode = candidate.getLongVersionCode();
        } else {
            candidateCode = candidate.versionCode;
        }
        if (candidateCode <= request.installedCode) {
            return "the installed package is already current";
        }
        if (candidate.versionName == null || !candidate.versionName.equals(request.version)) {
            return "the staged package is not an exact update for this app";
        }
        try {
            String[] installed = currentSigners(manager, installedId);
            String[] staged;
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                SigningInfo signing = candidate.signingInfo;
                if (signing == null) {
                    return "the staged package is not an exact update for this app";
                }
                Signature[] signatures = signing.hasMultipleSigners()
                        ? signing.getApkContentsSigners()
                        : signing.getSigningCertificateHistory();
                staged = signerDigests(signatures);
            } else if (candidate.signatures != null) {
                staged = signerDigests(candidate.signatures);
            } else {
                return "the staged package is not an exact update for this app";
            }
            if (installed == null || staged == null || !Arrays.equals(installed, staged)) {
                return "the staged package is not an exact update for this app";
            }
        } catch (Exception error) {
            return "the staged package is not an exact update for this app";
        }
        request.expectedCode = candidateCode;
        return null;
    }

    /** Starts one owned installer session. Returns [ok] or [null, message]. */
    @Keep
    public static String[] start(GameActivity activity, String saveDirectory, String relativePath,
            String attemptId, String version, long size, String sha256) {
        if (activity == null) {
            return new String[] { null, "the installer needs its foreground host" };
        }
        if (!validAttempt(attemptId) || !validVersion(version) || size <= 0
                || !validDigest(sha256) || !validRelativePath(relativePath, attemptId, version)) {
            return new String[] { null, "the installer refused the verified package" };
        }
        UpdateInstaller installer = get();
        synchronized (LOCK) {
            if (installer.pending != null && !installer.pending.terminal
                    && !installer.pending.attemptId.equals(attemptId)) {
                return new String[] { null,
                    "an installed update is still settling; wait for the system to finish it" };
            }
            if (installer.pending != null && installer.pending.attemptId.equals(attemptId)
                    && !installer.pending.terminal) {
                return new String[] { "ok" };
            }
            installer.pending = null;
            Context application = activity.getApplicationContext();
            Pending request = new Pending(attemptId, version, size, sha256, relativePath,
                    saveDirectory, application);
            File archive = canonicalTarget(saveDirectory, relativePath);
            if (archive == null || archive.length() != size) {
                return new String[] { null, "the installer refused the verified package" };
            }
            String refusal = installer.preflight(request, archive);
            if (refusal != null) {
                return new String[] { null, refusal };
            }
            if (authorizationMissing(application)) {
                request.status = "authorization";
                request.message = "installation permission is off; "
                        + "allow installs from this app, then continue";
                if (!installer.persist(request)) {
                    return new String[] { null, "the installer could not record its session" };
                }
                installer.pending = request;
                installer.launchSettings(request);
                return new String[] { "ok" };
            }
            installer.pending = request;
            if (!installer.persist(request)) {
                installer.pending = null;
                return new String[] { null, "the installer could not record its session" };
            }
            request.staging = true;
            WORKER.execute(() -> installer.stage(request));
            return new String[] { "ok" };
        }
    }

    private void stage(Pending request) {
        PackageInstaller installer;
        try {
            installer = request.application.getPackageManager().getPackageInstaller();
        } catch (Exception error) {
            fail(request, -1, "the system installer is unavailable");
            return;
        }
        int sessionId = -1;
        try {
            PackageInstaller.SessionParams params = new PackageInstaller.SessionParams(
                    PackageInstaller.SessionParams.MODE_FULL_INSTALL);
            params.setAppPackageName(request.application.getPackageName());
            params.setSize(request.size);
            if (requestsNoUserAction(Build.VERSION.SDK_INT)) {
                params.setRequireUserAction(
                        PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED);
            }
            sessionId = installer.createSession(params);
        } catch (Exception error) {
            fail(request, -1, "the system installer refused the session");
            return;
        }
        // Persist ownership as soon as the session exists, before any byte is
        // copied, so process death during the copy can be reconciled by ID.
        synchronized (LOCK) {
            if (pending == request && !request.terminal) {
                request.sessionId = sessionId;
                request.status = "working";
                request.message = "";
                persist(request);
            }
        }
        File archive = canonicalTarget(request.saveDirectory, request.relativePath);
        if (archive == null || archive.length() != request.size) {
            fail(request, sessionId, "the installer refused the verified package");
            return;
        }
        // The session bytes are rehashed while streaming so a file changed
        // after preflight can never commit.
        PackageInstaller.Session session = null;
        String failure = "";
        try {
            session = installer.openSession(sessionId);
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            OutputStream out = session.openWrite(WRITE_NAME, 0, request.size);
            boolean streamed = false;
            try {
                InputStream in = new FileInputStream(archive);
                try {
                    byte[] buffer = new byte[COPY_BUFFER];
                    long bytes = 0;
                    while (true) {
                        int read = in.read(buffer);
                        if (read < 0) {
                            break;
                        }
                        bytes += read;
                        if (bytes > request.size) {
                            failure = "the staged bytes changed during the copy";
                            break;
                        }
                        digest.update(buffer, 0, read);
                        out.write(buffer, 0, read);
                    }
                    if (failure.isEmpty()) {
                        if (bytes != request.size) {
                            failure = "the staged bytes changed during the copy";
                        } else if (!hex(digest.digest()).equalsIgnoreCase(request.sha256)) {
                            failure = "the staged bytes changed during the copy";
                        } else {
                            session.fsync(out);
                            streamed = true;
                        }
                    }
                } finally {
                    try {
                        in.close();
                    } catch (Exception ignored) {
                        // Best effort cleanup only.
                    }
                }
            } finally {
                try {
                    out.close();
                } catch (Exception ignored) {
                    // Best effort cleanup only.
                }
            }
            if (!streamed) {
                if (failure.isEmpty()) {
                    failure = "the staged bytes could not be streamed";
                }
                fail(request, sessionId, failure);
                try {
                    session.close();
                } catch (Exception ignored) {
                    // Best effort cleanup only.
                }
                return;
            }
            synchronized (LOCK) {
                if (pending != request || request.terminal) {
                    try {
                        session.close();
                    } catch (Exception ignored) {
                        // Best effort cleanup only.
                    }
                    abandon(installer, sessionId);
                    return;
                }
                request.sessionId = sessionId;
                request.committed = true;
                request.status = "working";
                request.message = "";
                if (!persist(request)) {
                    request.terminal = true;
                    request.status = "failure";
                    request.message = "the installer could not record its commit";
                    try {
                        session.close();
                    } catch (Exception ignored) {
                        // Best effort cleanup only.
                    }
                    abandon(installer, sessionId);
                    persist(request);
                    return;
                }
                try {
                    session.commit(callback(request));
                } catch (Exception error) {
                    // An uncertain commit window never retries blindly: the
                    // session either stays owned or it is gone for good.
                    if (sessionAlive(installer, sessionId)) {
                        request.status = "working";
                        request.message = "";
                        persist(request);
                    } else {
                        request.terminal = true;
                        request.status = "failure";
                        request.message = "the system installer refused the session";
                        persist(request);
                    }
                } finally {
                    try {
                        session.close();
                    } catch (Exception ignored) {
                        // Best effort cleanup only.
                    }
                }
            }
        } catch (Exception error) {
            fail(request, sessionId, "the staged bytes could not be streamed");
            if (session != null) {
                try {
                    session.close();
                } catch (Exception ignored) {
                    // Best effort cleanup only.
                }
            }
        }
    }

    private android.content.IntentSender callback(Pending request) {
        Intent intent = new Intent(request.application, UpdateInstallReceiver.class);
        intent.setAction(ACTION_STATUS);
        intent.setData(Uri.parse("portemon-update://" + request.attemptId + "/"
                + request.sessionId));
        intent.putExtra(EXTRA_ATTEMPT, request.attemptId);
        intent.putExtra(EXTRA_SESSION, request.sessionId);
        PendingIntent callback = PendingIntent.getBroadcast(request.application,
                request.sessionId, intent, pendingIntentFlags(Build.VERSION.SDK_INT));
        return callback.getIntentSender();
    }

    private boolean sessionAlive(PackageInstaller installer, int sessionId) {
        try {
            return sessionId >= 0 && installer.getSessionInfo(sessionId) != null;
        } catch (Exception error) {
            return false;
        }
    }

    private void abandon(PackageInstaller installer, int sessionId) {
        if (sessionId < 0) {
            return;
        }
        try {
            installer.abandonSession(sessionId);
        } catch (Exception ignored) {
            // Only owned sessions are abandoned; anything else stays with the system.
        }
    }

    private void fail(Pending request, int sessionId, String message) {
        PackageInstaller installer = null;
        try {
            installer = request.application.getPackageManager().getPackageInstaller();
        } catch (Exception ignored) {
            // Abandonment stays best effort below.
        }
        synchronized (LOCK) {
            if (pending == request && !request.committed) {
                if (installer != null) {
                    abandon(installer, sessionId);
                }
                request.terminal = true;
                request.status = "failure";
                request.message = trimmed(message);
                if (request.message.isEmpty()) {
                    request.message = "the installation did not finish";
                }
                persist(request);
            } else if (installer != null) {
                abandon(installer, sessionId);
            }
        }
    }

    /** Polls the latest owned status. Returns [attempt, state, message, committed, ...]. */
    @Keep
    public static String[] poll(String attemptId) {
        UpdateInstaller installer = get();
        synchronized (LOCK) {
            Pending request = installer.pending;
            if (request == null || !request.attemptId.equals(attemptId)) {
                return null;
            }
            // The native owner is authoritative: a newly installed package
            // code settles the attempt even when its callback was lost across
            // process death or a missed broadcast. This keeps a single live
            // session from blocking the launcher forever. The consumed stage
            // bytes are reclaimed once settlement is proven; live authorization
            // or copy work keeps its bytes until its own terminal settlement.
            if (!request.terminal && request.expectedCode > 0) {
                long installed = installedCode(request.application.getPackageManager(),
                        request.application.getPackageName());
                if (installed >= 0 && installed >= request.expectedCode) {
                    request.confirmIntent = null;
                    request.terminal = true;
                    request.status = "complete";
                    request.message = "";
                    installer.persist(request);
                    try {
                        java.io.File root = new java.io.File(request.saveDirectory).getCanonicalFile();
                        java.io.File target = new java.io.File(root, request.relativePath).getCanonicalFile();
                        if (target.getPath().startsWith(root.getPath() + java.io.File.separator)) {
                            //noinspection ResultOfMethodCallIgnored
                            target.delete();
                        }
                    } catch (Exception ignored) {
                        // Best effort cleanup only.
                    }
                } else if (
                        !request.status.equals("authorization")
                                && request.sessionId >= 0
                                && (request.status.equals("working")
                                        || request.status.equals("committed")
                                        || request.status.equals("confirm")
                                        || request.status.equals("pending"))) {
                    // A vanished session without a newer installed version never
                    // took effect: settle as unsuccessful instead of polling a
                    // dead session forever. Authorization owns no session yet,
                    // so only staged sessions with an owned ID are settled here.
                    boolean alive = false;
                    try {
                        PackageInstaller owned = request.application.getPackageManager()
                                .getPackageInstaller();
                        alive = owned != null && owned.getSessionInfo(request.sessionId) != null;
                    } catch (Exception ignored) {
                        alive = false;
                    }
                    if (!alive) {
                        request.confirmIntent = null;
                        request.terminal = true;
                        request.status = "failure";
                        request.message = "the installation did not finish";
                        installer.persist(request);
                    }
                }
            }
            return view(request);
        }
    }

    private static String[] view(Pending request) {
        // Continue is advertised only with a usable action: authorization
        // always resumes through the settings gate, while confirm needs
        // its in-memory system intent. A lost intent never advertises.
        boolean canContinue = request.status.equals("authorization")
                || (request.status.equals("confirm") && request.confirmIntent != null);
        return new String[] {
            request.attemptId,
            request.status,
            request.message,
            request.committed ? "1" : "0",
            (!request.committed && !request.terminal) ? "1" : "0",
            canContinue ? "1" : "0",
        };
    }

    /** Rechecks authorization or launches the pending system confirmation once. */
    @Keep
    public static String[] continueUpdate(String attemptId) {
        UpdateInstaller installer = get();
        final Pending request;
        synchronized (LOCK) {
            request = installer.pending;
            if (request == null || !request.attemptId.equals(attemptId) || request.terminal) {
                return new String[] { null, "no installer session owns this attempt" };
            }
            if (request.status.equals("authorization")) {
                if (authorizationMissing(request.application)) {
                    installer.launchSettings(request);
                    return new String[] { "ok" };
                }
                if (request.staging) {
                    return new String[] { "ok" };
                }
                request.staging = true;
                request.status = "working";
                request.message = "";
                installer.persist(request);
                WORKER.execute(() -> installer.stage(request));
                return new String[] { "ok" };
            }
            if (request.status.equals("confirm")) {
                if (request.confirmIntent == null) {
                    return new String[] { null, "the system confirmation is no longer available" };
                }
                GameActivity activity = installer.foreground != null
                        ? installer.foreground.get()
                        : null;
                if (activity == null || !installer.foregroundResumed || activity.isFinishing()) {
                    return new String[] { null, "the system confirmation needs its foreground host" };
                }
                final Intent confirm = new Intent(request.confirmIntent);
                activity.runOnUiThread(() -> {
                    try {
                        activity.startActivity(confirm);
                    } catch (Exception ignored) {
                        // The next poll keeps the explicit confirm state instead.
                    }
                });
                return new String[] { "ok" };
            }
            return new String[] { "ok" };
        }
    }

    /** Retires one attempt before its irreversible commit. Committed sessions stay owned. */
    @Keep
    public static boolean cancel(String attemptId) {
        UpdateInstaller installer = get();
        synchronized (LOCK) {
            Pending request = installer.pending;
            if (request == null || !request.attemptId.equals(attemptId) || request.terminal
                    || request.committed) {
                return false;
            }
            request.terminal = true;
            request.status = "cancelled";
            request.message = "";
            try {
                request.application.getPackageManager().getPackageInstaller()
                        .abandonSession(request.sessionId);
            } catch (Exception ignored) {
                // Only owned pre-commit sessions reach here; anything else stays.
            }
            installer.clear(request.application);
            if (installer.pending == request) {
                installer.pending = null;
            }
            return true;
        }
    }

    /** Records one installer callback after validating its owned session identity. */
    @Keep
    public static void acceptStatus(String attemptId, int sessionId, int status, String message,
            Intent confirmIntent) {
        acceptStatusWithContext(null, attemptId, sessionId, status, message, confirmIntent);
    }

    /** Context-aware callback entry that recovers the durable record first. */
    @Keep
    public static void acceptStatusWithContext(Context context, String attemptId, int sessionId,
            int status, String message, Intent confirmIntent) {
        if (!validAttempt(attemptId) || sessionId < 0) {
            return;
        }
        UpdateInstaller installer = get();
        synchronized (LOCK) {
            Pending request = installer.pending;
            if (request == null && context != null) {
                // Process recreation before the next launcher boot leaves no
                // in-memory owner: recover and validate the durable record
                // before accepting the callback.
                try {
                    SharedPreferences stored = context.getSharedPreferences(RECORD_NAME,
                            Context.MODE_PRIVATE);
                    if (stored.getInt(KEY_SCHEMA, 0) == SCHEMA) {
                        String storedAttempt = stored.getString(KEY_ATTEMPT, null);
                        int storedSession = stored.getInt(KEY_SESSION, -1);
                        if (attemptId.equals(storedAttempt) && storedSession == sessionId) {
                            Pending loaded = installer.load(context.getApplicationContext() != null
                                    ? context.getApplicationContext() : context);
                            if (loaded != null && !loaded.terminal
                                    && loaded.attemptId.equals(attemptId)
                                    && loaded.sessionId == sessionId) {
                                installer.pending = loaded;
                            }
                        }
                    }
                } catch (Exception ignored) {
                    // Validation below still rejects foreign callbacks.
                }
            }
            request = installer.pending;
            if (request == null || !request.attemptId.equals(attemptId)
                    || request.sessionId != sessionId || request.terminal) {
                return;
            }
            String mapped = mapStatus(status);
            if (mapped.equals("confirm")) {
                if (confirmIntent == null) {
                    return;
                }
                request.confirmIntent = new Intent(confirmIntent);
                request.status = "confirm";
                request.message = "the system is asking to confirm the installation";
            } else if (mapped.equals("complete")) {
                request.confirmIntent = null;
                request.terminal = true;
                request.status = "complete";
                request.message = "";
            } else {
                request.confirmIntent = null;
                request.terminal = true;
                request.status = mapped;
                request.message = trimmed(message);
                if (request.message.isEmpty()) {
                    request.message = "the installation did not finish";
                }
            }
            installer.persist(request);
        }
    }

    /** Exposes the durable outstanding session, or null when boot stays ordinary. */
    @Keep
    public static String[] recover() {
        UpdateInstaller installer = get();
        synchronized (LOCK) {
            Context application = null;
            if (installer.pending != null && !installer.pending.terminal) {
                application = installer.pending.application;
            } else {
                GameActivity activity = installer.foreground != null
                        ? installer.foreground.get()
                        : null;
                if (activity != null) {
                    application = activity.getApplicationContext();
                }
            }
            if (application == null) {
                return null;
            }
            Pending live = installer.pending;
            if (live == null || live.terminal
                    || !validAttempt(live.attemptId) || !validVersion(live.version)) {
                live = installer.load(application);
                if (live == null) {
                    return null;
                }
                installer.pending = live;
            }
            return recoverView(installer, live);
        }
    }

    private static String[] recoverView(UpdateInstaller installer, Pending live) {
        Context application = live.application;
        Pending request = installer.load(application);
        if (request == null || !request.attemptId.equals(live.attemptId)) {
            request = live;
        }
        PackageManager manager = application.getPackageManager();
        long installed = installedCode(manager, application.getPackageName());
        if (installed >= 0 && installed >= request.expectedCode && request.expectedCode > 0) {
            try {
                java.io.File root = new java.io.File(request.saveDirectory).getCanonicalFile();
                java.io.File target = new java.io.File(root, request.relativePath).getCanonicalFile();
                if (target.getPath().startsWith(root.getPath() + java.io.File.separator)) {
                    //noinspection ResultOfMethodCallIgnored
                    target.delete();
                }
            } catch (Exception ignored) {
                // Best effort cleanup only.
            }
            installer.clear(application);
            if (installer.pending == live || installer.pending == request) {
                installer.pending = null;
            }
            return null;
        }
        PackageInstaller packageInstaller;
        try {
            packageInstaller = manager.getPackageInstaller();
        } catch (Exception error) {
            return null;
        }
        // Terminal records never block a fresh attempt, even when the
        // historical committed flag is set: settlement already happened.
        if (isTerminalStatus(request.status)) {
            installer.clear(application);
            installer.pending = null;
            return null;
        }
        if (request.status.equals("authorization")) {
            adopt(installer, live, request, "authorization");
            return recoverArray(live);
        }
        if (request.status.equals("confirm")) {
            // Actionable consent needs its in-memory system intent. The
            // intent is never persisted, so a restarted process cannot
            // offer Continue it cannot deliver.
            boolean actionable = live.confirmIntent != null && request.sessionId >= 0
                    && installer.sessionAlive(packageInstaller, request.sessionId);
            if (actionable) {
                adopt(installer, live, request, "confirm");
                return recoverArray(live);
            }
            if (request.committed && request.sessionId >= 0
                    && installer.sessionAlive(packageInstaller, request.sessionId)) {
                // The commit crossed the boundary but the confirmation
                // intent was lost: wait for system settlement as a
                // committed session with no Continue, never as confirm.
                live.status = "committed";
                live.message = request.message;
                live.committed = true;
                live.sessionId = request.sessionId;
                live.expectedCode = request.expectedCode;
                live.installedCode = request.installedCode;
                installer.pending = live;
                return recoverArray(live);
            }
            // An uncommitted confirmation without an intent is abandoned
            // for a retryable outcome; the verified package stages fresh.
            abandonOwned(packageInstaller, application.getPackageName(), request.sessionId);
            installer.clear(application);
            installer.pending = null;
            return null;
        }
        if (request.committed) {
            // The old process may have died inside the commit window. A
            // completed install resolves through the installed code above; a
            // live session stays owned; a vanished one never took effect.
            if (request.status.equals("complete") || request.status.equals("committed")
                    || installer.sessionAlive(packageInstaller, request.sessionId)) {
                live.status = "committed";
                live.message = request.message;
                live.committed = true;
                live.sessionId = request.sessionId;
                live.expectedCode = request.expectedCode;
                live.installedCode = request.installedCode;
                installer.pending = live;
                return recoverArray(live);
            }
            installer.clear(application);
            installer.pending = null;
            return null;
        }
        // Safely abandon an interrupted, owned, uncommitted session and return
        // a retryable outcome rather than resumable copy state: the verified
        // package stages fresh on the next explicit attempt.
        abandonOwned(packageInstaller, application.getPackageName(), request.sessionId);
        installer.clear(application);
        installer.pending = null;
        return null;
    }

    private static void adopt(UpdateInstaller installer, Pending live, Pending request,
            String state) {
        // Preserve the real commit boundary: a historically committed session
        // stays noncancellable even when its confirmation must be relaunched.
        // Cancellability is derived from this flag, never reset here.
        live.status = state;
        live.message = request.message;
        live.sessionId = request.sessionId;
        live.expectedCode = request.expectedCode;
        live.installedCode = request.installedCode;
        live.committed = request.committed;
        installer.pending = live;
    }

    private static String[] recoverArray(Pending request) {
        String state = request.status;
        if (!state.equals("authorization") && !state.equals("working") && !state.equals("confirm")
                && !state.equals("committed") && !state.equals("pending")) {
            state = request.committed ? "committed" : "working";
        }
        // Confirm without its in-memory intent never advertises Continue.
        boolean canContinue = state.equals("authorization")
                || (state.equals("confirm") && request.confirmIntent != null);
        return new String[] {
            request.attemptId,
            request.version,
            state,
            Long.toString(request.expectedCode),
            Long.toString(request.installedCode),
            (!request.terminal && !request.committed) ? "1" : "0",
            canContinue ? "1" : "0",
            request.message,
        };
    }

    /** Abandons one session only after confirming it belongs to this package. */
    private static void abandonOwned(PackageInstaller installer, String packageName, int sessionId) {
        if (sessionId < 0) {
            return;
        }
        try {
            List<PackageInstaller.SessionInfo> sessions = installer.getMySessions();
            if (sessions == null) {
                return;
            }
            for (PackageInstaller.SessionInfo info : sessions) {
                if (info != null && info.getSessionId() == sessionId
                        && packageName.equals(info.getAppPackageName())) {
                    try {
                        installer.abandonSession(sessionId);
                    } catch (Exception ignored) {
                        // Only owned sessions are abandoned; anything else stays.
                    }
                    return;
                }
            }
        } catch (Exception ignored) {
            // Ownership unconfirmed; never abandon an unrelated session.
        }
    }
}
