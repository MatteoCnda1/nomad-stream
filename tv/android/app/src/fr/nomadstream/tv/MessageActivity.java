package fr.nomadstream.tv;

import android.app.Activity;
import android.graphics.Color;
import android.graphics.Typeface;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.WindowManager;
import android.animation.ObjectAnimator;
import android.view.animation.LinearInterpolator;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

/**
 * Écran d'explication en gros caractères, ouvert à distance pendant une installation ou une
 * maintenance, pour que les personnes devant la télé sachent ce qui se passe :
 *
 *   adb shell am start -n fr.nomadstream.tv/.MessageActivity \
 *     --es titre "…" --es texte "…" --ei secondes 20
 *
 * Un texte plus haut que l'écran défile tout seul, à vitesse de lecture, après une pause.
 * Se ferme seul après « secondes » (0 = reste affiché), délai allongé si le défilement est plus
 * long, ou avec OK / Retour.
 */
public class MessageActivity extends Activity {
    private final Handler handler = new Handler(Looper.getMainLooper());
    private ScrollView scroll;
    private LinearLayout box;
    private ObjectAnimator anim;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        box = new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setGravity(Gravity.CENTER);
        box.setBackgroundColor(Color.rgb(12, 12, 14));
        box.setPadding(120, 60, 120, 60);

        TextView titre = new TextView(this);
        titre.setTextColor(Color.WHITE);
        titre.setTextSize(34);
        titre.setTypeface(Typeface.DEFAULT_BOLD);
        titre.setGravity(Gravity.CENTER);
        box.addView(titre);

        TextView texte = new TextView(this);
        texte.setTextColor(Color.rgb(225, 225, 225));
        texte.setTextSize(24);
        texte.setGravity(Gravity.CENTER);
        texte.setLineSpacing(0, 1.25f);
        texte.setPadding(0, 32, 0, 32);
        box.addView(texte);

        TextView pied = new TextView(this);
        pied.setTextColor(Color.rgb(150, 150, 150));
        pied.setTextSize(16);
        pied.setGravity(Gravity.CENTER);
        pied.setText("Message de Mattéo · ce message se ferme tout seul");
        box.addView(pied);

        scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        scroll.setVerticalScrollBarEnabled(false);
        scroll.setBackgroundColor(Color.rgb(12, 12, 14));
        scroll.addView(box, new ScrollView.LayoutParams(ScrollView.LayoutParams.MATCH_PARENT, ScrollView.LayoutParams.WRAP_CONTENT));
        setContentView(scroll);
        show(titre, texte);
    }

    @Override
    protected void onNewIntent(android.content.Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        recreate();
    }

    private void show(TextView titre, TextView texte) {
        String t = getIntent().getStringExtra("titre");
        String m = getIntent().getStringExtra("texte");
        titre.setText(t == null ? "Installation en cours" : t);
        texte.setText(m == null ? "" : m.replace("\\n", "\n"));
        final int s = getIntent().getIntExtra("secondes", 20);
        handler.removeCallbacksAndMessages(null);
        if (anim != null) anim.cancel();
        scroll.scrollTo(0, 0);
        // Une fois mis en page : défilement si le texte dépasse, et fermeture après la lecture complète
        scroll.post(new Runnable() {
            @Override public void run() {
                int overflow = box.getHeight() - scroll.getHeight();
                long closeMs = s * 1000L;
                if (overflow > 0) {
                    long pauseMs = 4000;
                    long scrollMs = Math.max(4000, overflow * 1000L / 40); // environ 40 px par seconde
                    anim = ObjectAnimator.ofInt(scroll, "scrollY", 0, overflow);
                    anim.setStartDelay(pauseMs);
                    anim.setDuration(scrollMs);
                    anim.setInterpolator(new LinearInterpolator());
                    anim.start();
                    if (s > 0) closeMs = Math.max(closeMs, pauseMs + scrollMs + 6000);
                }
                if (s > 0) handler.postDelayed(new Runnable() {
                    @Override public void run() { finish(); }
                }, closeMs);
            }
        });
    }

    @Override
    public boolean onKeyDown(int code, KeyEvent e) {
        if (code == KeyEvent.KEYCODE_DPAD_CENTER || code == KeyEvent.KEYCODE_ENTER || code == KeyEvent.KEYCODE_BACK) {
            finish();
            return true;
        }
        return super.onKeyDown(code, e);
    }

    @Override
    protected void onDestroy() {
        handler.removeCallbacksAndMessages(null);
        if (anim != null) anim.cancel();
        super.onDestroy();
    }
}
