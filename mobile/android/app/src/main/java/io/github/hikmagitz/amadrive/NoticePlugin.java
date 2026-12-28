package io.github.hikmagitz.amadrive;

import android.Manifest;
import android.os.Build;
import com.getcapacitor.PermissionState;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;
import com.getcapacitor.annotation.Permission;
import com.getcapacitor.annotation.PermissionCallback;

/** Asks to show notifications, so the driver sees the sign that their position is shared. Sharing works either way. */
@CapacitorPlugin(name = "Notice", permissions = @Permission(strings = { Manifest.permission.POST_NOTIFICATIONS }, alias = "notice"))
public class NoticePlugin extends Plugin {

    @PluginMethod
    public void ask(PluginCall call) {
        PermissionState state = getPermissionState("notice");
        if (Build.VERSION.SDK_INT < 33 || state == PermissionState.GRANTED || state == PermissionState.DENIED) call.resolve();
        else requestPermissionForAlias("notice", call, "answered");
    }

    /** Keeps the page running while it is hidden. On while the position is shared, off again when sharing ends. */
    @PluginMethod
    public void awake(PluginCall call) {
        boolean on = Boolean.TRUE.equals(call.getBoolean("on", false));
        getActivity().runOnUiThread(() -> {
            if (getBridge().getWebView() instanceof AwakeWebView) ((AwakeWebView) getBridge().getWebView()).setAwake(on);
            call.resolve();
        });
    }

    @PermissionCallback
    private void answered(PluginCall call) {
        call.resolve();
    }
}
