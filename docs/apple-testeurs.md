# Installer Nomad sur iPhone / iPad (testeurs)

Nomad n'est pas sur l'App Store : il s'installe avec **TestFlight**, l'appli d'Apple pour les versions de test.
Il faut aussi **Tailscale**, qui relie l'appareil au serveur de la maison.

## Ce que fait Mattéo (une fois par personne)
1. **Tailscale** : inviter la personne sur le tailnet (console Tailscale → Users → Invite) ou partager la machine `nomad`
   (Machines → nomad → Share). Elle n'accède qu'à Nomad si on utilise le partage.
2. **TestFlight** :
   - proches de confiance → testeur **interne**, en deux temps :
     1. App Store Connect → Utilisateurs et accès → « + » : rôle **Marketing**, accès limité à Nomad Stream → Inviter.
        La personne reçoit un e-mail qui l'amène sur developer.apple.com : elle se connecte avec **son identifiant Apple**
        et accepte (gratuit, aucune inscription payante).
     2. **Seulement une fois l'invitation acceptée** (plus « en attente » dans la liste) : Nomad Stream → TestFlight →
        groupe interne → Testeurs → « + ». C'est cet ajout qui envoie l'e-mail TestFlight.
   - tous les autres → groupe **externe** (App Store Connect → TestFlight → groupe externe → ajouter l'e-mail, ou lien public).
     Le premier build envoyé à un groupe externe passe une courte revue d'Apple (≈ 24 h).
3. **Code d'accès Nomad** : le donner de vive voix (pas par écrit dans un groupe).

## Ce que fait le testeur
1. Installer **Tailscale** depuis l'App Store, se connecter avec le compte invité, activer le VPN (interrupteur).
2. Installer **TestFlight** depuis l'App Store.
3. Ouvrir **sur l'iPhone** l'e-mail TestFlight (ou le lien public) → « View in TestFlight » → **Installer** Nomad.
   Si TestFlight demande un **code** : l'invitation TestFlight n'est pas encore arrivée (étape 2 de Mattéo pas faite,
   ou mauvais identifiant Apple sur l'iPhone). Ne pas chercher de code, attendre l'e-mail TestFlight.
4. Ouvrir Nomad, entrer le code d'accès, choisir son profil.

## Bon à savoir
- Les mises à jour arrivent seules dans TestFlight. Une version expire au bout de 90 jours : le serveur en publie une nouvelle
  tous les deux mois, il suffit d'accepter la mise à jour.
- « Nomad injoignable » : Tailscale est éteint, ou le téléphone n'a pas de réseau. Les téléchargements restent lisibles.
- Grands-parents : préparer l'appareil soi-même (Tailscale connecté et VPN « à la demande », profil choisi), puis montrer
  Accueil → Reprendre la lecture.
