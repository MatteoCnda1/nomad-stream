package fr.nomadstream.tv;

import android.app.Activity;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.KeyEvent;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import android.webkit.JavascriptInterface;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;

/**
 * Coque de l'appli Nomad pour Android TV / Google TV : la page télé de la passerelle (/tv/) en plein
 * écran. Les flèches et OK arrivent à la page comme dans un navigateur ; la coque relaie ce que la
 * WebView ne lui transmet pas (Retour, touches multimédias) et lui permet de fermer l'appli.
 */
public class MainActivity extends Activity {
    // Codes de touches attendus par la page (ceux des télés Samsung)
    private static final int NOMAD_BACK = 10009;
    private static final int NOMAD_PLAY = 415, NOMAD_PAUSE = 19, NOMAD_PLAYPAUSE = 10252;
    private static final int NOMAD_STOP = 413, NOMAD_FF = 417, NOMAD_RW = 412;

    private WebView web;
    private String target;
    private boolean failed;
    private final Handler handler = new Handler(Looper.getMainLooper());

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        Window w = getWindow();
        w.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        w.getDecorView().setBackgroundColor(Color.rgb(12, 12, 14));

        target = readTarget();
        // Inspection à distance (chrome://inspect) seulement quand le débogage adb est activé sur la télé
        try {
            if (android.provider.Settings.Global.getInt(getContentResolver(), android.provider.Settings.Global.ADB_ENABLED, 0) == 1) {
                WebView.setWebContentsDebuggingEnabled(true);
            }
        } catch (Exception e) { /* réglage illisible : pas d'inspection */ }
        web = new WebView(this);
        web.setBackgroundColor(Color.rgb(12, 12, 14));
        web.setFocusable(true);
        web.setFocusableInTouchMode(true);
        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setMediaPlaybackRequiresUserGesture(false);
        s.setLoadWithOverviewMode(true);
        s.setUseWideViewPort(true); // la page se met en 1920 de large (meta viewport)
        s.setSupportZoom(false);
        s.setUserAgentString(s.getUserAgentString() + " NomadAndroidTV/1");
        web.addJavascriptInterface(new Bridge(), "NomadAndroid");
        web.setWebChromeClient(new WebChromeClient());
        web.setWebViewClient(new WebViewClient() {
            @Override
            public void onReceivedError(WebView view, WebResourceRequest req, WebResourceError err) {
                if (req.isForMainFrame()) showError();
            }

            @Override
            public void onPageFinished(WebView view, String url) {
                if (failed) return;
                // Retour depuis l'accueil de Nomad : la page ferme l'appli par l'API des télés Samsung
                // (tizen…exit()) ; même chemin ici, utile tant que la page déployée ne connaît pas NomadAndroid
                web.evaluateJavascript("if(!window.tizen){window.tizen={application:{getCurrentApplication:"
                    + "function(){return{exit:function(){NomadAndroid.exit();}};}}};}", null);
                web.requestFocus();
            }
        });
        setContentView(web);
        load();
    }

    private String readTarget() {
        try {
            ApplicationInfo ai = getPackageManager().getApplicationInfo(getPackageName(), PackageManager.GET_META_DATA);
            return ai.metaData.getString("fr.nomadstream.tv.TARGET");
        } catch (Exception e) {
            return "https://nomad.tail4df302.ts.net/tv/";
        }
    }

    private void load() {
        failed = false;
        web.loadUrl(target + (target.contains("?") ? "&" : "?") + "app=1");
    }

    private void showError() {
        failed = true;
        String html = "<html><body style='margin:0;background:#0c0c0e;color:#eee;font-family:sans-serif;"
            + "display:flex;align-items:center;justify-content:center;height:100vh;text-align:center'>"
            + "<div><div style='font-size:42px;margin-bottom:18px'>Nomad ne répond pas</div>"
            + "<div style='font-size:22px;color:#999;max-width:900px'>Vérifiez que Tailscale est connecté sur la télé. "
            + "Nouvel essai dans quelques secondes… (Retour pour quitter)</div></div></body></html>";
        web.loadDataWithBaseURL(null, html, "text/html", "utf-8", null);
        handler.removeCallbacksAndMessages(null);
        handler.postDelayed(new Runnable() {
            @Override public void run() { if (failed) load(); }
        }, 5000);
    }

    private void sendKey(int code) {
        web.evaluateJavascript("window.postMessage({nomadKey:" + code + "},'*')", null);
    }

    @Override
    public boolean dispatchKeyEvent(KeyEvent e) {
        int code;
        switch (e.getKeyCode()) {
            case KeyEvent.KEYCODE_BACK:
            case KeyEvent.KEYCODE_ESCAPE: code = NOMAD_BACK; break;
            case KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE:
            case KeyEvent.KEYCODE_HEADSETHOOK: code = NOMAD_PLAYPAUSE; break;
            case KeyEvent.KEYCODE_MEDIA_PLAY: code = NOMAD_PLAY; break;
            case KeyEvent.KEYCODE_MEDIA_PAUSE: code = NOMAD_PAUSE; break;
            case KeyEvent.KEYCODE_MEDIA_STOP: code = NOMAD_STOP; break;
            case KeyEvent.KEYCODE_MEDIA_FAST_FORWARD: code = NOMAD_FF; break;
            case KeyEvent.KEYCODE_MEDIA_REWIND: code = NOMAD_RW; break;
            default: return super.dispatchKeyEvent(e);
        }
        if (e.getAction() == KeyEvent.ACTION_DOWN) {
            if (failed && code == NOMAD_BACK) finish();
            else if (!failed) sendKey(code);
        }
        return true;
    }

    @Override
    protected void onResume() {
        super.onResume();
        web.onResume();
        web.getRootView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_FULLSCREEN | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
            | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY);
    }

    @Override
    protected void onPause() {
        // Sortie par la touche Accueil : la lecture s'arrête (la page enregistre la position sur pause)
        web.evaluateJavascript("(function(){var v=document.querySelector('video');if(v&&!v.paused)v.pause();})()", null);
        web.onPause();
        super.onPause();
    }

    @Override
    protected void onDestroy() {
        handler.removeCallbacksAndMessages(null);
        web.destroy();
        super.onDestroy();
    }

    /** Appelée par la page (window.NomadAndroid) */
    private class Bridge {
        @JavascriptInterface
        public void exit() {
            runOnUiThread(new Runnable() {
                @Override public void run() { finish(); }
            });
        }
    }
}
