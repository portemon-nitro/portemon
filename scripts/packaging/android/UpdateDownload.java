package org.love2d.android;

import androidx.annotation.Keep;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.security.MessageDigest;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;


/** One process-owned HTTPS file transfer for update delivery.
 *
 * <p>Streams the project's release account over HTTPS with explicit
 * connect/read timeouts and a monotonic total deadline, a bounded manual
 * redirect policy, and a hard byte bound enforced while copying. SHA-256 is
 * computed while streaming. Work runs off the UI thread; only the
 * application context is retained, so Activity recreation is safe. Exactly
 * one request lives at a time; the terminal status is consumed once and
 * late results never publish after cancellation. */
@Keep
public final class UpdateDownload {
    private static final int MAX_REDIRECTS = 5;
    private static final int CONNECT_TIMEOUT_MS = 10000;
    private static final int READ_TIMEOUT_MS = 10000;
    private static final Object LOCK = new Object();
    private static final ExecutorService WORKER = Executors.newSingleThreadExecutor();
    private static UpdateDownload instance;
    private Pending pending;

    private static final class Pending {
        final String token;
        final String url;
        final String saveDirectory;
        final String relativePath;
        final long limitBytes;
        final long deadlineNanos;
        volatile boolean cancelled;
        volatile long transferred;
        Result result;

        Pending(String token, String url, String saveDirectory, String relativePath, long limitBytes,
                long timeoutSeconds) {
            this.token = token;
            this.url = url;
            this.saveDirectory = saveDirectory;
            this.relativePath = relativePath;
            this.limitBytes = limitBytes;
            this.deadlineNanos = System.nanoTime() + timeoutSeconds * 1000000000L;
        }
    }

    private static final class Result {
        final String kind;
        final long bytes;
        final String sha256;
        final String message;

        Result(String kind, long bytes, String sha256, String message) {
            this.kind = kind;
            this.bytes = bytes;
            this.sha256 = sha256;
            this.message = message;
        }
    }

    private UpdateDownload() {}

    private static UpdateDownload get() {
        synchronized (LOCK) {
            if (instance == null) {
                instance = new UpdateDownload();
            }
            return instance;
        }
    }

    private static boolean allowedHost(String url) {
        return url.startsWith("https://api.github.com/repos/portemon-nitro/portemon/")
                || url.startsWith("https://github.com/portemon-nitro/portemon/");
    }

    private static boolean allowedPath(String relativePath) {
        return relativePath.matches("updates/[0-9a-f]+/[^/]+");
    }

    private static String hex(byte[] digest) {
        StringBuilder out = new StringBuilder(digest.length * 2);
        for (byte b : digest) {
            out.append(Character.forDigit((b >> 4) & 0xf, 16));
            out.append(Character.forDigit(b & 0xf, 16));
        }
        return out.toString();
    }

    /** Starts one bounded HTTPS transfer. Returns [token] or [null, message]. */
    @Keep
    public static String[] start(GameActivity activity, String saveDirectory, String url, String relativePath,
            long limitBytes, long timeoutSeconds, boolean hashRequired) {
        if (hashRequired) {
            // Accepted: the digest is always computed while streaming.
        }
        if (url == null || !allowedHost(url)) {
            return new String[] { null, "only the project release account is allowed" };
        }
        if (relativePath == null || !allowedPath(relativePath)) {
            return new String[] { null, "only attempt-owned stage paths are allowed" };
        }
        if (limitBytes <= 0 || timeoutSeconds <= 0) {
            return new String[] { null, "the transfer needs a positive bound and deadline" };
        }
        UpdateDownload downloads = get();
        synchronized (LOCK) {
            if (downloads.pending != null) {
                Pending retired = downloads.pending;
                if (retired.result != null || retired.cancelled) {
                    // A logically retired request never blocks its successor: the
                    // worker still owns its stale object, but publish() ignores it
                    // once the slot is freed, so late completion cannot overwrite
                    // the new transfer.
                    downloads.pending = null;
                } else {
                    return new String[] { null, "the previous download is still finishing" };
                }
            }
            if (saveDirectory == null) {
                return new String[] { null, "the save directory is unavailable" };
            }
            String token = UUID.randomUUID().toString();
            // Canonical containment: the stage path never escapes the save root.
            try {
                File root = new File(saveDirectory).getCanonicalFile();
                File target = new File(root, relativePath).getCanonicalFile();
                if (!target.getPath().startsWith(root.getPath() + File.separator)) {
                    return new String[] { null, "only attempt-owned stage paths are allowed" };
                }
            } catch (IOException error) {
                return new String[] { null, "only attempt-owned stage paths are allowed" };
            }
            downloads.pending =
                    new Pending(token, url, saveDirectory, relativePath, limitBytes, timeoutSeconds);
            // Capture the immutable per-request object at submission: the
            // queued worker operates on its own attempt, never on whatever
            // the mutable slot holds when the worker executes.
            final Pending request = downloads.pending;
            WORKER.execute(() -> downloads.transfer(request));
            return new String[] { token };
        }
    }

    /** Attaches a recreated Activity. The transfer retains no Activity. */
    @Keep
    public static void attach(GameActivity activity) {
        if (activity == null) {
            throw new IllegalArgumentException("the game activity is required");
        }
    }

    private void transfer(Pending request) {
        HttpURLConnection connection = null;
        File part = new File(new File(request.saveDirectory), request.relativePath);
        File parent = part.getParentFile();
        if (parent != null) {
            //noinspection ResultOfMethodCallIgnored
            parent.mkdirs();
        }
        try {
            MessageDigest sha256 = MessageDigest.getInstance("SHA-256");
            String location = request.url;
            int redirects = 0;
            while (true) {
                if (request.cancelled || System.nanoTime() > request.deadlineNanos) {
                    publish(request, request.cancelled
                            ? new Result("cancelled", 0, "", "")
                            : new Result("error", 0, "", "the transfer exceeded its deadline"));
                    return;
                }
                URL target = new URL(location);
                if (!target.getProtocol().equals("https")) {
                    publish(request, new Result("error", 0, "", "redirects stay on HTTPS"));
                    return;
                }
                connection = (HttpURLConnection) target.openConnection();
                connection.setInstanceFollowRedirects(false);
                connection.setConnectTimeout(CONNECT_TIMEOUT_MS);
                connection.setReadTimeout(READ_TIMEOUT_MS);
                connection.setRequestProperty("User-Agent", "Portemon-Nitro-Updater");
                connection.setRequestProperty("Accept", "application/vnd.github+json");
                // The documented release API version travels on every release check,
                // alongside the project user agent and the versioned media type.
                connection.setRequestProperty("X-GitHub-Api-Version", "2022-11-28");
                connection.connect();
                int status = connection.getResponseCode();
                if (status >= 300 && status < 400) {
                    if (redirects >= MAX_REDIRECTS) {
                        publish(request, new Result("error", 0, "", "too many redirects"));
                        return;
                    }
                    String next = connection.getHeaderField("Location");
                    connection.disconnect();
                    connection = null;
                    if (next == null || !(next.startsWith("https://api.github.com/")
                            || next.startsWith("https://github.com/")
                            || next.startsWith("https://objects.githubusercontent.com/")
                            || next.startsWith("https://release-assets.githubusercontent.com/"))) {
                        publish(request, new Result("error", 0, "", "the release redirect was refused"));
                        return;
                    }
                    location = next;
                    redirects++;
                    continue;
                }
                if (status < 200 || status >= 300) {
                    publish(request, new Result("error", 0, "", "the transfer failed"));
                    return;
                }
                try (InputStream body = connection.getInputStream();
                        FileOutputStream out = new FileOutputStream(part)) {
                    byte[] buffer = new byte[32768];
                    long bytes = 0;
                    while (true) {
                        if (request.cancelled) {
                            publish(request, new Result("cancelled", 0, "", ""));
                            return;
                        }
                        if (System.nanoTime() > request.deadlineNanos) {
                            publish(request, new Result("error", bytes, "", "the transfer exceeded its deadline"));
                            return;
                        }
                        int read = body.read(buffer);
                        if (read < 0) {
                            break;
                        }
                        bytes += read;
                        request.transferred = bytes;
                        if (bytes > request.limitBytes) {
                            publish(request, new Result("error", bytes, "", "the transfer exceeded its bound"));
                            return;
                        }
                        sha256.update(buffer, 0, read);
                        out.write(buffer, 0, read);
                    }
                    out.getFD().sync();
                    publish(request, new Result("done", bytes, hex(sha256.digest()), ""));
                    return;
                }
            }
        } catch (Exception error) {
            publish(request, new Result("error", 0, "", "the transfer failed"));
        } finally {
            if (connection != null) {
                connection.disconnect();
            }
        }
    }

    private void publish(Pending request, Result result) {
        // A superseded worker never publishes through a successor slot,
        // but it still reclaims its own partial bytes below.
        boolean current;
        synchronized (LOCK) {
            current = (pending == request && request.result == null);
            if (current) {
                if (!result.kind.equals("done")) {
                    // Never leave a partial behind; the owner stages fresh bytes.
                    try {
                        //noinspection ResultOfMethodCallIgnored
                        new File(new File(request.saveDirectory), request.relativePath).delete();
                    } catch (Exception ignored) {
                        // Best effort cleanup only.
                    }
                }
                request.result = result;
            }
        }
        if (!current && !result.kind.equals("done")) {
            try {
                //noinspection ResultOfMethodCallIgnored
                new File(new File(request.saveDirectory), request.relativePath).delete();
            } catch (Exception ignored) {
                // Best effort cleanup only.
            }
        }
    }

    /** Polls the latest transfer state. Terminal results are consumed once;
     * working reports the current byte count so the launcher progress can
     * advance during a large APK transfer. Returns null only with no live
     * request. */
    @Keep
    public static String[] poll() {
        synchronized (LOCK) {
            Pending request = get().pending;
            if (request == null) {
                return null;
            }
            if (request.result == null) {
                return new String[] {
                    request.token, "working", Long.toString(request.transferred), "", "",
                };
            }
            Result result = request.result;
            get().pending = null;
            return new String[] {
                request.token, result.kind, Long.toString(result.bytes), result.sha256, result.message,
            };
        }
    }

    /** Cancels the live transfer and frees the slot for its successor. Always accepted. */
    @Keep
    public static boolean cancel() {
        synchronized (LOCK) {
            Pending request = get().pending;
            if (request == null) {
                return true;
            }
            // Logical retirement is immediate so Update -> Cancel -> Update never
            // waits for the worker; the stale worker's late publish is ignored
            // once the slot is freed. Physical draining happens below.
            request.cancelled = true;
            get().pending = null;
            try {
                // Best effort cleanup only: the new transfer stages fresh bytes.
                new File(new File(request.saveDirectory), request.relativePath).delete();
            } catch (Exception ignored) {
                // Best effort cleanup only.
            }
            return true;
        }
    }
}
