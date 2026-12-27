package fr.nomadstream.tv;

import android.accessibilityservice.AccessibilityService;
import android.content.Intent;
import android.os.SystemClock;
import android.util.Log;
import android.view.KeyEvent;
import android.view.accessibility.AccessibilityEvent;

/**
 * La touche YouTube de la télécommande ouvre Nomad (télé Expressluck AiPlus2K, puce MediaTek).
 *
 * Sur cette télé, un composant du système (com.mediatek.hotkey.dispatcher) reçoit la touche avant
 * tout le monde et ouvre YouTube, sans réglage possible. Ce service voit donc YouTube passer devant :
 * - juste après un appui sur OK : ouvert par son icône, on le laisse, jusqu'au retour à l'accueil ;
 * - sinon : ouvert par la touche, Nomad prend sa place.
 *
 * Éteint par défaut ; tv/android/touche-youtube.sh l'active.
 */
public class NomadKeyService extends AccessibilityService {
    private static final String TAG = "NomadKey";
    private static final String YOUTUBE = "com.google.android.youtube.tv";
    // Délai entre OK sur l'icône et l'affichage de YouTube (environ 3 s à froid sur cette télé)
    private static final long DELAI_OK_MS = 8000;

    private long dernierOk = -DELAI_OK_MS;
    private boolean youtubeVoulu;

    @Override
    protected boolean onKeyEvent(KeyEvent e) {
        if (e.getAction() == KeyEvent.ACTION_DOWN) {
            int code = e.getKeyCode();
            boolean ok = code == KeyEvent.KEYCODE_DPAD_CENTER || code == KeyEvent.KEYCODE_ENTER
                || code == KeyEvent.KEYCODE_NUMPAD_ENTER;
            // Une autre touche après OK : l'ouverture suivante ne vient plus de ce OK
            dernierOk = ok ? SystemClock.uptimeMillis() : -DELAI_OK_MS;
        }
        return false; // aucune touche n'est retenue
    }

    @Override
    public void onAccessibilityEvent(AccessibilityEvent e) {
        if (e.getEventType() != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED || e.getPackageName() == null) return;
        if (!YOUTUBE.contentEquals(e.getPackageName())) {
            youtubeVoulu = false; // accueil ou Nomad devant
            return;
        }
        if (youtubeVoulu) return;
        if (SystemClock.uptimeMillis() - dernierOk < DELAI_OK_MS) {
            youtubeVoulu = true;
            Log.i(TAG, "YouTube ouvert par OK : laissé");
            return;
        }
        Log.i(TAG, "YouTube ouvert par la touche : Nomad à la place");
        startActivity(new Intent(this, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
    }

    @Override
    public void onInterrupt() { }
}
