import java.io.InputStream;
import java.io.OutputStream;
import java.nio.file.Path;
import java.security.CodeSigner;
import java.security.MessageDigest;
import java.security.cert.Certificate;
import java.util.HashSet;
import java.util.HexFormat;
import java.util.Locale;
import java.util.Set;
import java.util.jar.JarFile;
import java.util.regex.Pattern;

/** Require every AAB payload entry to be signed by the intended release key. */
class VerifyAndroidBundleSigner {
    private static final String BASE_MANIFEST = "base/manifest/AndroidManifest.xml";
    private static final Pattern SIGNING_METADATA = Pattern.compile(
        "META-INF/(MANIFEST\\.MF|[^/]+\\.(SF|RSA|DSA|EC)|SIG-[^/]+)"
    );

    static void verify(Path bundle, String expectedFingerprint) throws Exception {
        if (expectedFingerprint == null || !expectedFingerprint.matches("[0-9a-fA-F]{64}")) {
            throw new IllegalArgumentException("Expected a 64-character signing fingerprint");
        }
        var sha256 = MessageDigest.getInstance("SHA-256");
        Set<String> entries = new HashSet<>();
        boolean manifestVerified = false;
        try (var archive = new JarFile(bundle.toFile(), true)) {
            var allEntries = archive.entries();
            while (allEntries.hasMoreElements()) {
                var entry = allEntries.nextElement();
                String name = entry.getName();
                if (!entries.add(name)) {
                    throw new SecurityException("Duplicate archive entry: " + name);
                }
                if (entry.isDirectory()
                    || SIGNING_METADATA.matcher(name.toUpperCase(Locale.ROOT)).matches()) {
                    continue;
                }
                // JarFile exposes the verified code signers only after the entire entry is read.
                try (InputStream input = archive.getInputStream(entry)) {
                    input.transferTo(OutputStream.nullOutputStream());
                }
                CodeSigner[] signers = entry.getCodeSigners();
                if (signers == null || signers.length != 1) {
                    throw new SecurityException("Expected exactly one signer for: " + name);
                }
                Certificate leaf = signers[0].getSignerCertPath().getCertificates().get(0);
                String actual = HexFormat.of().formatHex(sha256.digest(leaf.getEncoded()));
                if (!actual.equalsIgnoreCase(expectedFingerprint)) {
                    throw new SecurityException("Unexpected signing certificate for: " + name);
                }
                manifestVerified |= BASE_MANIFEST.equals(name);
            }
        }
        if (!manifestVerified) {
            throw new SecurityException("Signed Android bundle base manifest is missing");
        }
    }

    public static void main(String[] arguments) {
        if (arguments.length != 1) {
            System.err.println("Usage: java deploy/VerifyAndroidBundleSigner.java BUNDLE");
            System.exit(1);
        }
        try {
            verify(Path.of(arguments[0]), System.getenv("SIGNING_SHA256"));
            System.out.println("Android bundle payload is signed by the expected release key.");
        } catch (Exception error) {
            System.err.println("Android bundle signature check failed: " + error.getMessage());
            System.exit(1);
        }
    }
}
