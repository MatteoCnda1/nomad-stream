# Nomad sur une télé Samsung (Tizen)

L'appli **Nomad** des télés Samsung est une simple coque : elle ouvre en plein écran la page télé
de la passerelle (`http://192.168.1.147:3000/tv/`, fichiers dans `client/public/tv/`) et lui
transmet les touches multimédias de la télécommande. Les évolutions de Nomad arrivent donc avec
le déploiement habituel, sans réinstaller l'appli.

Testé sur la télé du salon : Samsung UE65MU6405 (2017, Tizen 3.0, navigateur Chrome 47).

## Pourquoi pas le navigateur de la télé, ni l'appli du téléphone

- L'appli du téléphone (React, modules ES, variables CSS) ne démarre pas sur Chrome 47 : page vide.
- Dans le navigateur de la télé, les flèches déplacent un pointeur de souris et n'arrivent pas à la
  page. Dans une appli installée, les flèches, OK, Retour et les touches multimédias arrivent bien.
- La page télé (`/tv/`) est écrite pour ces télés : ES5 sans compilation, CSS simple, navigation
  aux flèches, lecture HLS par le lecteur de la télé (repli sur hls.js). `npm test` vérifie
  qu'elle reste compatible.

## Utilisation

Touche **Accueil** de la télécommande, puis **Nomad** dans la rangée des applis. Ensuite :
- **Qui regarde ?** : choisir son profil (la position de lecture est gardée par profil) ;
- **flèches** et **OK** pour choisir, **Retour** pour revenir (à l'accueil, Retour remonte à la
  barre du haut, puis quitte l'appli) ;
- pendant la lecture : **OK** pause, **◀ ▶** recule de 10 s / avance de 30 s, **▼** audio et
  sous-titres, **Retour** arrête et enregistre la position. L'épisode suivant démarre seul après
  10 s.

Pour que l'appli apparaisse en bonne place : dans la rangée des applis, appui long sur Nomad,
puis **Déplacer**.

## Installation (une fois par télé)

1. **Sur la télé** (une minute, avec la télécommande) : **Applis**, puis taper **1 2 3 4 5**, passer
   **Mode développeur** sur **Activé**, saisir l'**IP du PC** qui installe, valider, puis redémarrer
   la télé (bouton marche maintenu, ou débrancher 30 s).
2. **Sur ce PC** (Docker requis ; la première fois, environ 300 Mo d'outils officiels Tizen sont
   téléchargés depuis download.tizen.org) :

   ```bash
   NOMAD_DIRECT_ROUTE=1 tv/samsung/install.sh
   ```

   - `NOMAD_DIRECT_ROUTE=1` : ce PC accepte les routes Tailscale du LAN, il joindrait la télé via
     pve et la télé refuserait l'installation. Le script ajoute une règle de routage temporaire
     (sudo) le temps de l'installation, puis la retire.
   - `NOMAD_RUN=0` : installer sans lancer l'appli (rien ne s'affiche sur la télé).
   - Arguments facultatifs : URL de la page télé, IP de la télé.

Aucun compte Samsung n'a été nécessaire sur ce modèle : le certificat d'auteur Tizen suffit. Il
est créé au premier lancement dans `~/.config/nomad-tizen` (avec son mot de passe), hors du dépôt.
Il faut le garder : une mise à jour signée avec un autre certificat oblige à désinstaller d'abord.

Le mode développeur peut ensuite être désactivé : l'appli reste installée.

## Si l'IP de la passerelle change

L'adresse de la page télé est figée dans l'appli. Si la box donne une autre IP au LXC `nomad`,
l'appli affiche « Nomad ne répond pas » : réserver l'IP `192.168.1.147` dans le DHCP de la box,
ou réinstaller avec la nouvelle adresse (`tv/samsung/install.sh http://<IP>:3000/tv/`).

## Lancement à distance (pistes)

La télé accepte un appairage par websocket (port 8002, demande à accepter sur l'écran) : elle
peut alors ouvrir une appli ou son navigateur sur une adresse (`ed.apps.launch`). Base possible
pour un bouton « Sur la télé » dans l'appli du téléphone.
