package org.opentubex.app;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.URI;
import java.util.ArrayList;
import java.util.List;
import java.util.Properties;

import jcifs.CIFSContext;
import jcifs.CIFSException;
import jcifs.config.PropertyConfiguration;
import jcifs.context.BaseContext;
import jcifs.smb.SmbFile;

/**
 * A folder on an SMB share, read and written as a guest, the way the fork's
 * Apple TV app keeps profiles on network storage: `smb://host/share/folder`.
 */
final class SmbFolder {
    static final class Entry {
        final String name;
        final boolean isFolder;

        Entry(String name, boolean isFolder) {
            this.name = name;
            this.isFolder = isFolder;
        }
    }

    private final String root;
    private final CIFSContext context;

    SmbFolder(String location) throws IOException {
        root = normalizeLocation(location);
        Properties properties = new Properties();
        properties.setProperty("jcifs.smb.client.minVersion", "SMB202");
        properties.setProperty("jcifs.smb.client.maxVersion", "SMB311");
        properties.setProperty("jcifs.smb.client.connTimeout", "10000");
        properties.setProperty("jcifs.smb.client.responseTimeout", "15000");
        properties.setProperty("jcifs.smb.client.soTimeout", "20000");
        // Hosts are addresses or DNS names; NetBIOS broadcasts only slow down a missing server.
        properties.setProperty("jcifs.resolveOrder", "DNS");
        try {
            context = new BaseContext(new PropertyConfiguration(properties)).withGuestCrendentials();
        } catch (CIFSException error) {
            throw new IOException(error);
        }
    }

    /**
     * Checks `smb://host/share[/folder]` and returns it with a trailing slash.
     * @throws IOException when it isn't such a location
     */
    static String normalizeLocation(String location) throws IOException {
        if (location == null) throw new IOException("No network storage location");
        String trimmed = location.trim();
        URI uri;
        try {
            uri = new URI(trimmed);
        } catch (Exception error) {
            throw new IOException("Invalid network storage location", error);
        }
        if (!"smb".equalsIgnoreCase(uri.getScheme()) || uri.getHost() == null || uri.getHost().isEmpty()) {
            throw new IOException("Network storage must be an smb:// location");
        }
        String path = uri.getPath() == null ? "" : uri.getPath();
        StringBuilder folder = new StringBuilder();
        for (String part : path.split("/")) {
            if (part.isEmpty()) continue;
            if (part.equals("..") || part.equals(".")) throw new IOException("Invalid network storage location");
            folder.append(part).append('/');
        }
        if (folder.length() == 0) throw new IOException("Network storage needs a share: smb://host/share");
        return "smb://" + uri.getHost() + "/" + folder;
    }

    /** The URL of a path inside the folder, which must stay inside it. */
    static String child(String root, String path) throws IOException {
        StringBuilder result = new StringBuilder(root);
        if (path == null || path.isEmpty()) return result.toString();
        String[] parts = path.split("/");
        for (int index = 0; index < parts.length; index++) {
            String part = parts[index];
            if (part.isEmpty()) continue;
            if (part.equals("..") || part.equals(".") || part.contains("\\")) throw new IOException("Invalid path");
            result.append(part);
            if (index < parts.length - 1) result.append('/');
        }
        return result.toString();
    }

    private SmbFile file(String path) throws IOException {
        return new SmbFile(child(root, path), context);
    }

    private SmbFile folder(String path) throws IOException {
        String url = child(root, path);
        return new SmbFile(url.endsWith("/") ? url : url + "/", context);
    }

    /** The visible entries of a folder ("" for the top), or none when it doesn't exist. */
    List<Entry> entries(String path) throws IOException {
        List<Entry> entries = new ArrayList<>();
        try (SmbFile directory = folder(path)) {
            if (!directory.exists()) return entries;
            for (SmbFile item : directory.listFiles()) {
                try (SmbFile entry = item) {
                    String name = entry.getName();
                    boolean isFolder = name.endsWith("/");
                    if (isFolder) name = name.substring(0, name.length() - 1);
                    if (name.isEmpty() || name.startsWith(".") || name.endsWith(".partial")) continue;
                    entries.add(new Entry(name, isFolder));
                }
            }
        }
        return entries;
    }

    /** The file's contents, or null when it doesn't exist. */
    byte[] read(String path) throws IOException {
        try (SmbFile target = file(path)) {
            if (!target.exists()) return null;
            try (InputStream input = target.getInputStream()) {
                ByteArrayOutputStream output = new ByteArrayOutputStream();
                byte[] buffer = new byte[16384];
                int read;
                while ((read = input.read(buffer)) != -1) output.write(buffer, 0, read);
                return output.toByteArray();
            }
        }
    }

    /**
     * Writes next to the target and swaps it in, so a dropped connection never
     * leaves half a file, creating the file's folder when needed.
     */
    void write(String path, byte[] data) throws IOException {
        int slash = path.lastIndexOf('/');
        if (slash > 0) {
            try (SmbFile parent = folder(path.substring(0, slash))) {
                if (!parent.exists()) parent.mkdirs();
            }
        }
        try (SmbFile temporary = file(path + ".partial"); SmbFile target = file(path)) {
            try (OutputStream output = temporary.getOutputStream()) {
                output.write(data);
            }
            if (target.exists()) target.delete();
            temporary.renameTo(target);
        }
    }
}
