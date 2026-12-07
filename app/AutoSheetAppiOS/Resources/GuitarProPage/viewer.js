// Pont entre la WKWebView et l'app iOS.
//
// La page est servie par le WKURLSchemeHandler de l'app (schéma autosheet://) :
// alphaTab y charge son moteur, son Worker, sa police et sa soundfont comme sur
// une origine HTTP. La partition en cours est servie par la même origine, sous
// « score ». Rendu en lecture seule : aucune édition, aucun enregistrement.
//
// Le moteur, la police et la soundfont sont ceux de l'app macOS
// (app/AutoSheetApp/Resources/alphaTab) : cette page est la seule partie propre
// à iOS (mise en page pour un écran étroit, secours quand iOS exige un geste
// pour autoriser l'audio).
(() => {
  const base = new URL('.', document.baseURI);
  const vue = document.getElementById('viewport');
  const attente = document.getElementById('attente');
  const boutonSon = document.getElementById('son');
  let api = null;

  // Surface d'inspection pour les tests d'intégration : état du chargement,
  // notes relues, rendu, lecteur, secours audio.
  const etat = {
    chargement: 'Démarrage',
    notes: [],
    mesures: 0,
    pistes: [],
    rendu: false,
    lecteur: false,
    son: '',
    erreur: '',
  };
  window.__etat = etat;

  function envoyer(message) {
    try {
      window.webkit.messageHandlers.autosheet.postMessage(message);
    } catch (erreur) {
      console.error('pont Swift indisponible', erreur);
    }
  }

  // alphaTab signale un format inconnu en anglais : la feuille affiche un
  // message en français, les autres erreurs passent telles quelles.
  function messageLisible(erreur) {
    const texte = erreur?.message ? erreur.message : String(erreur);
    if (/no compatible importer/i.test(texte)) {
      return "Le fichier n'est pas une tablature Guitar Pro lisible.";
    }
    return texte;
  }

  function signalerErreur(message) {
    if (etat.erreur) return;
    etat.erreur = String(message);
    attente.hidden = true;
    boutonSon.hidden = true;
    envoyer({ type: 'erreur', message: etat.erreur });
  }

  // Un import qui lève une exception (fichier tronqué, format inconnu) ne passe
  // pas toujours par `api.error` : sans ce filet, la feuille resterait sur
  // « Rendu… » jusqu'au délai de garde.
  window.addEventListener('error', (evenement) => {
    signalerErreur(messageLisible(evenement.error || evenement.message));
  });
  window.addEventListener('unhandledrejection', (evenement) => {
    signalerErreur(messageLisible(evenement.reason));
  });

  function reglerApi() {
    return new alphaTab.AlphaTabApi(vue, {
      core: {
        // La police de gravure est servie par l'app : aucune requête réseau.
        fontDirectory: new URL('font/', base).href,
        // Chemin absolu du moteur, utilisé par alphaTab pour amorcer son Worker.
        scriptFile: new URL('alphaTab.min.js', base).href,
        logLevel: alphaTab.LogLevel.Warning,
      },
      display: {
        // Page : les systèmes se replient sur la largeur de l'écran, l'app
        // laisse défiler verticalement.
        layoutMode: alphaTab.LayoutMode.Page,
        // Portées + tablature superposées.
        staveProfile: alphaTab.StaveProfile.ScoreTab,
      },
      player: {
        enablePlayer: true,
        soundFont: new URL('soundfont/sonivox.sf3', base).href,
        scrollElement: vue,
        enableCursor: true,
        enableUserInteraction: true,
      },
    });
  }

  // Notes de la piste affichée, en cases absolues (double croche = 240 ticks),
  // corde numérotée depuis la plus grave. Sert au contrôle automatisé.
  function extraireNotes(score, piste) {
    const notes = [];
    const pisteLue = score.tracks[piste];
    if (!pisteLue) return notes;
    let decalage = 0;
    for (const mesure of pisteLue.staves[0].bars) {
      for (const voix of mesure.voices) {
        for (const temps of voix.beats) {
          if (temps.isRest) continue;
          for (const note of temps.notes) {
            if (note.isTieDestination) continue;
            notes.push({
              cell: Math.round((decalage + temps.playbackStart) / 240),
              string: note.string,
              fret: note.fret,
            });
          }
        }
      }
      decalage += mesure.calculateDuration();
    }
    return notes;
  }

  // alphaTab 1.9 importe les modèles d'en-tête et de pied de page d'un GP5 en
  // minuscules (« %title% ») alors que sa substitution attend « %TITLE% » :
  // sans cette remise en forme, ni le titre ni le reste des métadonnées du
  // fichier ne s'affichent. On ne touche qu'aux jetons, le texte du fichier
  // reste intact.
  function majusculesModeles(score) {
    score.style?.headerAndFooter?.forEach((style) => {
      if (!style?.template) return;
      style.template = style.template.replace(/%([^%]+)%/g, (_, jeton) => `%${jeton.toUpperCase()}%`);
    });
  }

  // Sur iOS, un `play()` déclenché par `evaluateJavaScript` n'est pas un geste
  // utilisateur : selon la version, WebKit laisse le contexte audio suspendu et
  // la lecture reste silencieuse. On surveille donc l'avancement réel de la
  // position et, s'il ne démarre pas, on propose un appui dans la page.
  let surveillance = null;
  let lectureDemandee = 0;

  function surveillerSon() {
    if (surveillance) return;
    surveillance = setInterval(() => {
      if (!api) return;
      if (api.playerState !== alphaTab.synth.PlayerState.Playing) {
        lectureDemandee = 0;
        return;
      }
      if (api.timePosition > 0) {
        lectureDemandee = 0;
        boutonSon.hidden = true;
        if (etat.son !== 'ok') {
          etat.son = 'ok';
          envoyer({ type: 'son', actif: true });
        }
        return;
      }
      if (!lectureDemandee) lectureDemandee = Date.now();
      if (Date.now() - lectureDemandee > 1200 && etat.son !== 'bloqué') {
        etat.son = 'bloqué';
        boutonSon.hidden = false;
        envoyer({ type: 'son', actif: false });
      }
    }, 250);
  }

  // Un appui sur le bouton est un geste réel : relancer la lecture depuis la
  // page fait repartir le contexte audio. La position repart de zéro.
  boutonSon.addEventListener('click', () => {
    boutonSon.hidden = true;
    etat.son = '';
    try {
      api?.stop();
      api?.play();
    } catch (erreur) {
      signalerErreur(`lecture impossible : ${messageLisible(erreur)}`);
    }
  });

  let pisteCourante = 0;

  function brancher(instance) {
    instance.playerReady.on(() => {
      etat.lecteur = true;
      envoyer({ type: 'lecteur' });
    });
    instance.playerStateChanged.on((args) => {
      envoyer({ type: 'lecture', actif: args.state === alphaTab.synth.PlayerState.Playing });
    });
    instance.renderFinished.on(() => {
      etat.rendu = true;
      attente.hidden = true;
      envoyer({ type: 'rendu', mesures: etat.mesures });
    });
    instance.error.on((erreur) => {
      signalerErreur(messageLisible(erreur));
    });
    instance.scoreLoaded.on((score) => {
      etat.mesures = score.masterBars.length;
      etat.pistes = score.tracks.map((piste) => piste.name || 'Piste sans nom');
      etat.chargement = 'Chargé';
      majusculesModeles(score);
      instance.render();
      etat.notes = extraireNotes(score, pisteCourante);
      attente.hidden = true;
      envoyer({
        type: 'chargé',
        titre: score.title || '',
        artiste: score.artist || '',
        mesures: etat.mesures,
        pistes: etat.pistes,
      });
    });
  }

  function demarrer() {
    api = reglerApi();
    brancher(api);
    surveillerSon();
    chargerPartition();
  }

  function chargerPartition() {
    const requete = new XMLHttpRequest();
    requete.open('GET', new URL('score', base).href, true);
    requete.responseType = 'arraybuffer';
    requete.onload = () => {
      if (requete.status !== 200) {
        signalerErreur(`le fichier n'a pas pu être lu (code ${requete.status})`);
        return;
      }
      api.load(new Uint8Array(requete.response));
    };
    requete.onerror = () => signalerErreur("le fichier n'a pas pu être lu");
    requete.send();
  }

  // API appelée depuis Swift par evaluateJavaScript.
  window.autosheet = {
    lecturePause: () => api?.playPause(),
    stop: () => api?.stop(),
    position: () => (api ? api.timePosition : 0),
    piste(index) {
      if (!api?.score || !api.score.tracks[index]) return;
      pisteCourante = index;
      etat.notes = extraireNotes(api.score, index);
      // renderTracks restreint l'affichage et la lecture à la piste choisie.
      api.renderTracks([api.score.tracks[index]]);
    },
  };

  demarrer();
})();
