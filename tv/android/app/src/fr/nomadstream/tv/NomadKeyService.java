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
 * Sur cette télé, un composant du système (com.mediatek.hotkey.dispatcher) ouvre YouTube à chaque
 * appui, même si le service retient la touche. Le service note donc l'appui (code 247) et, quand
 * YouTube passe devant juste après, met Nomad à sa place. Ouvert autrement (icône, voix), YouTube
 * reste ouvert.
 *
 * Éteint par défaut ; tv/android/touche-youtube.sh l'active.
 */
public class NomadKeyService extends AccessibilityService {
    private static final String TAG = "NomadKey";
    private static final String YOUTUBE = "com.google.android.youtube.tv";
    private static final int TOUCHE_YOUTUBE = KeyEvent.KEYCODE_TV_INPUT_COMPONENT_2; // 247
    // Délai entre l'appui et l'affichage de YouTube (environ 3 s à froid sur cette télé)
    private static final long DELAI_MS = 10000;

    private long dernierAppui = -DELAI_MS;

    @Override
    protected boolean onKeyEvent(KeyEvent e) {
        if (e.getKeyCode() == TOUCHE_YOUTUBE) dernierAppui = SystemClock.uptimeMillis();
        return false; // aucune touche n'est retenue
    }

    @Override
    public void onAccessibilityEvent(AccessibilityEvent e) {
        if (e.getEventType() != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED || e.getPackageName() == null) return;
        if (!YOUTUBE.contentEquals(e.getPackageName())) return;
        if (SystemClock.uptimeMillis() - dernierAppui > DELAI_MS) return;
        Log.i(TAG, "YouTube ouvert par la touche : Nomad à la place");
        // L'accueil d'abord : Retour depuis Nomad y revient, et non à YouTube resté derrière
        startActivities(new Intent[] {
            new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            new Intent(this, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        });
    }

    @Override
    public void onInterrupt() { }
}
