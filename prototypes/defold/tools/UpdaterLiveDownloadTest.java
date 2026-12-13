package org.magral.microgen.update;

import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;

/** Live regression pinned to the published stable asset; update on next stable release. */
public final class UpdaterLiveDownloadTest {
    private static final String RELEASE =
            "https://github.com/Magral/Microgen/releases/download/defold-1.5.24/Microgen-Defold-1.5.24.apk";
    private static final long ASSET_ID = 862687822L;
    private static final int SIZE = 10507646;
    private static final String SHA256 = "647333e3deaa2fde4c85319930c6f1c5df4d6fc4e13f3f15fa9e3db467cedd58";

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
