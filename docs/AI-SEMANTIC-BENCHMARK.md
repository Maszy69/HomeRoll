# Preuve de concept MobileCLIP-S2

Le benchmark charge la paire image–texte Core ML d’Apple, transforme les aperçus en vecteurs L2 de 512 dimensions et classe les résultats par produit scalaire. Le module Swift [LocalSemanticSearch](../App/LocalSemanticSearch) est compilé avec le programme de test sur macOS. Le module n’est pas encore appelé par les écrans HomeRoll. L’index du benchmark est en mémoire et ne contient que les photos du corpus CI. La persistance, la liaison avec Immich et le cycle de vie iOS relèvent des phases suivantes.

## Reproductibilité

- [Le workflow](../.github/workflows/semantic-benchmark.yml) vérifie le module Swift 6 avec le SDK iOS, puis compile le benchmark macOS et les deux modèles avec Xcode 26.3. La CI valide les huit entrées fixées par SHA-256 dans [le script de téléchargement](../ci/semantic/fetch-model.py). Les modèles sont chargés depuis les fichiers compilés sur le runner.
- [Le catalogue](../ci/semantic/catalog/catalog.json) identifie la source Commons, l’auteur, la licence et l’empreinte des 13 photos. Les fichiers sont des aperçus JPEG redimensionnés et débarrassés de leurs métadonnées. Le catalogue indique aussi le recadrage de la Ferrari. Les aperçus conservent les licences indiquées pour chaque image.
- Les cinq paires FR/EN partagent les mêmes annotations. Dans chaque langue, les tests exigent au moins deux positifs dans le Top 3 pour les repas et les voitures rouges, et au moins un pour les trois autres thèmes. Le rapport affiche aussi Recall@5. L’échantillon sert à détecter une régression et à mesurer la faisabilité. Le corpus de validation du MVP prévu dans l’audit est plus large.
- Le tokenizer a huit cas de référence couvrant les vocabulaires français et anglais, Unicode, les chiffres et les requêtes longues. La longueur est 77 tokens, avec début, fin et padding. Le texte français est encodé tel quel pour ce test. L’étape de traduction Apple sur appareil est distincte.
- Les durées incluent la première prédiction sur le runner. L’inférence utilise `.all` pour laisser Core ML choisir ses unités. Les mesures sur iPhone restent à réaliser.

## Résultats du 9 décembre 2026

Le module a passé la vérification Swift avec le SDK iOS 26 sur la cible arm64. Sur le runner macOS Intel, les prédictions Core ML, les huit tests de tokenisation et les seuils de classement des deux langues ont réussi. [Exécution GitHub Actions](https://github.com/Maszy69/HomeRoll/actions/runs/48365305489)

| Requête FR | Requête EN | Pertinents dans le Top 3 FR | Pertinents dans le Top 3 EN |
| --- | --- | ---: | ---: |
| nourriture | food | 3 | 3 |
| pizza | pizza | 2 | 2 |
| voiture rouge | red car | 2 | 2 |
| coucher de soleil | sunset | 2 | 2 |
| paysage enneigé | snowy landscape | 2 | 2 |

Chaque requête a retrouvé toutes ses images annotées dans le Top 5 de ce corpus de 13 photos. Les deux requêtes sur les voitures rouges ont aussi classé une voiture bleue dans leur Top 3. Sur ce runner, le chargement des modèles a pris 4,82 s, le prétraitement et l’encodage d’un aperçu 1,03 s en moyenne, et l’encodage d’une requête suivi du classement 203 à 464 ms. [Rapport détaillé](https://github.com/Maszy69/HomeRoll/actions/runs/48365305489/artifacts/16313288057)

## Versions et licences

La paire S2 provient des [exports Core ML Apple d’octobre 2024](https://huggingface.co/apple/coreml-mobileclip/tree/3e0a7bfb9fe83da8a3efaa3fd8f7df24214bb947). La fiche nomme la licence `apple-ascl` et renvoie au fichier `LICENSE_weights_data`. Le [commit du dépôt Apple immédiatement antérieur à la publication de ces exports](https://github.com/apple-aiml-research/ml-mobileclip/blob/fe891c4419ac3576a4d99203d97b1895de7cd205/LICENSE_weights_data) contient le texte de redistribution de 2024. Le dépôt Apple actuel présente [des conditions différentes pour ses modèles](https://github.com/apple-aiml-research/ml-mobileclip/blob/48faa0fea4b08d74188b3841771aca6ff2c92852/LICENSE_MODELS). Le benchmark utilise uniquement la paire archivée et le workflow ne publie que le rapport. L’intégration de poids dans un IPA public reste conditionnée à la vérification des termes applicables à cet IPA.

Les données BPE sont fixées à la [révision publiée par OpenAI pour CLIP](https://huggingface.co/openai/clip-vit-base-patch32/tree/3d74acf9a28c67741b2f4f2ea7635f0aaf6f0268). Dans la démo Apple, le vocabulaire est identique et les 48 894 premières fusions suivent le même ordre. Le tokenizer Swift de HomeRoll implémente cet algorithme à partir des tables. Le dépôt HomeRoll reste sous GPL-3.0. [Licence d’OpenAI CLIP](https://github.com/openai/CLIP/blob/d05afc436d78f1c48dc0dbf8e5980a9d471f35f6/LICENSE)
