package com.winlator.container;

import com.winlator.core.AppUtils;
import com.winlator.core.FileUtils;

import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.Locale;

/**
 * Links the MT5 data folders inside a container to a user-visible folder on
 * shared storage: Download/MT5/MQL/{Experts,Indicators,Scripts,Presets,
 * TesterSets,Files,Logs}.
 *
 * Download/MT5 itself is left alone (the user keeps the MT5 executables
 * there); only the MQL subfolder is managed. Each terminal subfolder
 * (MQL5/Experts, MQL5/Presets, ...) is replaced by a symlink to the matching
 * Download/MT5/MQL subfolder, after copying existing files out and renaming
 * the original folder to "<name>.bak-<timestamp>" so unlinking can restore
 * it. Wine follows Unix symlinks, so MT5/MetaEditor see the shared files
 * live: edit an .mq5 from Android/USB/Syncthing, compile in MetaEditor, load
 * .set presets from the shared Presets folder.
 */
public abstract class Mt5Workspace {
    /** External (shared storage) base: Download/MT5/MQL */
    public static final String EXTERNAL_BASE = AppUtils.DIRECTORY_DOWNLOADS + "/MT5/MQL";

    /** External persistent MT5 AppData folder: Download/MT5/MetaQuotes */
    public static final String EXTERNAL_METAQUOTES = AppUtils.DIRECTORY_DOWNLOADS + "/MT5/MetaQuotes";

    // Pairs of {external subfolder, path inside the terminal data folder}.
    private static final String[][] LINKS = {
        {"Experts", "MQL5/Experts"},
        {"Indicators", "MQL5/Indicators"},
        {"Scripts", "MQL5/Scripts"},
        {"Presets", "MQL5/Presets"},
        {"TesterSets", "MQL5/Profiles/Tester"},
        {"Files", "MQL5/Files"},
        {"Logs", "Logs"},
    };

    public static class Result {
        public int terminalsFound = 0;
        public int linked = 0;
        public int alreadyLinked = 0;
        public int failed = 0;
        public final List<String> messages = new ArrayList<>();

        public String summary() {
            StringBuilder sb = new StringBuilder();
            sb.append("Terminals found: ").append(terminalsFound).append('\n');
            sb.append("Folders linked: ").append(linked);
            if (alreadyLinked > 0) sb.append(" (already linked: ").append(alreadyLinked).append(')');
            if (failed > 0) sb.append("\nFailed: ").append(failed);
            sb.append("\nShared folder: Download/MT5/MQL");
            for (String message : messages) sb.append('\n').append(message);
            return sb.toString();
        }
    }

    /**
     * Finds MT5 terminal data folders in the container: the per-broker hash
     * folders under AppData/Roaming/MetaQuotes/Terminal, plus portable
     * installs (MQL5 next to terminal64.exe under Program Files).
     */
    public static List<File> findTerminalDataDirs(Container container) {
        List<File> result = new ArrayList<>();
        File driveC = new File(container.getRootDir(), ".wine/drive_c");
        File usersDir = new File(driveC, "users");
        File[] users = usersDir.listFiles();
        if (users != null) {
            for (File user : users) {
                File terminalRoot = new File(user, "AppData/Roaming/MetaQuotes/Terminal");
                File[] hashes = terminalRoot.listFiles();
                if (hashes != null) {
                    for (File hash : hashes) {
                        if (new File(hash, "MQL5").isDirectory()) result.add(hash);
                    }
                }
            }
        }
        // Portable installs: terminal64.exe with an MQL5 folder beside it.
        collectPortable(driveC, 0, result);
        return result;
    }

    private static void collectPortable(File dir, int depth, List<File> result) {
        if (depth > 3 || dir == null) return;
        if (new File(dir, "terminal64.exe").isFile() && new File(dir, "MQL5").isDirectory()
                && !result.contains(dir)) {
            result.add(dir);
            return;
        }
        File[] children = dir.listFiles();
        if (children == null) return;
        for (File child : children) {
            if (child.isDirectory() && !FileUtils.isSymlink(child)
                    && !child.getName().equalsIgnoreCase("users")
                    && !child.getName().equalsIgnoreCase("windows")) {
                collectPortable(child, depth + 1, result);
            }
        }
    }

    public static boolean isLinked(Container container) {
        for (File terminalDir : findTerminalDataDirs(container)) {
            File experts = new File(terminalDir, "MQL5/Experts");
            if (FileUtils.isSymlink(experts)
                    && EXTERNAL_BASE.equals(new File(FileUtils.readSymlink(experts)).getParent())) {
                return true;
            }
        }
        return false;
    }

    public static Result link(Container container) {
        Result result = new Result();
        List<File> terminals = findTerminalDataDirs(container);
        result.terminalsFound = terminals.size();
        if (terminals.isEmpty()) {
            result.messages.add("No MT5 terminal found in this container. "
                    + "Run MT5 once so it creates its data folder, then try again.");
            return result;
        }

        String timestamp = new SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).format(new Date());
        for (String[] pair : LINKS) {
            File external = new File(EXTERNAL_BASE, pair[0]);
            if (!external.isDirectory() && !external.mkdirs()) {
                result.failed++;
                result.messages.add("Cannot create " + external.getPath()
                        + " (storage permission?)");
                continue;
            }
            for (File terminalDir : terminals) {
                linkOne(new File(terminalDir, pair[1]), external, timestamp, result);
            }
        }

        ensureDriveM(container);
        return result;
    }

    private static void linkOne(File internal, File external, String timestamp, Result result) {
        try {
            if (FileUtils.isSymlink(internal)) {
                if (external.getAbsolutePath().equals(FileUtils.readSymlink(internal))) {
                    result.alreadyLinked++;
                }
                else {
                    FileUtils.symlink(external, internal);
                    result.linked++;
                }
                return;
            }
            if (internal.isDirectory()) {
                // Copy existing bots/presets out first (never deletes user files),
                // then park the original folder as a backup.
                if (!FileUtils.copy(internal, external)) {
                    result.failed++;
                    result.messages.add("Copy failed, left untouched: " + internal.getPath());
                    return;
                }
                File backup = new File(internal.getParentFile(),
                        internal.getName() + ".bak-" + timestamp);
                if (!internal.renameTo(backup)) {
                    result.failed++;
                    result.messages.add("Cannot back up: " + internal.getPath());
                    return;
                }
            }
            else {
                File parent = internal.getParentFile();
                if (parent != null && !parent.isDirectory()) parent.mkdirs();
            }
            FileUtils.symlink(external, internal);
            if (FileUtils.isSymlink(internal)) result.linked++;
            else {
                result.failed++;
                result.messages.add("Symlink failed: " + internal.getPath());
            }
        }
        catch (Exception e) {
            result.failed++;
            result.messages.add("Error linking " + internal.getPath() + ": " + e.getMessage());
        }
    }

    public static Result unlink(Container container) {
        Result result = new Result();
        List<File> terminals = findTerminalDataDirs(container);
        result.terminalsFound = terminals.size();
        for (File terminalDir : terminals) {
            for (String[] pair : LINKS) {
                File internal = new File(terminalDir, pair[1]);
                if (!FileUtils.isSymlink(internal)) continue;
                String target = FileUtils.readSymlink(internal);
                if (target == null || !target.startsWith(EXTERNAL_BASE)) continue;
                internal.delete();
                File backup = latestBackup(internal);
                if (backup != null && backup.renameTo(internal)) result.linked++;
                else if (internal.mkdirs()) result.linked++;
                else result.failed++;
            }
        }
        result.messages.add("Shared files stay in Download/MT5/MQL; "
                + "original folders were restored from their .bak backups.");
        return result;
    }

    private static File latestBackup(File internal) {
        File parent = internal.getParentFile();
        if (parent == null) return null;
        File[] children = parent.listFiles();
        if (children == null) return null;
        File latest = null;
        String prefix = internal.getName() + ".bak-";
        for (File child : children) {
            if (child.isDirectory() && child.getName().startsWith(prefix)) {
                if (latest == null || child.getName().compareTo(latest.getName()) > 0) {
                    latest = child;
                }
            }
        }
        return latest;
    }

    /** Adds drive M: -> Download/MT5/MQL to the container if no M: drive exists. */
    private static void ensureDriveM(Container container) {
        for (Drive drive : container.drivesIterator()) {
            if (drive.letter.equalsIgnoreCase("M")) return;
        }
        container.setDrives(container.getDrives() + "M:" + EXTERNAL_BASE);
        container.saveData();
    }

    /**
     * Symlinks C:/users/xuser/AppData/Roaming/MetaQuotes to
     * Download/MT5/MetaQuotes so MT5 accounts, charts, profiles and EA data
     * survive uninstalling/reinstalling the app. Safe to call on every start:
     * never deletes data and never overwrites an existing Download/MT5/MetaQuotes.
     */
    public static String ensureMetaQuotesLinked(Container container) {
        if (container == null) return "no container";
        File external = new File(EXTERNAL_METAQUOTES);
        if (!external.isDirectory() && !external.mkdirs()) {
            return "failed to create " + external.getPath();
        }
        File internal = new File(container.getUserDir(), "AppData/Roaming/MetaQuotes");
        try {
            if (FileUtils.isSymlink(internal)) {
                String target = FileUtils.readSymlink(internal);
                if (external.getAbsolutePath().equals(target)) {
                    return "already linked -> " + external.getPath();
                }
                FileUtils.symlink(external, internal);
                return FileUtils.isSymlink(internal)
                        ? "relinked -> " + external.getPath()
                        : "failed to relink " + internal.getPath();
            }
            if (internal.isDirectory()) {
                File[] extFiles = external.listFiles();
                boolean externalHasData = extFiles != null && extFiles.length > 0;
                if (!externalHasData) {
                    if (!FileUtils.copy(internal, external)) {
                        return "copy failed, left untouched: " + internal.getPath();
                    }
                }
                String timestamp = new SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).format(new Date());
                File backup = new File(internal.getParentFile(), "MetaQuotes.bak-" + timestamp);
                if (!internal.renameTo(backup)) {
                    return "backup rename failed: " + internal.getPath();
                }
                FileUtils.symlink(external, internal);
                return FileUtils.isSymlink(internal)
                        ? "linked (backup=" + backup.getName() + ", keptExisting=" + externalHasData + ") -> " + external.getPath()
                        : "symlink failed after backup: " + backup.getPath();
            }
            File parent = internal.getParentFile();
            if (parent != null && !parent.isDirectory()) parent.mkdirs();
            FileUtils.symlink(external, internal);
            return FileUtils.isSymlink(internal)
                    ? "linked -> " + external.getPath()
                    : "symlink failed: " + internal.getPath();
        }
        catch (Exception e) {
            return "error: " + e.getMessage();
        }
    }

    /**
     * Creates/refreshes a desktop + Start-menu shortcut "MT5 (No Update)"
     * launching D:\\MT5\\terminal64.exe (normal AppData profile, NOT /portable,\n     * which would orphan the account/EA setup), and pins
     * LiveUpdateMode=2 in each terminal's config/terminal.ini so MT5 does
     * not self-restart for an update while an EA is running. The .desktop
     * file shows on the Winlator home Shortcuts page; the .lnk shows on the
     * container desktop / Start menu.
     */
    public static String ensureMt5NoUpdateShortcut(Container container) {
        try {
            File exe = new File(AppUtils.DIRECTORY_DOWNLOADS + "/MT5/terminal64.exe");
            if (!exe.isFile()) return "shortcut skipped: Download/MT5/terminal64.exe not found";
            String dosPath = "D:\\MT5\\terminal64.exe";
            File desktopDir = new File(container.getUserDir(), "Desktop");
            if (!desktopDir.isDirectory()) desktopDir.mkdirs();
            String name = "MT5 (No Update)";
            String content = ShortcutCreator.buildDesktopEntry(name, dosPath, null, "terminal64.exe", "");
            FileUtils.writeString(new File(desktopDir, name + ".desktop"), content);
            com.winlator.win32.MSLink.LinkInfo link = new com.winlator.win32.MSLink.LinkInfo();
            link.targetPath = dosPath;
            link.arguments = "";
            link.iconLocation = dosPath;
            link.iconIndex = 0;
            link.fileSize = (int)Math.min(exe.length(), Integer.MAX_VALUE);
            link.isDirectory = false;
            com.winlator.win32.MSLink.createFile(link, new File(desktopDir, name + ".lnk"));
            int pinned = pinLiveUpdateOff();
            return "shortcut 'MT5 (No Update)' ready, LiveUpdate pinned off in " + pinned + " terminal(s)";
        }
        catch (Exception e) {
            return "shortcut failed: " + e.getMessage();
        }
    }

    private static int pinLiveUpdateOff() {
        int count = 0;
        File terminalRoot = new File(EXTERNAL_METAQUOTES, "Terminal");
        File[] hashes = terminalRoot.listFiles();
        if (hashes == null) return 0;
        for (File hash : hashes) {
            if (!hash.isDirectory()) continue;
            File configDir = new File(hash, "config");
            if (!configDir.isDirectory()) configDir.mkdirs();
            File ini = new File(configDir, "terminal.ini");
            try {
                String existing = "";
                if (ini.isFile()) {
                    byte[] raw = java.nio.file.Files.readAllBytes(ini.toPath());
                    existing = new String(raw, StandardCharsets.UTF_16LE);
                }
                if (existing.contains("LiveUpdateMode")) { count++; continue; }
                String updated = existing + "\r\n[LiveUpdate]\r\nLiveUpdateMode=2\r\n";
                try (FileOutputStream out = new FileOutputStream(ini)) {
                    out.write(new byte[]{(byte)0xFF, (byte)0xFE});
                    out.write(updated.getBytes(StandardCharsets.UTF_16LE));
                }
                count++;
            }
            catch (Exception ignored) {}
        }
        return count;
    }
}
