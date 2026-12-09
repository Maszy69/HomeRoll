# HomeRoll 1.0.35 sur iPhone

## Installation

1. Si SideStore est déjà configuré, passe directement au téléchargement. Pour un premier démarrage depuis Windows, suis les étapes officielles iLoader et LocalDevVPN, puis active le mode développeur sur l’iPhone si iOS le demande. iLoader sert à l’installation de SideStore et ne requiert aucun outil de développement. [Prérequis SideStore](https://docs.sidestore.io/docs/installation/prerequisites) · [Installation](https://docs.sidestore.io/docs/installation/install)
2. Sur un iPhone sous iOS 26 ou ultérieur, télécharge [HomeRoll.ipa depuis la release officielle v1.0.35](https://github.com/silentprovider423/HomeRoll/releases/download/v1.0.35/HomeRoll.ipa). Pour un build CI réussi, ouvre son exécution GitHub Actions, télécharge l’artifact `HomeRoll-reference-ipa`, puis décompresse le ZIP dans Fichiers pour accéder à `HomeRoll.ipa`.
3. Connecte LocalDevVPN, ouvre SideStore, puis dans **My Apps**, touche **+** et sélectionne l’IPA dans Fichiers. Garde les extensions lors du premier test si les quotas de signature le permettent. Avec un compte gratuit, rafraîchis la signature avant les sept jours indiqués dans SideStore. [FAQ SideStore](https://docs.sidestore.io/docs/faq)
4. Ouvre HomeRoll et saisis les paramètres Immich directement sur l’iPhone. Pour ce test de lecture, laisse la sauvegarde automatique désactivée. Ouvre la grille et un aperçu, puis vérifie la réouverture de l’app. Si les extensions sont présentes, vérifie que le widget peut être ajouté et que HomeRoll figure dans la feuille de partage, sans lancer d’envoi.

La référence utilise `org.homeroll.app`, comme HomeRoll officiel. Si HomeRoll est déjà installé, l’app existante suffit à l’essai de connexion. Immich officiel peut rester installé. Les deux extensions occupent des App IDs supplémentaires. [Guide HomeRoll d’origine](https://github.com/silentprovider423/HomeRoll/blob/cb2f4d6383e0ac95e0fb98282b251acf5325fcdf/docs/SETUP.md)

## Compilation et distribution

Le workflow [HomeRoll Reference IPA](../.github/workflows/reference-ipa.yml) compile exactement le tag upstream `v1.0.35` (`cb2f4d6383e0ac95e0fb98282b251acf5325fcdf`). Il utilise Xcode 26.3 sur le runner standard `macos-15-intel`, vérifie l’archive XcodeGen 2.49.0, puis appelle le script upstream `build-ipa.sh` depuis un dossier temporaire. L’IPA cible iOS sur arm64. Le script désactive la signature Xcode et applique ensuite une signature ad hoc qui préserve les App Groups pour la re-signature par SideStore. [Image officielle du runner](https://github.com/actions/runner-images/blob/main/images/macos/macos-15-Readme.md)

- Sur le fork public, GitHub peut demander d’activer Actions une première fois. Une modification du workflow ou de son vérificateur poussée sur `homeroll-ai` déclenche le build. Pour le bouton **Run workflow**, le workflow doit aussi figurer sur la branche par défaut du fork.
- Le build vérifie les identifiants, versions, signatures, architectures et droits des trois bundles. L’artifact contient l’IPA, son SHA-256, les versions et révisions du build et l’archive des sources correspondantes. Il est conservé 14 jours.
- Une préversion GitHub est possible uniquement via un lancement manuel en cochant **Publish a GitHub prerelease after validation**. Un build normal publie uniquement son artifact Actions.
- En cas d’échec Xcode, consulter l’étape **Build with the upstream packaging script** et l’artifact `HomeRoll-build-log` s’il a été produit.

## Vérifications du build de référence

- IPA officiel téléchargé et contrôlé par rapport au digest publié par GitHub. Taille de 3 214 174 octets, SHA-256 `6a3015994e3218eea068cb7bf363947839ea10967a101467fdb589475927ef2c`. Archive et métadonnées des trois bundles vérifiées par [le script CI](../ci/verify-reference-ipa.py).
- Workflow vérifié avec `actionlint` sur Linux. GitHub Actions a compilé HomeRoll avec Xcode 26.3 (17C529) et XcodeGen 2.49.0. Les contrôles macOS ont validé les signatures ad hoc, le groupe partagé et l’architecture arm64 de l’app et de ses deux extensions. [Exécution réussie](https://github.com/Maszy69/HomeRoll/actions/runs/48350165927)
- L’IPA généré pèse 3 214 183 octets. L’empreinte `5ab60ca986d2a80f5e0b6c894f02882576cdd259d30b4acc5c0f8e37734a11ba` a été recalculée après téléchargement. Le commit des sources archivées correspond au tag de référence. [Artefact GitHub Actions](https://github.com/Maszy69/HomeRoll/actions/runs/48350165927/artifacts/16306349745)

Le 9 décembre 2026, l’utilisateur a confirmé sur son iPhone l’installation de HomeRoll et la connexion à Immich. L’ouverture d’un aperçu, la réouverture de l’app et le fonctionnement des extensions sur l’iPhone restent à confirmer.

Pour signaler un problème, indiquer l’origine de l’IPA, les versions d’iOS et de SideStore, l’étape atteinte et le code d’erreur. Retirer des captures les URL Immich, e-mails, identifiants et photos. Ne jamais transmettre de jeton ni de fichier de jumelage.

## Suivi upstream

Le fork accueille les changements CI. La branche `homeroll-ai` accueille le développement du moteur. Pour intégrer une mise à jour, récupérer les révisions d’upstream avec `git fetch upstream main --tags`, examiner le diff depuis la dernière révision intégrée, puis fusionner la révision retenue dans une branche d’intégration avant de la porter sur `homeroll-ai`. Pour faire évoluer la référence, modifier ensemble le commit, les versions attendues par le vérificateur et les noms de l’archive et de la préversion. Cette mise à jour est indépendante de la mise à jour du moteur et de ses modèles.
