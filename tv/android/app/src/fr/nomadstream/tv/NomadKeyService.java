package fr.nomadstream.tv;

import android.accessibilityservice.AccessibilityService;
import android.content.Intent;
import android.view.KeyEvent;
import android.view.accessibility.AccessibilityEvent;

/**
 * La touche YouTube de la télécommande ouvre Nomad (télé Expressluck AiPlus2K, puce MediaTek).
 *
 * Sur cette télé, la touche arrive avec le code 247, une « touche globale » qu'un composant du
 * système transforme en ouverture de YouTube. Un service d'accessibilité reçoit les touches avant
 * lui : celle-ci est gardée, toutes les autres passent sans changement. L'icône YouTube de
 * l'accueil marche toujours.
 *
 * Éteint par défaut ; tv/android/touche-youtube.sh l'active.
 */
public class NomadKeyService extends AccessibilityService {
    private static final int TOUCHE_YOUTUBE = KeyEvent.KEYCODE_TV_INPUT_COMPONENT_2; // 247

    @Override
    protected boolean onKeyEvent(KeyEvent e) {
        if (e.getKeyCode() != TOUCHE_YOUTUBE) return false;
        // Touche maintenue : une seule ouverture. Nomad déjà ouvert : rien ne change à l'écran.
        if (e.getAction() == KeyEvent.ACTION_DOWN && e.getRepeatCount() == 0) {
            startActivity(new Intent(this, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        }
        return true;
    }

    @Override
    public void onAccessibilityEvent(AccessibilityEvent e) { }

    @Override
    public void onInterrupt() { }
}
