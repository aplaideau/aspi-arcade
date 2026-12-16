# Aspi Arcade

Un jeu d'arcade pour passer l'aspirateur, à jouer sur un téléphone fixé au manche.
La caméra arrière filme le sol ; le jeu mesure le déplacement de l'image pour faire apparaître et aspirer des pièces.

- Multiplicateur x1 à x8, pièces géantes, monstres de poussière, boss des 30 dernières secondes.
- Classement par pièce de la maison, cagnotte et récompenses validées par un code parent.
- Tout reste dans le navigateur du téléphone : aucune image, aucun score n'est envoyé.

Site statique, sans installation : `index.html`, `style.css`, `game.js`. Les réglages du jeu sont dans `CFG`, en haut de `game.js`.

Polices : Press Start 2P et Chakra Petch, licence SIL OFL (voir `fonts/`).

## Page de test du sol (`test-sol/`)

Vérifie si le téléphone retient où l'aspirateur est passé. Elle est indépendante du jeu.
Le suivi utilise « XR Engine » de Niantic Spatial, Inc. (© 2026), non modifié, fourni sans garantie et sous sa propre licence : `test-sol/xr/LICENSE`.
Cette licence interdit notamment de vendre un produit dont la valeur repose sur ce moteur.
