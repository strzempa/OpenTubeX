package org.opentubex.app;

import android.util.Base64;

import com.getcapacitor.JSArray;
import com.getcapacitor.JSObject;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;

import java.nio.charset.StandardCharsets;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Reads and writes the household profiles that the fork's Apple TV app keeps
 * on an SMB share, so the Android app shows the same profiles.
 */
@CapacitorPlugin(name = "NetworkStorage")
public class NetworkStoragePlugin extends Plugin {
    // One queue keeps writes in order and never blocks the renderer.
    private static final ExecutorService QUEUE = Executors.newSingleThreadExecutor();

    private interface Operation {
        void run(SmbFolder folder, PluginCall call) throws Exception;
    }

    private void perform(PluginCall call, Operation operation) {
        String location = call.getString("location");
        QUEUE.execute(() -> {
            try {
                operation.run(new SmbFolder(location), call);
            } catch (Exception error) {
                String message = error.getMessage();
                call.reject(message == null || message.isEmpty() ? error.getClass().getSimpleName() : message);
            }
        });
    }

    @PluginMethod
    public void entries(PluginCall call) {
        perform(call, (folder, request) -> {
            JSArray entries = new JSArray();
            for (SmbFolder.Entry entry : folder.entries(request.getString("path", ""))) {
                JSObject item = new JSObject();
                item.put("name", entry.name);
                item.put("isFolder", entry.isFolder);
                entries.put(item);
            }
            JSObject result = new JSObject();
            result.put("entries", entries);
            request.resolve(result);
        });
    }

    @PluginMethod
    public void read(PluginCall call) {
        perform(call, (folder, request) -> {
            byte[] data = folder.read(request.getString("path", ""));
            JSObject result = new JSObject();
            result.put("exists", data != null);
            if (data != null) {
                result.put("data", "base64".equals(request.getString("encoding"))
                    ? Base64.encodeToString(data, Base64.NO_WRAP)
                    : new String(data, StandardCharsets.UTF_8));
            }
            request.resolve(result);
        });
    }

    @PluginMethod
    public void write(PluginCall call) {
        perform(call, (folder, request) -> {
            String data = request.getString("data");
            if (data == null) throw new IllegalArgumentException("No data");
            folder.write(request.getString("path", ""), data.getBytes(StandardCharsets.UTF_8));
            request.resolve();
        });
    }
}
