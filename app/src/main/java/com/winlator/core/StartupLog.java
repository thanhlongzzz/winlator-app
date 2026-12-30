package com.winlator.core;

import android.content.Context;
import android.util.Log;

import java.io.BufferedWriter;
import java.io.File;
import java.io.FileWriter;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;

/**
 * Appends container startup stages to Download/WinlatorMT5-startup.log
 * so a container stuck on "Starting up..." can be diagnosed from the file
 * manager without adb. The preloader only closes when the first renderable
 * guest window maps, so the last line in this log names the stuck stage.
 */
public abstract class StartupLog {
    private static File logFile;
    private static BufferedWriter writer;
    private static final java.util.ArrayDeque<String> tail = new java.util.ArrayDeque<>();

    public static synchronized void init(Context context) {
        closeWriter();
        try {
            // Public Download folder: Android/data is blocked by scoped
            // storage on modern Android, Download stays readable.
            File dir = new File(AppUtils.DIRECTORY_DOWNLOADS);
            if (!dir.isDirectory()) dir = context.getExternalFilesDir(null);
            if (dir == null) dir = context.getFilesDir();
            logFile = new File(dir, "WinlatorMT5-startup.log");
            if (logFile.length() > 512_000L) logFile.delete();
            writer = new BufferedWriter(new FileWriter(logFile, true));
        }
        catch (Exception e) {
            logFile = null;
            writer = null;
        }
        write("=== container start, package=" + context.getPackageName() + " ===");
    }

    public static synchronized void write(String message) {
        Log.i("StartupLog", message);
        tail.addLast(message);
        while (tail.size() > 12) tail.removeFirst();
        if (writer == null) return;
        try {
            String timestamp = new SimpleDateFormat("HH:mm:ss.SSS", Locale.US).format(new Date());
            writer.write(timestamp + " " + message + "\n");
            writer.flush();
        }
        catch (Exception ignored) {
            closeWriter();
        }
    }

    private static void closeWriter() {
        if (writer != null) {
            try {
                writer.close();
            }
            catch (Exception ignored) {}
            writer = null;
        }
    }

    public static synchronized String tailText() {
        return String.join("\n", tail);
    }
}
