import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.Signature;
import android.os.IBinder;
import java.lang.reflect.*;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.*;

/** Local root-only Binder adapter. No process, UID, data, network or install API. */
public final class TelemetryControl {
    private static final Set<String> ALLOWED = new HashSet<>(Arrays.asList(
        "com.mobiletools.systemhelper", "com.oppo.ctautoregist", "com.coloros.regservice",
        "com.oplus.olc", "com.xiaomi.registration", "com.miui.dmregservice",
        "com.xiaomi.security.onetrack", "com.miui.misightservice", "com.miui.analytics",
        "com.vivo.devicereg", "com.huawei.android.UEInfoCheck", "com.huawei.android.AutoRegSms",
        "com.huawei.regservice", "com.hihonor.android.UEInfoCheck", "com.hihonor.android.AutoRegSms",
        "com.hihonor.regservice", "com.meizu.regservice", "cn.nubia.register"));
    private static Object pm, um;

    private static Object service(String name, String stub) throws Exception {
        Class<?> sm = Class.forName("android.os.ServiceManager");
        IBinder binder = (IBinder) sm.getMethod("getService", String.class).invoke(null, name);
        if (binder == null) throw new IllegalStateException("Service unavailable: " + name);
        return Class.forName(stub).getMethod("asInterface", IBinder.class).invoke(null, binder);
    }
    private static Object call(Object obj, String name, Class<?>[] types, Object... args) throws Exception {
        // Use the public Binder interface rather than a possibly private Proxy implementation.
        Class<?> iface = Class.forName(obj == pm ? "android.content.pm.IPackageManager" : "android.os.IUserManager");
        return iface.getMethod(name, types).invoke(obj, args);
    }
    private static Object packageCall(String name, String pkg, long flags, int user) throws Exception {
        try {
            return call(pm, name, new Class<?>[]{String.class, long.class, int.class}, pkg, flags, user);
        } catch (NoSuchMethodException oldApi) {
            return call(pm, name, new Class<?>[]{String.class, int.class, int.class}, pkg, (int) flags, user);
        }
    }
    private static String digest(byte[] bytes) throws Exception {
        StringBuilder out = new StringBuilder();
        for (byte b : MessageDigest.getInstance("SHA-256").digest(bytes)) out.append(String.format(Locale.ROOT, "%02x", b & 255));
        return out.toString();
    }
    private static String[] inspect(String pkg, int user) throws Exception {
        int serial = (Integer) call(um, "getUserSerialNumber", new Class<?>[]{int.class}, user);
        if (serial < 0) throw new IllegalStateException("Unknown user serial");
        long flags = 0x2000L | 0x08000000L; // MATCH_UNINSTALLED_PACKAGES | GET_SIGNING_CERTIFICATES
        PackageInfo info = (PackageInfo) packageCall("getPackageInfo", pkg, flags, user);
        if (info == null || info.applicationInfo == null) throw new IllegalStateException("Package unknown for this user");
        ApplicationInfo app = info.applicationInfo;
        boolean installed = (app.flags & 0x00800000) != 0; // FLAG_INSTALLED (per-user)
        boolean hidden = (Boolean) call(pm, "getApplicationHiddenSettingAsUser", new Class<?>[]{String.class, int.class}, pkg, user);
        int enabled = (Integer) call(pm, "getApplicationEnabledSetting", new Class<?>[]{String.class, int.class}, pkg, user);
        if (enabled < 0 || enabled > 4 || app.sourceDir == null || info.signingInfo == null)
            throw new IllegalStateException("Incomplete package identity/state");
        Signature[] signatures = info.signingInfo.getApkContentsSigners();
        if (signatures == null || signatures.length == 0) throw new IllegalStateException("No signing identity");
        List<String> signers = new ArrayList<>();
        for (Signature signature : signatures) signers.add(digest(signature.toByteArray()));
        Collections.sort(signers);
        String identity = digest((pkg + "\n" + info.getLongVersionCode() + "\n" + app.sourceDir + "\n"
            + info.lastUpdateTime + "\n" + signers.toString() + "\n" + app.uid)
            .getBytes(StandardCharsets.UTF_8));
        return new String[]{Integer.toString(serial), installed ? "1" : "0", hidden ? "1" : "0",
            Integer.toString(enabled), identity, Integer.toString(app.uid), (app.flags & 1) != 0 ? "1" : "0",
            Long.toString(info.getLongVersionCode())};
    }
    public static void main(String[] args) {
        try {
            if (android.os.Process.myUid() != 0) throw new SecurityException("Root is required");
            if (args.length != 3 && args.length != 7 && args.length != 8) throw new IllegalArgumentException("inspect PACKAGE USER | set PACKAGE USER STATE SERIAL IDENTITY EXPECTED_STATE");
            String command = args[0], pkg = args[1];
            if (!ALLOWED.contains(pkg)) throw new SecurityException("Package is outside the exact allowlist");
            int user = Integer.parseInt(args[2]);
            if (user < 0) throw new IllegalArgumentException("Invalid user");
            pm = service("package", "android.content.pm.IPackageManager$Stub");
            um = service("user", "android.os.IUserManager$Stub");
            String[] before = inspect(pkg, user);
            if (command.equals("inspect") && args.length == 3) {
                System.out.println(String.join("\t", before));
                return;
            }
            if (command.equals("expect") && args.length == 8) {
                if (!before[0].equals(args[3]) || !before[4].equals(args[4]) || !before[3].equals(args[5])
                    || !before[1].equals(args[6]) || !before[2].equals(args[7]))
                    throw new SecurityException("Precondition changed; refusing package command");
                System.out.println(String.join("\t", before));
                return;
            }
            if (!command.equals("set") || args.length != 7) throw new IllegalArgumentException("Unsupported command");
            int target = Integer.parseInt(args[3]);
            if (target < 0 || target > 4) throw new IllegalArgumentException("Invalid enabled state");
            if (!before[0].equals(args[4]) || !before[4].equals(args[5]) || !before[3].equals(args[6])
                || !before[1].equals("1") || !before[2].equals("0")) throw new SecurityException("Precondition changed; refusing write");
            // DONT_KILL_APP = 1. Never fall back to a killing pm command or a UID operation.
            call(pm, "setApplicationEnabledSetting", new Class<?>[]{String.class, int.class, int.class, int.class, String.class},
                pkg, target, 1, user, null);
            String[] after = inspect(pkg, user);
            if (!after[0].equals(before[0]) || !after[4].equals(before[4]) || !after[1].equals("1")
                || !after[2].equals("0") || !after[3].equals(Integer.toString(target)))
                throw new IllegalStateException("Setter returned but readback did not match");
            System.out.println(String.join("\t", after));
        } catch (Throwable error) {
            Throwable cause = error instanceof InvocationTargetException && error.getCause() != null ? error.getCause() : error;
            System.err.println("TelemetryControl: " + cause.getClass().getSimpleName() + ": " + cause.getMessage());
            System.exit(1);
        }
    }
}
