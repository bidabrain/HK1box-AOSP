package com.hk1box.modeswitch;

import android.app.Activity;
import android.app.AlertDialog;
import android.app.role.RoleManager;
import android.content.ContentResolver;
import android.content.Context;
import android.content.pm.PackageManager;
import android.os.Bundle;
import android.os.PowerManager;
import android.os.Process;
import android.os.SystemProperties;
import android.provider.Settings;
import android.util.Log;
import android.view.ContextThemeWrapper;
import android.view.WindowManager;
import android.widget.Toast;

/**
 * "切换模式": asks for confirmation, then switches between the desktop mode (Smart Dock home,
 * dock bar, freeform windows) and TV mode (Aerial home, fullscreen apps, no dock or
 * navigation bar), and reboots. The navigation bar is only decided at boot (DisplayPolicy),
 * hence the reboot; hk1_setup.sh re-applies the same settings on every boot. The TV home app is
 * disabled in desktop mode, or it would start at boot and stay in the dock's task list.
 */
public class SwitchActivity extends Activity {
    private static final String TAG = "HK1ModeSwitch";
    private static final String PROP_TV = "persist.sys.hk1.tv";
    private static final String DOCK = "cu.axel.smartdock";
    private static final String DOCK_SERVICE = DOCK + "/.services.DockService";
    private static final String TV_HOME = "app.orchard.tv";
    /** The TV home of earlier builds: still used if a box has it and not Aerial. */
    private static final String OLD_TV_HOME = "me.efesser.flauncher";

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        final boolean toTv = !SystemProperties.getBoolean(PROP_TV, false);
        final String tvHome = isInstalled(TV_HOME) ? TV_HOME
                : isInstalled(OLD_TV_HOME) ? OLD_TV_HOME : null;
        if (toTv && tvHome == null) {
            Toast.makeText(this, "没有安装 Aerial，无法切换到电视模式", Toast.LENGTH_LONG).show();
            finish();
            return;
        }
        // A floating system dialog instead of a dialog over this activity: on the desktop the
        // activity would get a freeform window of its own (a black frame around the dialog).
        final Context app = getApplicationContext();
        AlertDialog dialog = new AlertDialog.Builder(
                new ContextThemeWrapper(app, android.R.style.Theme_DeviceDefault_Dialog_Alert))
                .setTitle(toTv ? "切换到电视模式？" : "切换到桌面模式？")
                .setMessage(toTv
                        ? "主屏幕换成 Aerial，应用全屏打开，隐藏底部任务栏，适合用遥控器。\n\n盒子会重启一次。"
                        : "主屏幕换回 Smart Dock，应用以窗口打开，显示底部任务栏，适合用鼠标键盘。\n\n盒子会重启一次。")
                .setPositiveButton("切换并重启", (d, w) -> apply(app, toTv, tvHome))
                .setNegativeButton("取消", null)
                .create();
        dialog.getWindow().setType(WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY);
        dialog.show();
        finish();
    }

    private boolean isInstalled(String pkg) {
        try {
            getPackageManager().getPackageInfo(pkg, 0);
            return true;
        } catch (PackageManager.NameNotFoundException e) {
            return false;
        }
    }

    private static void apply(Context ctx, boolean toTv, String tvHome) {
        Log.i(TAG, "switching to " + (toTv ? "TV" : "desktop") + " mode");
        ContentResolver cr = ctx.getContentResolver();
        SystemProperties.set(PROP_TV, toTv ? "1" : "0");
        Settings.Global.putInt(cr, Settings.Global.DEVELOPMENT_ENABLE_FREEFORM_WINDOWS_SUPPORT,
                toTv ? 0 : 1);
        setDockService(cr, !toTv);
        String home = toTv ? tvHome : DOCK;
        // Before the role change: a disabled app cannot become the home app.
        if (toTv) setEnabled(ctx, tvHome, true);
        ctx.getSystemService(RoleManager.class).addRoleHolderAsUser(RoleManager.ROLE_HOME, home, 0,
                Process.myUserHandle(), ctx.getMainExecutor(), ok -> {
                    if (!ok) Log.w(TAG, "could not make " + home + " the home app");
                    // Only once Smart Dock is the home app, so there always is one.
                    if (ok && !toTv && tvHome != null) setEnabled(ctx, tvHome, false);
                    ctx.getSystemService(PowerManager.class).reboot(null);
                });
    }

    private static void setEnabled(Context ctx, String pkg, boolean on) {
        try {
            // SYNCHRONOUS: on disk before the reboot.
            ctx.getPackageManager().setApplicationEnabledSetting(pkg,
                    on ? PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                            : PackageManager.COMPONENT_ENABLED_STATE_DISABLED_USER,
                    PackageManager.SYNCHRONOUS);
        } catch (RuntimeException e) {
            Log.w(TAG, (on ? "enable " : "disable ") + pkg, e);  // hk1_setup.sh does it at boot
        }
    }

    /** Smart Dock's bar is its accessibility service: add or remove it. */
    private static void setDockService(ContentResolver cr, boolean on) {
        String cur = Settings.Secure.getString(cr, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES);
        StringBuilder out = new StringBuilder();
        if (cur != null) {
            for (String s : cur.split(":")) {
                if (s.isEmpty() || s.equals("null") || s.equals(DOCK_SERVICE)) continue;
                if (out.length() > 0) out.append(':');
                out.append(s);
            }
        }
        if (on) {
            if (out.length() > 0) out.append(':');
            out.append(DOCK_SERVICE);
            Settings.Secure.putInt(cr, Settings.Secure.ACCESSIBILITY_ENABLED, 1);
        }
        Settings.Secure.putString(cr, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
                out.length() > 0 ? out.toString() : null);
    }
}
