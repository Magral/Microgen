package org.magral.microgen.update;

import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;

/** Live regression pinned to the published stable asset; update on next stable release. */
public final class UpdaterLiveDownloadTest {
    private static final String RELEASE =
            "https://github.com/Magral/Microgen/releases/download/defold-1.5.29/Microgen-Defold-1.5.29.apk";
    private static final long ASSET_ID = 902344117L;
    private static final int SIZE = 10704254;
    private static final String SHA256 = "8aa1f2e9da2f29b072eb5ce2a1d68cd38a7d447f87df88ccc4246b5e78ad1f5c";

    public static void main(String[] args) throws Exception {
        Path file = Files.createTempFile("microgen-live-update", ".apk");
        try {
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            boolean apiRoute=Updater.fetchAsset(ASSET_ID,RELEASE,file.toFile(),SIZE,SHA256,digest);
            if (Files.size(file) != SIZE)
                throw new AssertionError("Live GitHub update asset size mismatch");
            System.out.println("MICROGEN ANDROID UPDATE LIVE ROUTE READY bytes=" + SIZE
                    + " asset_id=" + ASSET_ID + " route=" + (apiRoute ? "api" : "cdn-fallback"));
        } finally {
            Files.deleteIfExists(file);
        }
    }
}
