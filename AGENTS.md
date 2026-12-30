# Posture

App de barre des menus qui prévient quand on s'affaisse devant l'écran, avec la caméra du Mac ou les
capteurs des AirPods.
Un paquet Swift sans projet Xcode : le module `PostureKit` (`Sources/PostureKit/`) porte tout
l'outil, l'app autonome (`Sources/Posture/main.swift`) l'affiche seule, et l'app Tray
(`~/dev/alex/tray`) le regroupe avec les autres sous une seule icône.

- **Le rythme** : la caméra s'allume le temps de 5 images toutes les 30 s (de 15 s à 5 min dans le menu), parce que c'est elle qui
  consomme, pas l'analyse (4,5 ms par image sur M5 Max). Chaque vérification
  mauvaise alerte, sans confirmation ni délai entre deux alertes.
- **Le Studio Display** (`StudioDisplay.swift`) : le brancher active la surveillance, le débrancher la
  coupe. Un réglage à la main tient jusqu'au branchement ou débranchement suivant. L'écran est reconnu à son nom, et
  son état n'est lu qu'après 3 s de stabilité, parce qu'il disparaît un instant au réveil du Mac.
- **La mesure** (`PoseReader.swift`) : Vision donne la hauteur et la taille du visage, et les
  épaules quand elles sont dans le champ. `Judgement.swift` les compare à la posture de référence,
  enregistrée à la première activation, une par caméra. Changer l'angle de l'écran la fausse : il
  faut la réenregistrer.
- **Les AirPods** (`HeadphoneMotion.swift`), au choix dans le menu : CoreMotion donne l'inclinaison de
  la tête, sans caméra ni voyant quand ils sont portés. Sinon la caméra prend le relais. Ils ne voient ni la
  distance à l'écran, ni un dos affaissé tête droite. Une référence par sortie audio, parce que
  les Max et les Pro ne se portent pas au même angle. `NSMotionUsageDescription` est obligatoire
  dans l'app qui accueille le module : sans elle, macOS la tue au premier accès.
- **Les seuils** (`Deviation.issue`, `HeadTilt.issue`) sont des points de départ, pas des valeurs éprouvées. Le journal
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
- **Tester** : `swift test` couvre le jugement et la règle de branchement du Studio Display, sans caméra ni écran.
- **Construire** : `./build-app.sh` (dans `build/`) ou `./build-app.sh --install`
  (copie dans `/Applications` et relance). Un changement du module se publie dans Tray en
  reconstruisant Tray.
