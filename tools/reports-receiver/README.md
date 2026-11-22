# Le serveur de rapports de MetalHorizon

Les joueurs qui le veulent envoient leurs avis et leurs rapports depuis MetalHorizon X. Ces rapports arrivent ici, sur
votre Mac, sans GitHub ni service tiers. Il y en a quatre sortes :

- la note sur 5 étoiles et le commentaire, après une partie ;
- le questionnaire de fonctionnement : jusqu'où le jeu est allé, et ce qui marche ou non (son, manette, en ligne, etc.) ;
- les plantages et « Signaler un problème », avec le zip des journaux, mots de passe et identifiants retirés ;
- en mode « Envoyer automatiquement », le résumé de chaque session : temps de jeu, codes d'erreur, moteur utilisé.

## Comment ça marche

```
Mac du joueur                                     votre Mac
MetalHorizon X ── boîte d'envoi ── HTTPS ──▶ Tailscale Funnel ──▶ 127.0.0.1:47811 ──▶ ~/MetalHorizon Reports
               (garde le rapport tant          (adresse publique         metalhorizon-reports
                que votre Mac ne répond pas)    https://….ts.net)
```

Votre Mac peut être éteint ou hors ligne : chaque rapport attend dans la boîte d'envoi du joueur, sur son Mac.
Tant que l'app est ouverte, elle demande toutes les minutes si votre Mac répond. Elle redemande aussi dès que le
réseau revient, avec des pauses qui s'allongent. Le rapport part dès que votre Mac répond. Un rapport déjà reçu
n'est jamais rangé deux fois : son identifiant le fait reconnaître. La boîte d'envoi garde les rapports 30 jours au
plus.

Rien ne part sans l'accord du joueur. Par défaut, MetalHorizon demande, et le joueur choisit « Envoyer ». Il peut
aussi choisir « Envoyer automatiquement », ou « Jamais ». Ces choix sont dans Réglages › Avis, avec la liste de ce
qui attend d'être envoyé.

## L'installer

```sh
bash tools/reports-receiver/install.sh
```

Le script :

- construit le serveur ;
- l'installe dans `~/Library/Application Support/MetalHorizon Reports` ;
- crée sa clé (`~/MetalHorizon Reports/.receiver-key`) ;
- le démarre comme agent de votre session : il redémarre avec le Mac et après un plantage ;
- vérifie qu'il répond.

macOS le montre dans Réglages Système › Général › Ouverture et éléments en arrière-plan. Pour l'enlever :
`bash tools/reports-receiver/uninstall.sh`. Les rapports reçus restent, et le programme va à la Corbeille.

## Le rendre joignable

Le serveur n'écoute que sur 127.0.0.1. Rien d'Internet n'y arrive tant que vous ne l'ouvrez pas. Tailscale Funnel
lui donne une adresse HTTPS publique et fixe, avec un vrai certificat, sans ouvrir de port sur votre box :

1. Installez Tailscale (https://tailscale.com/download/mac) et connectez-vous.
2. Conseil : renommez ce Mac dans Tailscale (par exemple « metalhorizon-reports »). Son nom fait partie de l'adresse,
   et l'adresse sera lisible dans l'app publiée.
3. `tailscale funnel --bg 47811`. La première fois, il donne un lien pour autoriser Funnel sur votre tailnet. Il
   affiche ensuite l'adresse, `https://<nom>.<tailnet>.ts.net`.
4. Donnez cette adresse à l'app, puis construisez-la :

   ```sh
   "$HOME/Library/Application Support/MetalHorizon Reports/metalhorizon-reports" endpoint https://<nom>.<tailnet>.ts.net --write app/report-endpoint.json
   bash app/build-app.sh 2.2.0
   ```

   `app/report-endpoint.json` n'est pas dans git, et le script de publication ne le copie pas sur GitHub. L'app
   construite le contient : c'est ce qui lui dit où envoyer.

Funnel est gratuit. Pour l'arrêter : `tailscale funnel --https=443 off`.

## Les rapports reçus

```
~/MetalHorizon Reports/
  index.html                    la liste, du plus récent au plus ancien, avec les notes, à ouvrir dans Safari
  index.tsv                     une ligne par rapport (pour un tableur)
  2026-11-22/
    10-47-02-feedback-7f3a9c1e/
      report.json               la note, le questionnaire, le commentaire, les versions, le Mac, la session
      REPORT.md                 le rapport lisible
      logs.zip                  les journaux, quand le joueur les a joints
  receiver.log                  ce que le serveur a fait
```

Une notification de macOS annonce chaque rapport. Pour un résumé :

```sh
"$HOME/Library/Application Support/MetalHorizon Reports/metalhorizon-reports" stats
```

## Sécurité

- **La clé.** L'app envoie la clé dans l'en-tête `X-MetalHorizon-Key`. Cette clé est lisible par quiconque ouvre
  l'app publiée : elle écarte les robots qui balaient Internet, mais ne protège rien. La protection vient des
  points suivants.
- **Les limites.** 30 rapports par heure par Mac, 300 par heure en tout, 64 Mo par envoi et 20 Go en tout. Le
  serveur refuse aussi quand le disque a moins de 2 Go libres. Ce qui dépasse est refusé avec le délai à attendre,
  et la boîte d'envoi le respecte.
- **Les noms de fichier.** Rien de ce qu'envoie un joueur ne devient un nom de fichier. Les chemins sont faits de
  l'heure, du type (l'un de quatre mots) et de l'UUID vérifié du rapport.
- **Les zip.** Le serveur n'ouvre jamais un zip. Il lit seulement sa table des matières et refuse :
  - les noms qui sortent du dossier ou qui sont absolus ;
  - les liens ;
  - le chiffrement ;
  - plus de 500 fichiers, ou plus de 1 Go une fois décompressé.
- **La page.** `index.html` échappe tout ce que le joueur a écrit.
- **La notification.** Le texte passe à `osascript` comme argument, jamais dans le script.

## Construire et tester

```sh
cd tools/reports-receiver
swift build -c release
swift test       # 14 tests : HTTP, multipart, zip, rapports, page, limites, clé, et le serveur sur un port de ce Mac
```
