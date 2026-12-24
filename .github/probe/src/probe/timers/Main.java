package probe.timers;

import android.app.Activity;
import android.content.pm.PackageInfo;
import android.os.Bundle;
import android.os.Handler;
import android.util.Log;
import android.webkit.RenderProcessGoneDetail;
import android.webkit.WebChromeClient;
import android.webkit.WebView;
import android.webkit.WebViewClient;

public class Main extends Activity {
    static final String PAGE = "<html><body>x<script>var n=0;setInterval(function(){document.title='tick'+(++n)},200)</script></body></html>";
    final Handler handler = new Handler();
    final int[] ticks = new int[1];
    String mode;
    WebView view;
    boolean gone;
    static int windows;
    boolean paused;

    void say(String text) {
        Log.i("PROBE", "api " + android.os.Build.VERSION.SDK_INT + " " + mode + " " + text);
    }

    WebView make() {
        WebView made = new WebView(this);
        made.getSettings().setJavaScriptEnabled(true);
        made.setWebChromeClient(new WebChromeClient() {
            @Override
            public void onReceivedTitle(WebView from, String title) {
                if (from == view && title != null && title.startsWith("tick")) {
                    ticks[0]++;
                }
            }
        });
        made.setWebViewClient(new WebViewClient() {
            @Override
            public boolean onRenderProcessGone(WebView from, RenderProcessGoneDetail detail) {
                say("page process gone");
                gone = true;
                from.destroy();
                handler.postDelayed(Main.this::fresh, 500);
                return true;
            }
        });
        return made;
    }

    void open() {
        view = make();
        setContentView(view);
        view.loadDataWithBaseURL("https://probe.invalid/", PAGE, "text/html", "utf-8", null);
    }

    void count(String name, Runnable next) {
        ticks[0] = 0;
        handler.postDelayed(() -> {
            say(name + " ticks " + ticks[0]);
            next.run();
        }, 4000);
    }

    void fresh() {
        open();
        count("new page", () -> {
            view.resumeTimers();
            count("new page after resumeTimers", () -> say("done"));
        });
    }

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        mode = getIntent().getStringExtra("mode");
        if (mode.startsWith("font")) {
            windows++;
            view = make();
            setContentView(view);
            if (mode.equals("fontfixed")) {
                view.resumeTimers();
            }
            view.loadDataWithBaseURL("https://probe.invalid/", PAGE, "text/html", "utf-8", null);
            again();
            return;
        }
        open();
        handler.postDelayed(() -> count("first page", () -> {
            view.onPause();
            view.pauseTimers();
            count("paused page", () -> {
                if ("crash".equals(mode)) {
                    view.loadUrl("chrome://crash");
                    handler.postDelayed(() -> {
                        if (!gone) {
                            say("page did not crash");
                        }
                    }, 5000);
                } else {
                    view.loadUrl("about:blank");
                    view.destroy();
                    if ("later".equals(mode)) {
                        handler.postDelayed(this::fresh, 3000);
                    } else {
                        fresh();
                    }
                }
            });
        }), 6000);
    }

    void again() {
        final int window = windows;
        count("window " + window, () -> {
            if (!isDestroyed()) {
                again();
            }
        });
    }

    @Override
    protected void onStart() {
        super.onStart();
        if (paused) {
            paused = false;
            view.resumeTimers();
            view.onResume();
        }
    }

    @Override
    protected void onStop() {
        super.onStop();
        if (mode.startsWith("font")) {
            handler.postDelayed(() -> {
                paused = true;
                view.onPause();
                view.pauseTimers();
            }, 150);
        }
    }

    @Override
    protected void onDestroy() {
        if (mode.startsWith("font")) {
            handler.removeCallbacksAndMessages(null);
            view.loadUrl("about:blank");
            view.destroy();
        }
        super.onDestroy();
    }
}
