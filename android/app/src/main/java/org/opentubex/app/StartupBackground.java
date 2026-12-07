package org.opentubex.app;

import android.content.Context;
import android.content.res.ColorStateList;
import android.content.res.Configuration;
import android.view.Window;

/** The native surface is visible before the settings database and renderer load. */
final class StartupBackground {
    private static final String PREFERENCES = "startup-background";
    /** Fire OS's WebView draws video in a SurfaceView behind the window. */
    static final boolean FIRE_OS = "Amazon".equalsIgnoreCase(android.os.Build.MANUFACTURER);
    /** Whether a full-window video is playing on Fire OS, which the window must not cover. */
    private static boolean videoHole;

    private static String systemMode(Context context) {
        return (context.getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK) ==
            Configuration.UI_MODE_NIGHT_YES ? "dark" : "light";
    }

    static int getColor(Context context) {
        var preferences = context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE);
        String mode = systemMode(context);
        String key = preferences.getBoolean("followSystem", true) ? mode : "fixed";
        return preferences.getInt(key, context.getColor(R.color.startup_background));
    }

    static void save(Context context, int color, boolean followSystem) {
        context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE).edit()
            .putBoolean("followSystem", followSystem)
            .putInt(followSystem ? systemMode(context) : "fixed", color)
            .apply();
    }

    static void setVideoHole(Window window, Context context, boolean enabled) {
        videoHole = FIRE_OS && enabled;
        apply(window, getColor(context));
    }

    static void apply(Window window, int color) {
        if (videoHole) color = android.graphics.Color.TRANSPARENT;
        // SystemBars reapplies the OS background on style/rotation changes.
        // Retain the app color through those updates and native inset padding.
        // The transparent system bars show it where SystemBars pads the decor.
        window.getDecorView().setBackgroundTintList(ColorStateList.valueOf(color));
        window.getDecorView().setBackgroundColor(color);
    }
}
