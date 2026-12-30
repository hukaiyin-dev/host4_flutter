package com.host4.libretro;

import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.os.Process;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

final class BundledCore {
    private BundledCore() {}

    static File resolve(Context context, String core) throws IOException {
        if (core == null || !core.matches("[a-z0-9_]+")) {
            throw new IOException("Invalid Android core identifier: " + core);
        }
        String filename = "lib" + core + "_libretro.so";
        ApplicationInfo app = context.getApplicationInfo();
        File installed = new File(app.nativeLibraryDir, filename);
        if (installed.isFile()) return installed;

        // dlopen needs a file path even when Android keeps the core inside the APK.
        List<String> apks = new ArrayList<>();
        apks.add(app.sourceDir);
        if (app.splitSourceDirs != null) Collections.addAll(apks, app.splitSourceDirs);
        String abi = Process.is64Bit() ? "arm64-v8a" : "armeabi-v7a";
        for (String apkPath : apks) {
            try (ZipFile apk = new ZipFile(apkPath)) {
                ZipEntry entry = apk.getEntry("lib/" + abi + "/" + filename);
                if (entry == null) continue;
                File directory = new File(context.getCodeCacheDir(),
                        "host4-cores/" + Long.toHexString(entry.getCrc()));
                if (!directory.isDirectory() && !directory.mkdirs() && !directory.isDirectory()) {
                    throw new IOException("Cannot create core directory " + directory);
                }
                File target = new File(directory, filename);
                if (target.isFile() && target.length() == entry.getSize()) return target;
                File temp = File.createTempFile("core-", ".tmp", directory);
                try {
                    try (InputStream in = apk.getInputStream(entry);
                         FileOutputStream out = new FileOutputStream(temp)) {
                        byte[] buffer = new byte[65536];
                        int count;
                        while ((count = in.read(buffer)) != -1) out.write(buffer, 0, count);
                    }
                    if (temp.length() != entry.getSize() || !temp.setReadOnly() || !temp.renameTo(target)) {
                        throw new IOException("Cannot install bundled core " + filename);
                    }
                    return target;
                } finally {
                    if (temp.exists()) temp.delete();
                }
            }
        }
        // Only the host imports verified cores into its private, non-backed-up directory.
        File external = new File(context.getNoBackupFilesDir(), "libretro-cores/" + filename);
        if (external.isFile() && external.length() > 0) return external;
        throw new IOException("Android install is missing core " + filename);
    }
}
