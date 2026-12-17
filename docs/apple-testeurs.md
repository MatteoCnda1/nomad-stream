# Installer Nomad sur iPhone / iPad (testeurs)

Nomad n'est pas sur l'App Store : il s'installe avec **TestFlight**, l'appli d'Apple pour les versions de test.
Il faut aussi **Tailscale**, qui relie l'appareil au serveur de la maison.

## Ce que fait Mattéo (une fois par personne)
1. **Tailscale** : inviter la personne sur le tailnet (console Tailscale → Users → Invite) ou partager la machine `nomad`
   (Machines → nomad → Share). Elle n'accède qu'à Nomad si on utilise le partage.
2. **TestFlight** :
   - proches de confiance → testeur **interne** (App Store Connect → Utilisateurs et accès, rôle Marketing, accès limité à l'appli) ;
   - tous les autres → groupe **externe** (App Store Connect → TestFlight → groupe externe → ajouter l'e-mail, ou lien public).
     Le premier build envoyé à un groupe externe passe une courte revue d'Apple (≈ 24 h).
3. **Code d'accès Nomad** : le donner de vive voix (pas par écrit dans un groupe).

## Ce que fait le testeur
1. Installer **Tailscale** depuis l'App Store, se connecter avec le compte invité, activer le VPN (interrupteur).
2. Installer **TestFlight** depuis l'App Store.
3. Ouvrir l'invitation reçue par e-mail (ou le lien public) → **Accepter** → **Installer** Nomad.
4. Ouvrir Nomad, entrer le code d'accès, choisir son profil.

## Bon à savoir
- Les mises à jour arrivent seules dans TestFlight. Une version expire au bout de 90 jours : le serveur en publie une nouvelle
  tous les deux mois, il suffit d'accepter la mise à jour.
- « Nomad injoignable » : Tailscale est éteint, ou le téléphone n'a pas de réseau. Les téléchargements restent lisibles.
- Grands-parents : préparer l'appareil soi-même (Tailscale connecté et VPN « à la demande », profil choisi), puis montrer
  Accueil → Reprendre la lecture.
