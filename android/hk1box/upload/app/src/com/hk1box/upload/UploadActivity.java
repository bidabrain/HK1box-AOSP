package com.hk1box.upload;

import android.app.Activity;
import android.graphics.Color;
import android.graphics.Typeface;
import android.net.ConnectivityManager;
import android.net.LinkAddress;
import android.net.LinkProperties;
import android.net.Network;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemProperties;
import android.util.TypedValue;
import android.view.Gravity;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.net.Inet4Address;

/**
 * "LAN upload": while this window is open, the hk1_upload daemon (port 8080) runs so a
 * phone/PC browser can upload files and APKs. Closing the window stops it.
 */
public class UploadActivity extends Activity {
    private static final String PROP = "hk1.upload.enable";
    private static final String SVC = "init.svc.hk1_upload";
    private static final int PORT = 8080;

    private final Handler mHandler = new Handler(Looper.getMainLooper());
    private TextView mUrl;
    private TextView mStatus;
    private Button mButton;

    private final Runnable mRefresh = new Runnable() {
        @Override
        public void run() {
            refresh();
            mHandler.postDelayed(this, 2000);
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        boolean dark = (getResources().getConfiguration().uiMode
                & android.content.res.Configuration.UI_MODE_NIGHT_MASK)
                == android.content.res.Configuration.UI_MODE_NIGHT_YES;
        int fg = dark ? 0xFFE6E6E6 : 0xFF222222;

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setGravity(Gravity.CENTER);
        int pad = dp(32);
        root.setPadding(pad, pad, pad, pad);
        root.setBackgroundColor(dark ? 0xFF16181C : 0xFFF4F5F7);

        TextView hint = text("在手机或电脑的浏览器里打开：", 20, fg);
        mUrl = text("", 40, dark ? 0xFF8AB4F8 : 0xFF1A56DB);
        mUrl.setTypeface(Typeface.DEFAULT_BOLD);
        mUrl.setTextIsSelectable(true);
        TextView note = text("上传的 .apk 会自动安装，其他文件存到 Download 文件夹。\n"
                + "手机/电脑要和盒子在同一个局域网。关闭这个窗口即停止服务。", 16, fg);
        mStatus = text("", 16, fg);
        mButton = new Button(this);
        mButton.setTextSize(TypedValue.COMPLEX_UNIT_SP, 18);
        mButton.setOnClickListener(v -> {
            if ("running".equals(SystemProperties.get(SVC))) {
                finish();
            } else {
                startServer();
                mHandler.postDelayed(this::refresh, 800);
            }
        });

        root.addView(hint);
        root.addView(mUrl);
        root.addView(note);
        root.addView(mStatus);
        root.addView(mButton);
        for (int i = 0; i < root.getChildCount(); i++) {
            LinearLayout.LayoutParams lp = (LinearLayout.LayoutParams)
                    root.getChildAt(i).getLayoutParams();
            lp.topMargin = dp(i == 0 ? 0 : 16);
            if (root.getChildAt(i) != mButton) lp.width = LinearLayout.LayoutParams.MATCH_PARENT;
        }
        setContentView(root);
        startServer();
    }

    @Override
    protected void onResume() {
        super.onResume();
        mHandler.post(mRefresh);
    }

    @Override
    protected void onPause() {
        super.onPause();
        mHandler.removeCallbacks(mRefresh);
    }

    @Override
    protected void onDestroy() {
        super.onDestroy();
        if (isFinishing() && !isChangingConfigurations()) {
            SystemProperties.set(PROP, "0");
        }
    }

    private void startServer() {
        // Re-set even if it is already "1": the daemon may have exited on its idle timeout.
        SystemProperties.set(PROP, "0");
        SystemProperties.set(PROP, "1");
    }

    private void refresh() {
        String ip = lanIp();
        mUrl.setText(ip == null ? "（未连接网络）" : "http://" + ip + ":" + PORT);
        boolean running = "running".equals(SystemProperties.get(SVC));
        mStatus.setText(running ? "● 上传服务已开启"
                : "○ 上传服务已停止（30 分钟没人使用会自动关闭）");
        mStatus.setTextColor(running ? 0xFF1A7F37 : 0xFFC62828);
        mButton.setText(running ? "关闭" : "重新开启");
    }

    private String lanIp() {
        try {
            return lanIpOrThrow();
        } catch (RuntimeException e) {
            return null;
        }
    }

    private String lanIpOrThrow() {
        ConnectivityManager cm = getSystemService(ConnectivityManager.class);
        Network n = cm.getActiveNetwork();
        LinkProperties lp = n == null ? null : cm.getLinkProperties(n);
        if (lp == null) return null;
        for (LinkAddress a : lp.getLinkAddresses()) {
            if (a.getAddress() instanceof Inet4Address) return a.getAddress().getHostAddress();
        }
        return null;
    }

    private TextView text(String s, int sp, int color) {
        TextView t = new TextView(this);
        t.setText(s);
        t.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp);
        t.setTextColor(color);
        t.setGravity(Gravity.CENTER);
        return t;
    }

    private int dp(int v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }
}
