package org.magral.microgen.update;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.net.URL;
import java.net.URLConnection;
import java.net.URLStreamHandler;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.security.cert.Certificate;
import java.util.ArrayDeque;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;
import javax.net.ssl.HttpsURLConnection;

public final class UpdaterDownloadTest {
    private static final String RELEASE =
            "https://github.com/Magral/Microgen/releases/download/defold-1.5.16/Microgen-Defold-1.5.16.apk";
    private static final long ASSET_ID = 813147662L;
    private static final byte[] APK = {1, 2, 3, 4, 5};
    private static final ArrayDeque<Reply> replies = new ArrayDeque<>();

    private record Reply(int code, byte[] body, String location) {}

    public static void main(String[] args) throws Exception {
        URL.setURLStreamHandlerFactory(protocol -> new URLStreamHandler() {
            @Override
            protected URLConnection openConnection(URL url) {
                return new HttpsURLConnection(url) {
                    private final Reply reply = replies.removeFirst();
                    private final Map<String, String> headers = new HashMap<>();

                    @Override public void setRequestProperty(String key, String value) { headers.put(key, value); }
                    @Override public String getRequestProperty(String key) { return headers.get(key); }
                    @Override public int getResponseCode() {
                        if ("api.github.com".equals(url.getHost())
                                && (!"application/octet-stream".equals(headers.get("Accept"))
                                || !"2026-03-10".equals(headers.get("X-GitHub-Api-Version"))))
                            throw new AssertionError("Asset API must use binary Accept and the current REST API version");
                        return reply.code();
                    }
                    @Override public String getHeaderField(String name) {
                        return "Location".equals(name) ? reply.location() : null;
                    }
                    @Override public ByteArrayInputStream getInputStream() { return new ByteArrayInputStream(reply.body()); }
                    @Override public void disconnect() {}
                    @Override public boolean usingProxy() { return false; }
                    @Override public void connect() {}
                    @Override public String getCipherSuite() { return ""; }
                    @Override public Certificate[] getLocalCertificates() { return null; }
                    @Override public Certificate[] getServerCertificates() { return null; }
                };
            }
        });

        Path file = Files.createTempFile("microgen-update-test", ".apk");
        try {
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            String expectedSha = hex(MessageDigest.getInstance("SHA-256").digest(APK));

            replies.add(new Reply(302, null, "https://release-assets.githubusercontent.com/api.apk?token=fresh"));
            replies.add(new Reply(200, APK, null));
            Updater.fetchAsset(ASSET_ID, RELEASE, file.toFile(), APK.length, expectedSha, digest);
            assertFile(file, expectedSha, "API redirect must download and verify the APK");

            replies.add(new Reply(200, APK, null));
            Updater.fetchAsset(ASSET_ID, RELEASE, file.toFile(), APK.length, expectedSha, digest);
            assertFile(file, expectedSha, "Direct API response must be accepted");

            for (int i = 0; i < 3; i++) replies.add(new Reply(504, null, null));
            replies.add(new Reply(302, null, "https://release-assets.githubusercontent.com/fallback.apk?token=fresh"));
            replies.add(new Reply(200, APK, null));
            Updater.fetchAsset(ASSET_ID, RELEASE, file.toFile(), APK.length, expectedSha, digest);
            assertFile(file, expectedSha, "Direct release URL must remain a verified fallback");

            replies.add(new Reply(200, new byte[] {5, 4, 3, 2, 1}, null));
            replies.add(new Reply(302, null, "https://release-assets.githubusercontent.com/correct.apk?token=fresh"));
            replies.add(new Reply(200, APK, null));
            Updater.fetchAsset(ASSET_ID, RELEASE, file.toFile(), APK.length, expectedSha, digest);
            assertFile(file, expectedSha, "Checksum mismatch must retry through the alternate route");

            byte[] expected = MessageDigest.getInstance("SHA-256").digest(APK);
            replies.add(new Reply(302, null, "https://release-assets.githubusercontent.com/first.apk"));
            replies.add(new Reply(200, new byte[] {1, 2}, null));
            replies.add(new Reply(503, null, null));
            replies.add(new Reply(302, null, "https://release-assets.githubusercontent.com/fresh.apk"));
            replies.add(new Reply(200, APK, null));
            Updater.fetch(RELEASE, file.toFile(), APK.length, digest);
            if (!replies.isEmpty() || !Arrays.equals(Files.readAllBytes(file), APK)
                    || !MessageDigest.isEqual(expected, digest.digest()))
                throw new AssertionError("Retry must replace partial file and reset SHA-256");

            replies.add(new Reply(200, new byte[] {1, 2, 3, 4, 5, 6}, null));
            expectFailure(file, digest, "APK exceeds expected size");
            replies.add(new Reply(302, null, "https://example.invalid/update.apk"));
            expectFailure(file, digest, "Untrusted release URL");
            for (int i = 0; i < 3; i++) replies.add(new Reply(200, new byte[] {1}, null));
            expectFailure(file, digest, "Incomplete APK");

            try {
                Updater.fetchAsset(0, RELEASE, file.toFile(), APK.length, expectedSha, digest);
                throw new AssertionError("Invalid asset id must be rejected");
            } catch (IOException failure) {
                if (!"Invalid release asset id".equals(failure.getMessage())) throw failure;
            }
            if (!replies.isEmpty()) throw new AssertionError("Unused HTTP responses");
            System.out.println("MICROGEN ANDROID UPDATE API/FALLBACK READY");
        } finally {
            Files.deleteIfExists(file);
        }
    }

    private static String hex(byte[] bytes) {
        StringBuilder value = new StringBuilder(bytes.length * 2);
        for (byte item : bytes) {
            value.append(Character.forDigit((item >>> 4) & 15, 16));
            value.append(Character.forDigit(item & 15, 16));
        }
        return value.toString();
    }

    private static void assertFile(Path file, String expectedSha, String message) throws Exception {
        byte[] content = Files.readAllBytes(file);
        if (content.length != APK.length || !Arrays.equals(content, APK)
                || !expectedSha.equals(hex(MessageDigest.getInstance("SHA-256").digest(content))))
            throw new AssertionError(message);
    }

    private static void expectFailure(Path file, MessageDigest digest, String message) throws IOException {
        try {
            Updater.fetch(RELEASE, file.toFile(), APK.length, digest);
            throw new AssertionError("Expected failure: " + message);
        } catch (IOException failure) {
            if (!message.equals(failure.getMessage())) throw failure;
            if (Files.exists(file)) throw new AssertionError("Unverified file was left on disk");
        }
    }
}
