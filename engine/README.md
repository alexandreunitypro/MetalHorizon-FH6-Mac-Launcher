# Recette du moteur MetalHorizon

Le moteur, c'est Wine avec tous les patches du projet. Aujourd'hui, celui qui fait tourner le jeu a été construit
à la main, conversation après conversation. Ce dossier le rend **reproductible** : la même source, la même liste
de patches, un script, et on obtient le même moteur sur n'importe quel Mac, puis dans l'app MetalHorizon.

## Ce qu'il y a ici

| Fichier | Rôle |
|---|---|
| [`inputs.json`](inputs.json) | Les sources épinglées par SHA-256 : CrossOver 26.3.0 (le même tarball que Highball), llvm-mingw 20260908, les en-têtes FreeType 2.13.3, et les options de `configure` du moteur actuel. |
| [`series`](series) | L'ordre des patches. |
| [`patches/`](patches/) | 9 patches, générés depuis l'arbre du moteur actuel. Chacun dit en tête d'où viennent ses changements et s'il contient des diagnostics. |
| [`make-series.py`](make-series.py) | Régénère `patches/` depuis l'arbre de travail. Il s'arrête si un fichier modifié n'appartient à aucun patch : rien ne peut être oublié. |
| [`verify-series.sh`](verify-series.sh) | Prouve que source + série = l'arbre du moteur actuel. |
| [`build.sh`](build.sh) | Construit le moteur dans un dossier à part et produit `metalhorizon-engine-<date>-<commit>.tar.xz`. |

## Vérifié (25 octobre 2026)

`verify-series.sh` donne **IDENTICAL** : la série appliquée à la source d'origine reproduit l'arbre du moteur
actuel, 11 145 fichiers comparés. Seules différences permises : `configure` (régénéré par autoconf 2.73 sur le
Mac ; la série n'y ajoute que les 2 lignes de `xgameruntime`) et les dossiers de tests, qui ne sont pas construits.

```sh
W=/Users/alexandre/Documents/Codex/2026-10-19/goal-reprend-son-travail-on-invente/work
bash engine/verify-series.sh "$W/crossover-source/sources/wine" --tarball "$W/crossover-sources.tar.gz"
```

**Pas encore fait : une construction complète avec `build.sh`.** Elle prend du temps et occupe tout le
processeur. Ensuite, il faudra lancer le jeu sur ce nouveau moteur pour le comparer à l'actuel.

## Trouvé en route

- **Highball 0025** (« fermer des E/S asynchrones ne plante plus ») n'est appliqué qu'à moitié dans l'arbre
  actuel : la partie test l'est, pas le correctif lui-même (`dlls/ntdll/threadpool.c`). Il est dans `series`, en
  commentaire, à activer après un essai en jeu.
- Les patches 0004, 0005 et 0009 contiennent des **diagnostics** (FHTRACE, rapport de fautes `fh6fault`, pile
  `+seh`, texte des boîtes). Ils restent pour l'instant, parce que c'est avec eux que le jeu est vérifié. Attention
  au 0005 : la protection du jeu réagit aux changements dans le chemin d'exception de `ntdll.dll`. Toute
  modification doit être testée en jeu.
- `make install` installe les polices de Wine depuis la source. Il n'y a donc plus besoin de copier celles de
  CrossOver.

## Ce qui reste pour que le moteur se passe de CrossOver.app

1. **Bibliothèques d'exécution** : FreeType, GnuTLS (et ses dépendances) et MoltenVK en x86_64. Aujourd'hui,
   elles viennent de `CrossOver.app/Contents/SharedSupport/CrossOver/lib64`. Il faut les construire ou les prendre
   chez Homebrew sur un Mac Intel (une CI `macos-15-intel`, comme Highball), puis les ranger dans le moteur.
2. **Les moitiés d3d12** (`lib64/apple_gptk/wine`) : elles viennent aussi de CrossOver. Il faut faire marcher
   celles du Game Porting Toolkit 4 avec ce moteur. Highball y arrive sur la même source CrossOver 26.3.
3. **D3DMetal** : jamais dans le moteur. L'app MetalHorizon fera accepter la licence d'Apple, puis l'importera.
4. **CI** : un workflow GitHub Actions qui lance `build.sh` et publie le tarball en Release.

## Mettre à jour la série après un nouveau correctif

Corrige dans l'arbre de travail comme d'habitude, puis :

```sh
python3 engine/make-series.py <source d'origine extraite>/sources/wine "$W/crossover-source/sources/wine"
bash engine/verify-series.sh "$W/crossover-source/sources/wine" --tarball "$W/crossover-sources.tar.gz"
```

Un nouveau fichier modifié doit être rangé dans un groupe de `make-series.py` (liste `GROUPS`).
