package com.hk1box.standby;

import android.app.Activity;
import android.os.Bundle;
import android.os.PowerManager;
import android.os.RemoteException;
import android.os.SystemClock;
import android.util.Log;
import android.view.WindowManagerGlobal;

/** Sleep the box (same as the power key), or with the POWER_MENU action show the power menu. */
public class StandbyActivity extends Activity {
    private static final String TAG = "HK1Standby";
    static final String ACTION_POWER_MENU = "com.hk1box.standby.POWER_MENU";

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        if (ACTION_POWER_MENU.equals(getIntent().getAction())) {
            try {
                WindowManagerGlobal.getWindowManagerService().showGlobalActions();
            } catch (RemoteException | SecurityException e) {
                Log.w(TAG, "power menu: " + e);
            }
        } else {
            getSystemService(PowerManager.class).goToSleep(SystemClock.uptimeMillis());
        }
        finish();
    }
}
