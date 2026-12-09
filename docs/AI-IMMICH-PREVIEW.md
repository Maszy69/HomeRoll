# Préversion HomeRoll AI pour SideStore

## Essai sur iPhone

1. Télécharge l’artefact `HomeRoll-AI-preview` et décompresse le ZIP dans Fichiers. Ouvre **SideStore → My Apps → +** et sélectionne `HomeRoll-AI.ipa`. [Artefact GitHub Actions](https://github.com/Maszy69/HomeRoll/actions/runs/48367813397/artifacts/16316651767) · [Installation de SideStore](https://docs.sidestore.io/docs/installation/install)
2. Ouvre **HomeRoll AI** et connecte l’application à Immich. Laisse la sauvegarde automatique désactivée pour ce test. L’identifiant `org.homeroll.ai` permet de distinguer la préversion de HomeRoll officiel et d’Immich. Le nombre d’apps et d’extensions installables dépend des quotas du compte gratuit.
3. En Wi‑Fi, ouvre les paramètres HomeRoll, puis **IA locale**. Lis la licence proposée et touche **Télécharger le modèle**. Les huit fichiers publics représentent environ 200 Mo. L’iPhone vérifie leur SHA-256 et compile les deux modèles. Le téléchargement du modèle n’envoie ni photo ni requête.
4. Touche **Actualiser l’index**. Laisse l’écran **IA locale** ouvert. La progression et le compteur s’actualisent à la fin de chaque mois parcouru. Une fois les premières photos indexées, lance « nourriture » ou « voiture rouge ». Mets ensuite l’app en arrière-plan ou verrouille le téléphone. À ton retour sur l’écran, vérifie que les embeddings ont été conservés et que le traitement reprend. Après un redémarrage complet, **Actualiser l’index** reprend depuis les données SQLite.
5. Pour l’essai hors ligne, attends que HomeRoll ait mis des aperçus en cache, active le mode avion et relance une requête locale. Les résultats hors ligne nécessitent à la fois un embedding, un aperçu HomeRoll en cache et une entrée connue de la timeline locale. Le bouton **Effacer l’index local** efface les embeddings de ce compte.

## Comportement de l’index

- L’inventaire récent en premier est lu par mois à l’aide de l’API Immich. L’index porte sur les photos fixes de la timeline du compte et les aperçus compatibles avec leur ThumbHash courant. Les vidéos, les photos partenaires et les visibilités privées sont exclues de l’inventaire. Le cache d’aperçus HomeRoll est interrogé avant le téléchargement individuel d’un aperçu. La synchronisation est en lecture seule.
- Les fichiers SQLite sont enregistrés dans Application Support, exclus de la sauvegarde iCloud et isolés par serveur, compte authentifié et modèle. Les écritures sont persistées par photo. Un mois incomplet ne déclenche pas la suppression de ses entrées. L’inventaire efface les mois retirés et les révisions remplacées. Après une coupure, les révisions déjà indexées sont réutilisées.
- Les opérations du moteur se déroulent sur cet écran quand l’app est active. Un appel de compilation ou de prédiction déjà entré dans Core ML peut finir avant la reprise de contrôle par Swift. La tâche annulée ne réutilise pas son résultat. La préversion suspend aussi les nouveaux traitements en mode économie d’énergie ou en cas de chauffe sérieuse ou critique. Elle télécharge un aperçu à la fois en Wi‑Fi.
- Cette préversion se teste via les paramètres. L’intégration à la barre de recherche existante, la reprise automatique partout dans l’app, les modes de performance et les diagnostics exportables font partie des phases suivantes.

## Vérifications réalisées

- L’IPA 1.0.35 (37) a été compilé avec Xcode 26.3 sur `macos-15-intel`, depuis le commit `39b26a8589d5fec520d09a8bcca1fbc37bb01bae`. Les contrôles ont vérifié l’architecture arm64, les signatures ad hoc, le groupe partagé des trois bundles et le manifeste Core ML. L’IPA pèse 3 311 651 octets et son SHA-256 recalculé après téléchargement est `485e3e1db6b76e8a2a5c3d6b3e43b9fedfa1a09096c11d84cf499f8e4744bde3`. Les poids sont obtenus séparément par l’iPhone. [Build GitHub Actions](https://github.com/Maszy69/HomeRoll/actions/runs/48367813397)
- Sur le runner macOS, les tests SQLite couvrent la réouverture, les ajouts, les révisions remplacées, les suppressions, une écriture annulée, le filtrage des aperçus et l’isolation serveur/compte/modèle. Le benchmark Core ML continue de satisfaire les seuils bilingues. L’installation de la préversion, le téléchargement du modèle, la lecture de la photothèque réelle et la reprise sur iPhone restent à valider sur matériel. [Tests GitHub Actions](https://github.com/Maszy69/HomeRoll/actions/runs/48367813373)

## Diagnostic de l’essai

Si une étape échoue, indique la version iOS, le numéro de build de HomeRoll AI, le texte affiché et l’étape atteinte. Pour un problème d’indexation, note le nombre de mois parcourus avant et après le retour au premier plan. Les informations de connexion, les captures de photos et les fichiers de jumelage restent sur ton appareil.
