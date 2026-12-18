package org.magral.microgen.update;

import android.app.Activity;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.net.Uri;
import android.provider.Settings;
import android.util.Log;
import java.io.File;
import java.io.IOException;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.net.SocketTimeoutException;
import java.net.URL;
import javax.net.ssl.HttpsURLConnection;
import java.security.MessageDigest;
import java.util.Arrays;
import javax.net.ssl.SSLException;

public final class Updater {
    private static volatile int state;
    private static volatile File verified;
    static final String APK = "microgen-verified-update.apk";
    private static final String ASSET_API =
            "https://api.github.com/repos/Magral/Microgen/releases/assets/";

    private static final class UpdateFailure extends IOException {
        final int code;
        final boolean retryable;

        UpdateFailure(int code, String message) { this(code, message, false); }

        UpdateFailure(int code, String message, boolean retryable) {
            super(message);
            this.code = code;
            this.retryable = retryable;
        }
    }

    public static synchronized void download(Activity activity, long assetId, String url, String sha, int size) {
        if (state == 1) return;
        state = 1;
        verified = null;
        new Thread(() -> {
            File source = new File(activity.getCacheDir(), "microgen-update-pending.apk");
            try {
                if (!sha.matches("[0-9a-f]{64}") || size <= 0 || size > 150 * 1024 * 1024)
                    throw new IOException("Invalid update metadata");
                MessageDigest digest = MessageDigest.getInstance("SHA-256");
                fetchAsset(assetId, url, source, size, sha, digest);
                PackageManager manager = activity.getPackageManager();
                String name = activity.getPackageName();
                PackageInfo old = manager.getPackageInfo(name, PackageManager.GET_SIGNATURES);
                PackageInfo next = manager.getPackageArchiveInfo(source.getAbsolutePath(), PackageManager.GET_SIGNATURES);
                if (next == null || !name.equals(next.packageName) || next.versionCode <= old.versionCode)
                    throw new UpdateFailure(-4, "APK package or version mismatch");
                if (!sameSignatures(old.signatures, next.signatures))
                    throw new UpdateFailure(-5, "APK signing certificate mismatch");
                File target = new File(activity.getCacheDir(), APK);
                if (!source.renameTo(target)) {
                    java.nio.file.Files.move(source.toPath(), target.toPath(), java.nio.file.StandardCopyOption.REPLACE_EXISTING);
                }
                verified = target;
                state = 2;
            } catch (Exception failure) {
                source.delete();
                state = failure instanceof UpdateFailure ? ((UpdateFailure) failure).code
                    : failure instanceof SocketTimeoutException ? -7
                    : failure instanceof SSLException ? -8 : -1;
                Log.w("MicrogenUpdater", "Update failed, code " + state + ": "
                    + failure.getClass().getSimpleName()
                    + (failure instanceof UpdateFailure ? ": " + failure.getMessage() : ""));
                for (Throwable alternate : failure.getSuppressed()) {
                    Log.w("MicrogenUpdater", "Alternate GitHub asset route also failed: "
                        + alternate.getClass().getSimpleName() + ": " + alternate.getMessage());
                }
            }
        }, "microgen-verify-update").start();
    }

    /**
     * Prefer the GitHub REST asset endpoint. The /releases/download entry point
     * has recently returned intermittent 504 responses at GitHub's edge.
     * Keep the browser URL as a verified fallback and verify bytes from either
     * route before allowing installation.
     */
    static boolean fetchAsset(long assetId, String fallbackAddress, File source, int size,
            String expectedSha, MessageDigest digest) throws IOException {
        if (assetId <= 0) throw new UpdateFailure(-1, "Invalid release asset id");
        IOException apiFailure;
        try {
            fetch(ASSET_API + assetId, source, size, digest);
            if (!matchesSha256(digest, expectedSha))
                throw new UpdateFailure(-3, "SHA-256 mismatch from GitHub asset API");
            return true;
        } catch (IOException failure) {
            apiFailure = failure;
            source.delete();
            digest.reset();
        }

        try {
            fetch(fallbackAddress, source, size, digest);
            if (!matchesSha256(digest, expectedSha))
                throw new UpdateFailure(-3, "SHA-256 mismatch from direct release URL");
            return false;
        } catch (IOException fallbackFailure) {
            fallbackFailure.addSuppressed(apiFailure);
            throw fallbackFailure;
        }
    }

    private static boolean matchesSha256(MessageDigest digest, String expected) {
        if (expected == null || !expected.matches("[0-9a-f]{64}")) return false;
        StringBuilder actual = new StringBuilder(64);
        for (byte value : digest.digest()) {
            actual.append(Character.forDigit((value >>> 4) & 15, 16));
            actual.append(Character.forDigit(value & 15, 16));
        }
        return expected.contentEquals(actual);
    }

    static void fetch(String address, File source, int size, MessageDigest digest) throws IOException {
        URL initial = new URL(address);
        if (!isTrustedInitialUrl(initial)) throw new UpdateFailure(-1, "Unexpected release URL");
        for (int attempt = 1; ; attempt++) {
            digest.reset();
            try {
                fetchOnce(initial, source, size, digest);
                return;
            } catch (IOException failure) {
                source.delete();
                if (attempt == 3 || (failure instanceof UpdateFailure && !((UpdateFailure) failure).retryable))
                    throw failure;
                try {
                    Thread.sleep(700L * attempt);
                } catch (InterruptedException interrupted) {
                    Thread.currentThread().interrupt();
                    throw new IOException("Download retry interrupted", interrupted);
                }
            }
        }
    }

    private static boolean isTrustedInitialUrl(URL url) {
        if (!isSecureGitHubUrl(url)) return false;
        if ("api.github.com".equals(url.getHost()))
            return url.getPath().matches("/repos/Magral/Microgen/releases/assets/[1-9][0-9]*");
        return "github.com".equals(url.getHost())
                && url.getPath().matches("/Magral/Microgen/releases/download/defold-[0-9]+\\.[0-9]+\\.[0-9]+/Microgen-Defold-[0-9]+\\.[0-9]+\\.[0-9]+\\.apk");
    }

    private static boolean isSecureGitHubUrl(URL url) {
        return "https".equals(url.getProtocol())
                && (url.getPort() == -1 || url.getPort() == 443)
                && url.getUserInfo() == null && url.getRef() == null;
    }

    private static boolean isAllowedDownloadUrl(URL url) {
        if (!isSecureGitHubUrl(url)) return false;
        String host = url.getHost();
        return "github.com".equals(host) || "api.github.com".equals(host)
                || "release-assets.githubusercontent.com".equals(host)
                || "objects.githubusercontent.com".equals(host)
                || "github-releases.githubusercontent.com".equals(host);
    }

    private static void fetchOnce(URL url, File source, int size, MessageDigest digest) throws IOException {
        for (int redirect = 0; redirect < 8; redirect++) {
            if (!isAllowedDownloadUrl(url)) throw new UpdateFailure(-1, "Untrusted release URL");
            HttpsURLConnection connection = (HttpsURLConnection) url.openConnection();
            connection.setInstanceFollowRedirects(false);
            connection.setUseCaches(false);
            connection.setRequestProperty("Accept", "application/octet-stream");
            connection.setRequestProperty("Accept-Encoding", "identity");
            connection.setRequestProperty("Cache-Control", "no-cache, no-store");
            connection.setRequestProperty("Pragma", "no-cache");
            connection.setRequestProperty("User-Agent", "Microgen-Android-Updater");
            if ("api.github.com".equals(url.getHost())) {
                connection.setRequestProperty("X-GitHub-Api-Version", "2026-03-10");
            }
            connection.setConnectTimeout(20000);
            connection.setReadTimeout(90000);
            try {
                int code = connection.getResponseCode();
                if (code == 301 || code == 302 || code == 303 || code == 307 || code == 308) {
                    String location = connection.getHeaderField("Location");
                    if (location == null) throw new UpdateFailure(-6, "Redirect without Location");
                    url = new URL(url, location);
                    continue;
                }
                if (code != 200) {
                    boolean retryable = code == 408 || code == 425 || code == 429 || code == 500
                            || code == 502 || code == 503 || code == 504 || code == 520
                            || code == 522 || code == 524;
                    String detail = "HTTP " + code + " from " + url.getHost();
                    String remaining = connection.getHeaderField("X-RateLimit-Remaining");
                    String reset = connection.getHeaderField("X-RateLimit-Reset");
                    String retryAfter = connection.getHeaderField("Retry-After");
                    if (remaining != null) detail += " (rate-limit remaining " + remaining + ")";
                    if (reset != null) detail += " (rate-limit reset " + reset + ")";
                    if (retryAfter != null) detail += " (retry after " + retryAfter + "s)";
                    throw new UpdateFailure(-6, detail, retryable);
                }
                try (InputStream input = connection.getInputStream(); FileOutputStream output = new FileOutputStream(source)) {
                    byte[] buffer = new byte[65536];
                    int total = 0;
                    int count;
                    while ((count = input.read(buffer)) != -1) {
                        total += count;
                        if (total > size) throw new UpdateFailure(-2, "APK exceeds expected size");
                        output.write(buffer, 0, count);
                        digest.update(buffer, 0, count);
                    }
                    if (total != size) throw new UpdateFailure(-2, "Incomplete APK", true);
                }
                return;
            } finally {
                connection.disconnect();
            }
        }
        throw new UpdateFailure(-6, "Too many redirects");
    }

    private static boolean sameSignatures(Signature[] a, Signature[] b) {
        if (a == null || b == null || a.length == 0 || a.length != b.length) return false;
        return Arrays.asList(a).containsAll(Arrays.asList(b));
    }

    /** Уважаем системную настройку тактильного отклика, без разрешения VIBRATE. */
    public static int haptic(final Activity activity) {
        activity.runOnUiThread(new Runnable() {
            @Override public void run() {
                if (activity.hasWindowFocus() && !activity.isFinishing()) {
                    activity.getWindow().getDecorView().performHapticFeedback(
                            android.view.HapticFeedbackConstants.KEYBOARD_TAP);
                }
            }
        });
        return 0;
    }

    public static int status(Activity activity) { return state; }

    public static int install(Activity activity) {
        if (verified == null || !verified.isFile()) return -1;
        if (!activity.getPackageManager().canRequestPackageInstalls()) return 3;
        Uri uri = Uri.parse("content://" + activity.getPackageName() + ".updates/" + APK);
        Intent intent = new Intent(Intent.ACTION_VIEW);
        intent.setDataAndType(uri, "application/vnd.android.package-archive");
        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
        activity.runOnUiThread(() -> {
            try { activity.startActivity(intent); }
            catch (RuntimeException unavailable) { state = -1; }
        });
        return 2;
    }

    public static int allow(Activity activity) {
        Intent intent = new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:" + activity.getPackageName()));
        activity.runOnUiThread(() -> {
            try { activity.startActivity(intent); }
            catch (RuntimeException unavailable) { state = -1; }
        });
        return 3;
    }
}
