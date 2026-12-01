package org.magral.microgen.update;

import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;

/** Live regression pinned to the published stable asset; update on next stable release. */
public final class UpdaterLiveDownloadTest {
    private static final String RELEASE =
            "https://github.com/Magral/Microgen/releases/download/defold-1.5.16/Microgen-Defold-1.5.16.apk";
    private static final long ASSET_ID = 813147662L;
    private static final int SIZE = 10179966;
    private static final String SHA256 = "edf62555f30e7442a9bbac43310ba2d6e0cecaab66e0f0635345adffb0def9be";

    public static void main(String[] args) throws Exception {
        Path file = Files.createTempFile("microgen-live-update", ".apk");
        try {
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            Updater.fetch("https://api.github.com/repos/Magral/Microgen/releases/assets/" + ASSET_ID,
                    file.toFile(), SIZE, digest, System.getenv("GITHUB_TOKEN"));
            StringBuilder actual = new StringBuilder(64);
            for (byte value : digest.digest()) {
                actual.append(Character.forDigit((value >>> 4) & 15, 16));
                actual.append(Character.forDigit(value & 15, 16));
            }
            if (Files.size(file) != SIZE || !SHA256.contentEquals(actual))
                throw new AssertionError("Live GitHub asset API size or SHA-256 mismatch");
            System.out.println("MICROGEN ANDROID UPDATE LIVE API ROUTE READY bytes=" + SIZE
                    + " asset_id=" + ASSET_ID);
        } finally {
            Files.deleteIfExists(file);
        }
    }
}
