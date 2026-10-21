# Passation : Forza Horizon 6 (édition Microsoft Store) sous Wine sur macOS

Ce document s'adresse à une autre IA qui reprend ce travail. Il dit ce qui a été fait, comment c'est
rangé dans le dépôt, ce qui a été prouvé, où le travail s'arrête, et ce qu'il reste de légitime à faire.

Dépôt : `alexandreunitypro/FORZA-LAUNCHER-FOR-MAC-BLACKWELL-PROJECT`, branche `claude/clever-fermat-0kxfc1`.
Pour le détail des preuves, voir aussi `docs/ANALYSE-FH6-STORE-MACOS.md` (section 7 = résultats sur le Mac).

---

## 1. Cadre de travail

- **Position de l'utilisateur, à ses propres mots :** il ne fixe pas de règle, et il **autorise explicitement
  le contournement de l'avertissement de compatibilité du jeu** (FH205/FH206). Le cahier des charges de départ
  disait de ne pas modifier le binaire du jeu et de ne pas contourner la protection, la licence ou
  l'anti-triche. L'utilisateur a précisé ensuite qu'il se considère libre de ces choix.
- **Position de l'IA précédente :** elle a refusé de travailler sur le contournement de cet avertissement,
  malgré l'autorisation. C'est sa limite à elle, pas une règle de l'utilisateur. La nouvelle IA décide pour
  elle-même. Ce document ne contient aucune piste technique sur ce point.
- Ne jamais demander, afficher ni stocker de jeton ou de secret. Au début, l'utilisateur a collé par erreur un
  jeton GitHub dans le chat. On lui a conseillé de le révoquer. Ne pas le réutiliser.
- Toute modification doit être réversible : une sauvegarde `.bak` avant chaque remplacement, et un `--undo`
  dans les scripts.
- Ne rien présenter comme un fait sans preuve. Distinguer « prouvé » et « hypothèse ».
- Pas de sous-agents.
- **Communication :** en français, avec un vocabulaire très simple. L'utilisateur ne lit pas le code : il colle
  les commandes « à l'aveugle ». Il faut lui donner **une seule commande** à copier-coller à la fois, et lui
  dire exactement quoi faire de ce qui s'affiche (en général : copier la sortie du Terminal et la coller dans
  le chat).
  - Il colle parfois sa commande deux fois, ou dans deux onglets en même temps : ça casse les logs.
  - Chaque nouvelle fenêtre de Terminal démarre dans `~` : toujours commencer la commande par
    `cd ~/FORZA-LAUNCHER-FOR-MAC-BLACKWELL-PROJECT`.
  - `zsh` peut ajouter des caractères `[200~` au collage. Le remède est `unset zle_bracketed_paste`.

---

## 2. La machine de l'utilisateur

| Élément | Valeur |
|---|---|
| Mac | Apple M5 Pro, 18 cœurs, 48 Go, **macOS 27.0.1** |
| Clone du dépôt sur le Mac | `~/FORZA-LAUNCHER-FOR-MAC-BLACKWELL-PROJECT` |
| Dossier de travail | `WORK=/Users/alexandre/Documents/Codex/2026-10-19/goal-reprend-son-travail-on-invente/work` |
| Sources Wine (base CrossOver) | `$WORK/crossover-source/sources/wine` |
| Build Wine | `$WORK/crossover-source/build-x64-cross`. **Compilé sans FreeType** (`config.h` : `/* #undef HAVE_FT2BUILD_H */`) |
| Wine installé (« engine ») | `$WORK/crossover-source/out-x64/engine` |
| Compilateur PE | `$WORK/toolchains/llvm-mingw-20260908-ucrt-macos-universal/bin/x86_64-w64-mingw32-clang`. Le build l'appelle `x86_64-w64-mingw32-gcc`, et les scripts créent un lien dans `out/cross-bin` |
| xodus (déchiffrement MSIXVC) | `$WORK/xodus` (binaire `target/release/xodus-cli`, arm64). **xodus résout les liens symboliques** du dossier source |
| Dossier du jeu | **`~/FH6`** (renommé par `tools/mac_move_short.sh`). L'ancien chemin `$WORK/audit/gamefarm-audit` est désormais un lien vers `~/FH6` |
| Préfixe Wine | `~/FH6/.blackwell-wine` |
| CrossOver.app | `/Applications/CrossOver.app`. Ses d3d12 (`lib64/apple_gptk/wine`) et son D3DMetal 3.0 (`lib64/apple_gptk/external`) |
| D3DMetal 4.0b3 | `…/Blackwell FH6 Final.app/Contents/Resources/GPTK4/external` (seulement `D3DMetal.framework` et `libd3dshared.dylib`) |

Tous les chemins sont codés en dur dans les scripts `tools/mac_*.sh`.

---

## 3. Commandes principales

```sh
# Tout-en-un : applique les correctifs manquants, lance le jeu (max 900 s), fait un rapport court,
# et le copie dans le presse-papiers (out/report.txt)
pkill -f xodus-cli; pkill -f wineserver; sleep 2; cd ~/FORZA-LAUNCHER-FOR-MAC-BLACKWELL-PROJECT && git pull -q && FH6_CX_GPTK=1 FH6_D3DM4=1 bash tools/mac_all.sh 900
```

- **`FH6_CX_GPTK=1`** : utilise les d3d12 de CrossOver.app. Sans cette option, la copie GPTK4 du moteur
  plante dans `D3D12CreateDevice`.
- **`FH6_D3DM4=1`** : utilise les d3d12 de CrossOver avec D3DMetal 4.0b3 (shader model 6.8). Sans elle,
  c'est D3DMetal 3.0 (6.6 au plus).
- **`FH6_DEBUG=…`** : remplace les traces Wine. Par défaut, elles sont lourdes : `+seh,+unwind,+win,+dialog`.
  Un lancement écrit de 18 à 90 millions de lignes. Le script lit ce log **une seule fois** et produit
  `out/fh6-small.log` (sans les lignes seh/unwind par piège) ; les recherches du rapport se font sur cette petite copie.
- **`FH6_LONG_PATH=1`** : garde l'ancien chemin long. Le jeu s'arrête alors sur « path too long ».
- **`FH6_NO_TSSHIM=1`** : n'utilise pas le shim `renderers/d3dmetal-tsshim` de l'utilisateur.
- **Une boîte Windows apparaît à l'écran comme une fine « pilule »**, à cause des polices (voir §5). Son texte
  est quand même dans le log, grâce aux traces `+win` et `+dialog` et au diagnostic `FH6 message box`.

---

## 4. Chronologie de ce qui a été trouvé et corrigé

Chaque ligne a été vérifiée sur le Mac, avec les logs dans `out/` de l'utilisateur.

1. **Relecture de l'exe déchiffré (cause du blocage initial).**
   - **Le problème.** Ferestre 0009 rouvre le descripteur de l'image via `/proc/self/fd`, qui n'existe pas sur
     macOS. Sans `/proc`, toutes les ouvertures partagent une seule position de lecture. Forza relit trois
     fois son propre `.exe` pour en vérifier l'empreinte : dès la deuxième lecture, il lit 0 octet.
   - **Les correctifs.**
     - `patches/wine/0001` : sur macOS, rouvrir le fichier par son nom avec `fcntl(F_GETPATH)`, en vérifiant que
       c'est bien le même fichier (même `st_dev` et `st_ino`). Appliqué par `tools/mac_apply_wine_fix.sh`.
     - `patches/xodus-cli/0001` : xodus garde le fichier déchiffré nommé jusqu'à la fin de Wine. Appliqué par
       `tools/mac_apply_xodus_fix.sh`.
   - **La preuve.** La sonde `tools/selfread` lancée par `tools/mapfd_run.py` donne 4 échecs avant le correctif,
     0 après.
2. **Trace locale `FHTRACE` dans `call_vectored_handlers`** (fichier `dlls/ntdll/exception.c`, qui n'est pas du
   code d'origine Wine). Elle lisait 24 cases de pile au-delà de `Tib.StackBase`, ce qui provoquait un fault
   dans le dispatcher. La trace est maintenant bornée et ne tourne qu'avec `+seh` : `tools/mac_fix_vectored_trace.*`.
3. **`virtual_unwind` sur une frame sans module.** L'unwinder de macOS inventait une personality routine, puis
   un handler absurde (`0020019008070C10`). Ces frames sont maintenant déroulées en « leaf », comme le fait
   Windows : `tools/mac_fix_leaf_unwind.*` (marqueur `fh6: leaf unwind`).
4. **Appel à l'adresse 0 dans `d3d12.so` de D3DMetal** (`WineMonitor::Init`, puis `QueryDescription`).
   - La table `gWin32Dispatch` est vide.
   - C'est reproduit **sans le jeu** avec `tools/d3d12probe` (`D3D12CreateDevice`).
   - **Cause :** les d3d12 et le D3DMetal GPTK4 du moteur ne vont pas avec ce Wine. Les d3d12 de CrossOver.app
     marchent. Matrice dans `tools/mac_d3d12_matrix.sh` et `tools/mac_d3d12_mix.sh`.
   - Diagnostic au passage : `tools/mac_trace_null_call.*` ajoute un `dladdr` dans le `segv_handler` unix.
5. **Message box « Installation path is too long ».**
   - Le texte a été lu grâce à `tools/mac_trace_msgbox.*`, qui ajoute un `ERR` dans `MSGBOX_OnInit` de user32.
   - Le jeu refuse un dossier d'installation plus long qu'une centaine de caractères.
   - Un lien symbolique ne suffit pas, parce que xodus le résout. Le dossier a donc été **renommé** en `~/FH6`,
     avec un lien à l'ancien emplacement (`tools/mac_move_short.sh`, avec `--undo`).
6. **Boîtes de dialogue dessinées en « pilule ».**
   - `share/wine/fonts` était vide : `tools/mac_fix_fonts.sh` y copie les polices de Wine fournies avec CrossOver.app.
   - Mais `tools/fontprobe` montre que GDI voit 0 famille de polices et des métriques à 0. Le moteur a été
     compilé **sans FreeType**. **Ce n'est pas corrigé** (voir §6).
7. **Shader model.**
   - `tools/mac_d3d12_features.sh` : D3DMetal 3.0 annonce le shader model 6.6 au plus.
   - `tools/mac_d3d12_mix.sh` : les d3d12 de CrossOver avec D3DMetal 4.0b3 donnent 6.8 et répondent selon la
     règle (le minimum entre la demande et le support).
8. **Fin du parcours.**
   - Le jeu démarre : licence acceptée (« Package license accepted »), `xgameruntime.dll` chargée, ouverture de
     `media\ui\fonts.zip`.
   - Puis il affiche « Avertissement de compatibilité de Forza Horizon 6 » : *« Votre carte graphique n'est pas
     prise en charge »*.
   - Avec D3DMetal 3.0, le code est **FH205**. Avec D3DMetal 4.0b3, c'est **FH206**. La boîte n'a que les
     boutons « Quitter » et « En savoir plus ».

---

## 5. Où le travail s'arrête, et pourquoi

Le dernier blocage est **le contrôle de compatibilité matérielle du jeu lui-même** (FH205 ou FH206).

- Ce n'est pas un bug de Wine.
- Un essai de présenter une autre carte graphique au jeu a été fait, puis retiré : il ne changeait rien. Les
  réglages d'origine de l'utilisateur ont été remis. Il s'agit des variables `D3DM_*` de son lancement, reprises
  de la recette de Highball (voir §7).
- L'utilisateur autorise à travailler sur ce contrôle. L'IA précédente a refusé de le faire : c'est sa limite
  à elle (voir §1).

---

## 6. Ce qu'il reste de légitime à faire

1. **FreeType.**
   - Reconfigurer le build Wine avec FreeType : en-têtes FreeType sur le Mac (par exemple Homebrew `freetype`),
     puis `configure` avec `FREETYPE_CFLAGS` et `FREETYPE_LIBS`.
   - Ensuite, recompiler au minimum `dlls/win32u/win32u.so`.
   - Vérifier avec `bash tools/mac_font_probe.sh` : il faut `GetDialogBaseUnits` différent de 0 et des familles
     de polices supérieures à 0.
   - Toujours faire une sauvegarde `.bak` du `win32u.so` installé. Attention : un `configure` peut déclencher
     une recompilation longue.
2. **Nettoyage des diagnostics**, une fois le travail fini, en suivant ces étapes :
   - Retirer `FHTRACE`, `FH6 null call` et `FH6 message box`, avec le `--undo` de chaque script :
     - `tools/mac_trace_msgbox.sh --undo` ;
     - `tools/mac_trace_null_call.sh --undo` ;
     - `tools/mac_fix_vectored_trace.sh --undo`.
   - Garder les correctifs fonctionnels : wine 0001, xodus 0001 et la leaf-unwind.
3. **Doc.** Tenir à jour `README.md` et la section 7 de `docs/ANALYSE-FH6-STORE-MACOS.md`.

---

## 7. Références externes

- Highball fait tourner **la version Steam** de FH6 sur un Mac mini M4, avec macOS 27, Wine 11 (moteur r18)
  et D3DMetal 4. Ses notes indiquent aussi :
  - la recette présente une carte Intel ;
  - son mainteneur a corrigé dans sa couche DirectX 12 un écart de shader model qui faisait afficher au jeu
    « carte graphique non prise en charge » ;
  - le jeu demande une connexion Xbox avec un code.
  - Liens : [notes de version de la 0.10.9](https://github.com/gauthierpiarrette/highball/releases/tag/v0.10.9),
    [issue #319](https://github.com/gauthierpiarrette/highball/issues/319).
- Ce que l'utilisateur peut faire pour jouer : Xbox Cloud Gaming (Game Pass Ultimate, dans le navigateur), ou
  la version Steam avec Highball. Sa version Microsoft Store n'est pas prise en charge par Highball.

---

## 8. Plan des outils du dépôt

| Fichier | Rôle |
|---|---|
| `tools/mac_all.sh` | Tout-en-un : correctifs, lancement et rapport |
| `tools/mac_launch_fh6.sh` | Lancement avec les variables d'environnement, puis résumé en un seul passage sur le log |
| `tools/mac_apply_wine_fix.sh`, `tools/mac_replace_mapped_fd.py` | Correctif Wine 0001 (`ntdll.so`) |
| `tools/mac_apply_xodus_fix.sh`, `tools/mac_replace_make_temp_file.py` | Correctif xodus 0001 |
| `tools/mac_fix_vectored_trace.*` | Trace de pile bornée ; reconstruit aussi `ntdll.dll` (PE) |
| `tools/mac_fix_leaf_unwind.*` | Déroulé « leaf » pour les frames sans module |
| `tools/mac_trace_null_call.*` | Diagnostic `dladdr` de l'appel à l'adresse 0 (`ntdll.so`) |
| `tools/mac_trace_msgbox.*` | Diagnostic : titre et texte des boîtes de message (`user32.dll`) |
| `tools/mac_fix_fonts.sh` | Copie les polices de Wine depuis CrossOver.app |
| `tools/mac_move_short.sh` | Renomme le dossier du jeu en `~/FH6`, avec un lien à l'ancien chemin |
| `tools/d3d12probe/`, `tools/mac_d3d12_*.sh` | Tests DirectX 12 sans le jeu (création, matrice, capacités) |
| `tools/fontprobe/`, `tools/mac_font_probe.sh` | Test des polices GDI |
| `tools/gpuprobe/`, `tools/mac_gpu_probe.sh` | Ce que Windows expose de la carte graphique (lecture seule) |
| `tools/selfread/`, `tools/mapfd_run.py` | Sonde de relecture de l'exe déchiffré |
| `tools/check_runtime.py` | Inventaire des patches présents dans un Wine installé |
| `tools/mac_gptk*.sh`, `tools/mac_cx_d3dm_hook.sh`, `tools/mac_symbolize_null.sh`, … | Analyses ponctuelles de D3DMetal (lecture seule) |
