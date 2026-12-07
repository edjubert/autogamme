(() => {
  const base = new URL('.', document.baseURI);
  const vue = document.getElementById('viewport');
  const attente = document.getElementById('attente');
  const boutonSon = document.getElementById('son');
  let api = null;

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
      window.webkit.messageHandlers.autogamme.postMessage(message);
    } catch (erreur) {
      console.error('pont Swift indisponible', erreur);
    }
  }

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

  window.addEventListener('error', (evenement) => {
    signalerErreur(messageLisible(evenement.error || evenement.message));
  });
  window.addEventListener('unhandledrejection', (evenement) => {
    signalerErreur(messageLisible(evenement.reason));
  });

  function reglerApi() {
    return new alphaTab.AlphaTabApi(vue, {
      core: {
        fontDirectory: new URL('font/', base).href,
        scriptFile: new URL('alphaTab.min.js', base).href,
        logLevel: alphaTab.LogLevel.Warning,
      },
      display: {
        layoutMode: alphaTab.LayoutMode.Page,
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

  function majusculesModeles(score) {
    score.style?.headerAndFooter?.forEach((style) => {
      if (!style?.template) return;
      style.template = style.template.replace(/%([^%]+)%/g, (_, jeton) => `%${jeton.toUpperCase()}%`);
    });
  }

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

  window.autogamme = {
    lecturePause: () => api?.playPause(),
    stop: () => api?.stop(),
    position: () => (api ? api.timePosition : 0),
    piste(index) {
      if (!api?.score || !api.score.tracks[index]) return;
      pisteCourante = index;
      etat.notes = extraireNotes(api.score, index);
      api.renderTracks([api.score.tracks[index]]);
    },
  };

  demarrer();
})();
