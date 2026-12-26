package local.silt;

import android.app.usage.UsageStats;
import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.drawable.Drawable;
import android.media.ThumbnailUtils;
import android.os.IBinder;
import android.os.Looper;
import android.provider.Settings;
import android.system.ErrnoException;
import android.system.Os;
import android.system.OsConstants;
import android.system.StructStat;
import android.util.Size;
import java.io.*;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * The part of Silt that runs on the phone, started over USB and gone when the cable is pulled. It is never installed.
 * It measures, compares and moves. It decides nothing: Silt on the Mac checks every path before it is sent here.
 * Fields are separated by tabs and records by a zero byte, because file names may hold anything else. A tab never appears before the path.
 */
public final class Helper {
    static final String HOME = "/storage/emulated/0", TRASH = HOME + "/.Silt/trash/";
    static final OutputStream out = new BufferedOutputStream(new FileOutputStream(FileDescriptor.out), 1 << 16);

    static void put(String s) throws IOException { byte[] b = (s + "\0").getBytes(StandardCharsets.UTF_8); synchronized (out) { out.write(b); } }
    static void flush() throws IOException { synchronized (out) { out.flush(); } }

    public static void main(String[] a) {
        int code = 0;
        try {
            // The file that holds this program has done its job once it runs.
            new File(System.getenv("CLASSPATH")).delete();
            switch (a[0]) {
                case "walk": walk(Arrays.asList(a).subList(1, a.length)); break;
                case "apps": apps(); break;
                case "apks": apks(); break;
                case "hash": hash(a[1].equals("edges")); break;
                case "stat": for (String p : input()) { StructStat s = lstat(p); put(s == null ? "-" : s.st_dev + "\t" + s.st_ino); } break;
                case "move": move(); break;
                case "delete": delete(); break;
                case "serve": serve(); break;
                default: code = 2;
            }
            // Says that the answer is whole. Without it, the cable may have come out half way.
            if (code == 0) put("end");
            flush();
        } catch (Throwable t) { t.printStackTrace(); code = 1; }
        System.exit(code);
    }

    static List<String> input() throws IOException {
        ByteArrayOutputStream b = new ByteArrayOutputStream(); byte[] buf = new byte[65536]; int n;
        while ((n = System.in.read(buf)) > 0) b.write(buf, 0, n);
        List<String> l = new ArrayList<>(Arrays.asList(new String(b.toByteArray(), StandardCharsets.UTF_8).split("\0", -1)));
        l.remove(l.size() - 1);
        return l;
    }
    static StructStat lstat(String p) { try { return Os.lstat(p); } catch (ErrnoException e) { return null; } }

    // Measuring

    /** Prints every folder and file under HOME except the folders named. */
    static void walk(List<String> skip) throws Exception {
        Set<String> leave = new HashSet<>(skip);
        ExecutorService pool = Executors.newFixedThreadPool(8);
        AtomicInteger open = new AtomicInteger(1); CountDownLatch done = new CountDownLatch(1);
        StructStat top = Os.lstat(HOME);
        put("r\t" + top.st_dev);
        class Job implements Runnable {
            final String rel; Job(String r) { rel = r; }
            public void run() {
                try {
                    String dir = rel.isEmpty() ? HOME : HOME + "/" + rel;
                    String[] names = new File(dir).list();
                    if (names == null) { put("x\t" + rel); return; }
                    StringBuilder sb = new StringBuilder(); List<String> down = new ArrayList<>();
                    for (String n : names) {
                        String r = rel.isEmpty() ? n : rel + "/" + n; StructStat s = lstat(HOME + "/" + r);
                        if (s == null) continue;
                        boolean d = OsConstants.S_ISDIR(s.st_mode);
                        if (!d && !OsConstants.S_ISREG(s.st_mode)) continue;
                        if (d && leave.contains(r)) continue;
                        sb.append(d ? "d\t" : "f\t").append(s.st_ino).append('\t').append(s.st_blocks * 512).append('\t').append(s.st_size).append('\t').append(s.st_mtime).append('\t').append(r).append('\0');
                        if (d) down.add(r);
                    }
                    byte[] b = sb.toString().getBytes(StandardCharsets.UTF_8);
                    synchronized (out) { out.write(b); }
                    open.addAndGet(down.size());
                    for (String r : down) pool.execute(new Job(r));
                } catch (IOException e) { System.exit(1); } finally { if (open.decrementAndGet() == 0) done.countDown(); }
            }
        }
        pool.execute(new Job("")); done.await();
    }

    /** SHA-256 of each file, or of its first and last 64 KB. "-" when it can't be read. */
    static void hash(boolean edges) throws Exception {
        List<String> files = input(); ExecutorService pool = Executors.newFixedThreadPool(edges ? 6 : 3); List<Future<String>> all = new ArrayList<>();
        for (String f : files) all.add(pool.submit(() -> {
            try (RandomAccessFile r = new RandomAccessFile(f, "r")) {
                MessageDigest m = MessageDigest.getInstance("SHA-256"); byte[] buf = new byte[edges ? 65536 : 1 << 20]; long size = r.length(), seen = 0; int n;
                if (edges) {
                    if (size >= buf.length) { r.readFully(buf); m.update(buf); r.seek(size - buf.length); r.readFully(buf); m.update(buf); } else { byte[] s = new byte[(int) size]; r.readFully(s); m.update(s); }
                } else { while ((n = r.read(buf)) > 0) { m.update(buf, 0, n); seen += n; } if (seen != size) return "-"; }
                StringBuilder s = new StringBuilder(); for (byte b : m.digest()) s.append(String.format("%02x", b)); return s.toString();
            } catch (IOException e) { return "-"; }
        }));
        for (Future<String> f : all) { put(f.get()); flush(); }
    }

    // Moving

    /** Records of from, to, inode, length and change time. Length -1 means a folder, -2 means only the inode counts. Renames only: it never copies and never overwrites. */
    static void move() throws Exception {
        List<String> in = input();
        for (int k = 0; k + 4 < in.size(); k += 5) {
            String from = in.get(k), to = in.get(k + 1); long ino = Long.parseLong(in.get(k + 2)), len = Long.parseLong(in.get(k + 3)), at = Long.parseLong(in.get(k + 4));
            put(one(from, to, ino, len, at)); flush();
        }
    }
    static String one(String from, String to, long ino, long len, long at) {
        try {
            // One end of every move is Silt's own trash, and nothing leaves the shared storage.
            if (!from.startsWith(HOME + "/") || !to.startsWith(HOME + "/") || from.startsWith(TRASH) == to.startsWith(TRASH)) return "outside";
            for (String p : new String[]{from, to}) for (String c : p.split("/")) if (c.equals("..") || c.equals(".")) return "outside";
            StructStat s = lstat(from);
            if (s == null) return "gone";
            boolean dir = OsConstants.S_ISDIR(s.st_mode);
            if (s.st_ino != ino || (len == -1 && !dir) || (len >= 0 && (dir || s.st_size != len || s.st_mtime != at))) return "changed";
            File parent = new File(to).getParentFile();
            if (!parent.isDirectory() && !parent.mkdirs()) return "failed";
            if (lstat(to) != null) return "taken";
            Os.rename(from, to);
            StructStat n = lstat(to);
            if (n == null || lstat(from) != null) return "failed";
            if (from.startsWith(TRASH)) new File(from).getParentFile().delete();
            return "ok\t" + n.st_ino;
        } catch (ErrnoException e) { return "failed"; }
    }

    /** Deletes for good, but only things inside Silt's own trash. */
    static void delete() throws Exception {
        for (String p : input()) {
            String rest = p.startsWith(TRASH) ? p.substring(TRASH.length()) : "";
            boolean fine = rest.split("/").length == 2 && !Arrays.asList(rest.split("/")).contains("..") && !Arrays.asList(rest.split("/")).contains(".");
            boolean ok = fine && wipe(new File(p));
            if (ok) new File(p).getParentFile().delete();
            put(ok ? "ok" : "failed"); flush();
        }
    }
    static boolean wipe(File f) {
        StructStat s = lstat(f.getPath());
        if (s == null) return true;
        if (OsConstants.S_ISDIR(s.st_mode)) { File[] l = f.listFiles(); if (l != null) for (File c : l) wipe(c); }
        return f.delete();
    }

    // Apps

    static Context context;
    static Context context() throws Exception {
        if (context == null) {
            if (Looper.getMainLooper() == null) Looper.prepareMainLooper();
            Class<?> t = Class.forName("android.app.ActivityThread"); Object thread = t.getMethod("systemMain").invoke(null);
            context = (Context) t.getMethod("getSystemContext").invoke(thread);
        }
        return context;
    }
    static Object service(String name, String type) throws Exception {
        IBinder b = (IBinder) Class.forName("android.os.ServiceManager").getMethod("getService", String.class).invoke(null, name);
        return Class.forName(type + "$Stub").getMethod("asInterface", IBinder.class).invoke(null, b);
    }
    static Method method(Object o, String name) { for (Method m : o.getClass().getMethods()) if (m.getName().equals(name)) return m; throw new IllegalStateException(name); }
    static String clean(CharSequence s) { return s == null ? "" : s.toString().replaceAll("[\\t\\n\\r\\x00]+", " ").trim(); }

    static void apps() throws Exception {
        PackageManager pm = context().getPackageManager(); String me = "com.android.shell"; long now = System.currentTimeMillis();
        Object usage = service("usagestats", "android.app.usage.IUsageStatsManager"), storage = service("storagestats", "android.app.usage.IStorageStatsManager");
        Method query = method(usage, "queryUsageStats"), measure = method(storage, "queryStatsForPackage"), launched = null;
        try { launched = UsageStats.class.getMethod("getAppLaunchCount"); } catch (NoSuchMethodException e) { }
        Map<String, long[]> used = new HashMap<>(); long since = now;
        for (int span = 3; span >= 0; span--) {
            Object slice = query.invoke(usage, span, 0L, now, me, 0);
            if (slice == null) continue;
            @SuppressWarnings("unchecked") List<UsageStats> list = (List<UsageStats>) slice.getClass().getMethod("getList").invoke(slice);
            for (UsageStats u : list) {
                if (u.getFirstTimeStamp() > 0) since = Math.min(since, u.getFirstTimeStamp());
                long[] v = used.computeIfAbsent(u.getPackageName(), k -> new long[3]);
                if (u.getTotalTimeInForeground() > 0) v[0] = Math.max(v[0], u.getLastTimeUsed());
                // Years hold everything the shorter spans do.
                if (span == 3) { v[1] += u.getTotalTimeInForeground(); if (launched != null) v[2] += (Integer) launched.invoke(u); }
            }
        }
        put("since\t" + since / 1000);

        StringBuilder needed = new StringBuilder();
        for (String k : new String[]{"enabled_input_methods", "enabled_accessibility_services", "enabled_notification_listeners", "default_input_method", "autofill_service", "sms_default_application"}) needed.append(secure(k)).append(':');
        Set<String> working = new HashSet<>(); for (String w : needed.toString().split(":")) working.add(w.split("/")[0]);
        try {
            Object policy = service("device_policy", "android.app.admin.IDevicePolicyManager");
            @SuppressWarnings("unchecked") List<android.content.ComponentName> l = (List<android.content.ComponentName>) method(policy, "getActiveAdmins").invoke(policy, 0);
            if (l != null) for (android.content.ComponentName c : l) working.add("!" + c.getPackageName());
        } catch (Exception e) { }
        android.content.pm.ResolveInfo home = pm.resolveActivity(new android.content.Intent("android.intent.action.MAIN").addCategory("android.intent.category.HOME"), 0);
        if (home != null) working.add(home.activityInfo.packageName);

        ExecutorService pool = Executors.newFixedThreadPool(8); List<Future<?>> all = new ArrayList<>();
        for (PackageInfo p : pm.getInstalledPackages(0)) all.add(pool.submit(() -> {
            ApplicationInfo i = p.applicationInfo; long code = 0, data = 0, cache = 0;
            try {
                Object s = measure.getParameterCount() == 4 ? measure.invoke(storage, null, p.packageName, 0, me) : null;
                code = (Long) s.getClass().getMethod("getAppBytes").invoke(s); data = (Long) s.getClass().getMethod("getDataBytes").invoke(s); cache = (Long) s.getClass().getMethod("getCacheBytes").invoke(s);
            } catch (Exception e) { }
            long[] u = used.getOrDefault(p.packageName, new long[3]);
            String role = working.contains("!" + p.packageName) ? "admin" : working.contains(p.packageName) ? "working" : "";
            boolean opens = pm.getLaunchIntentForPackage(p.packageName) != null;
            put("a\t" + p.packageName + "\t" + ((i.flags & ApplicationInfo.FLAG_SYSTEM) != 0 ? 1 : 0) + "\t" + code + "\t" + data + "\t" + cache + "\t" + p.firstInstallTime / 1000 + "\t" + p.lastUpdateTime / 1000 + "\t" + u[0] / 1000 + "\t" + u[1] / 60000 + "\t" + u[2] + "\t" + role + "\t" + (opens ? 1 : 0) + "\t" + clean(i.loadLabel(pm)));
            return null;
        }));
        for (Future<?> f : all) f.get();
    }
    static String secure(String key) {
        try {
            Process p = new ProcessBuilder("settings", "get", "secure", key).start();
            String s = new BufferedReader(new InputStreamReader(p.getInputStream())).readLine(); return s == null || s.equals("null") ? "" : s;
        } catch (IOException e) { return ""; }
    }

    /** The package inside each app installer. */
    static void apks() throws Exception {
        PackageManager pm = context().getPackageManager();
        for (String f : input()) { PackageInfo p = null; try { p = pm.getPackageArchiveInfo(f, 0); } catch (Exception e) { } put(p == null ? "-" : p.packageName); }
    }

    // Pictures

    /** Answers requests until the cable is pulled. Each answer is the request's number, a length and a picture. */
    static void serve() throws Exception {
        PackageManager pm = context().getPackageManager();
        // The newest request goes first, because that is what is on the screen now.
        ExecutorService pool = new ThreadPoolExecutor(6, 6, 1, TimeUnit.MINUTES, new LinkedBlockingDeque<Runnable>() { @Override public boolean offer(Runnable r) { return offerFirst(r); } });
        DataOutputStream d = new DataOutputStream(out);
        InputStream in = new BufferedInputStream(System.in); ByteArrayOutputStream line = new ByteArrayOutputStream(); int c;
        while ((c = in.read()) >= 0) {
            if (c != 0) { line.write(c); continue; }
            String[] r = new String(line.toByteArray(), StandardCharsets.UTF_8).split("\t", 3); line.reset();
            pool.execute(() -> {
                byte[] b = new byte[0];
                try {
                    Bitmap m = null; boolean icon = r[1].equals("icon");
                    if (icon) { Drawable i = pm.getApplicationIcon(r[2]); m = Bitmap.createBitmap(96, 96, Bitmap.Config.ARGB_8888); i.setBounds(0, 0, 96, 96); i.draw(new Canvas(m)); }
                    else if (r[1].equals("video")) m = ThumbnailUtils.createVideoThumbnail(new File(r[2]), new Size(360, 360), null);
                    else m = ThumbnailUtils.createImageThumbnail(new File(r[2]), new Size(360, 360), null);
                    if (m.getConfig() == Bitmap.Config.HARDWARE) m = m.copy(Bitmap.Config.ARGB_8888, false);
                    ByteArrayOutputStream o = new ByteArrayOutputStream(); m.compress(icon ? Bitmap.CompressFormat.PNG : Bitmap.CompressFormat.JPEG, 80, o); b = o.toByteArray();
                } catch (Throwable t) { }
                try { synchronized (out) { d.writeInt(Integer.parseInt(r[0])); d.writeInt(b.length); d.write(b); d.flush(); } } catch (IOException e) { System.exit(0); }
            });
        }
        System.exit(0);
    }
}
