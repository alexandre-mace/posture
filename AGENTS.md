# Posture

App de barre des menus qui prévient quand on s'affaisse devant l'écran, avec la caméra du Mac.
Un paquet Swift sans projet Xcode : le module `PostureKit` (`Sources/PostureKit/`) porte tout
l'outil, l'app autonome (`Sources/Posture/main.swift`) l'affiche seule, et l'app Tray
(`~/dev/alex/tray`) le regroupe avec les autres sous une seule icône.

- **Le rythme** : la caméra s'allume le temps de 5 images toutes les 30 s (de 15 s à 5 min dans le menu), parce que c'est elle qui
  consomme, pas l'analyse (4,5 ms par image sur M5 Max). Une mauvaise posture se confirme sur trois
  mesures de suite, à 5 s d'écart, avant l'alerte, répétée chaque minute tant qu'elle dure. Coupé par défaut.
- **La mesure** (`PoseReader.swift`) : Vision donne la hauteur et la taille du visage, et les
  épaules quand elles sont dans le champ. `Judgement.swift` les compare à la posture de référence,
  enregistrée à la première activation, une par caméra. Changer l'angle de l'écran la fausse : il
  faut la réenregistrer.
- **Les seuils** (`Deviation.issue`) sont des points de départ, pas des valeurs éprouvées. Le journal
  donne chaque écart et la durée d'allumage de la caméra :
  `/usr/bin/log stream --level info --predicate 'subsystem == "local.posture"'`.
- **La pause** : écran verrouillé, clavier et souris inactifs depuis 3 minutes, ou caméra déjà prise
  par une autre app. AVFoundation ne le dit pas, d'où CoreMediaIO (`CameraUsage`).
- **Cadre centré** (Center Stage) recadre sur le visage, et la tête ne descendrait jamais : il est
  coupé le temps de la capture, puis remis comme il était.
- **L'iPhone** se présente comme une caméra externe (`isContinuityCamera` le distingue). Il n'est
  jamais pris d'office : il se réveillerait toutes les 30 s.
- **Dans Tray**, la caméra est celle réglée pour Mirror (`hostCameraID`) ; le choix propre à
  Posture ne sert que dans l'app autonome.
- **Rien n'est enregistré** : les images restent en mémoire, seules les mesures de référence vont
  dans les préférences.
- **Tester** : `swift test` couvre le jugement et le déclenchement de l'alerte, sans caméra.
- **Construire** : `./build-app.sh` (dans `build/`) ou `./build-app.sh --install`
  (copie dans `/Applications` et relance). Un changement du module se publie dans Tray en
  reconstruisant Tray.
