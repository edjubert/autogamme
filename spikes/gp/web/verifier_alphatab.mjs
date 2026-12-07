#!/usr/bin/env node
// Validation sans navigateur : alphaTab parse un fichier et restitue les notes.
//
// alphaTab est la bibliothèque de référence de la communauté Guitar Pro : si
// elle relit le .gp5 produit, le fichier n'est pas seulement valide pour son
// écrivain. Le script sert aussi de mesure de temps de chargement.
//
// Usage : node verifier_alphatab.mjs <fichier.gp5|.musicxml> [notes.json]

import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { basename, dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const require = createRequire(import.meta.url);
const alphaTab = require('@coderline/alphatab');
const paquet = JSON.parse(
  readFileSync(join(dirname(fileURLToPath(import.meta.url)), 'node_modules/@coderline/alphatab/package.json'), 'utf8'),
);

const [, , path, documentPath] = process.argv;
if (!path) {
  console.error('usage : node verifier_alphatab.mjs <fichier.gp5|.musicxml> [tablature.json]');
  process.exit(2);
}

const bytes = new Uint8Array(readFileSync(path));
const start = performance.now();
let score;
try {
  score = alphaTab.importer.ScoreLoader.loadScoreFromBytes(bytes, new alphaTab.Settings());
} catch (error) {
  console.error(`échec du parsing de ${basename(path)} : ${error?.message ?? error}`);
  process.exit(1);
}
const elapsed = performance.now() - start;

const track = score.tracks[0];
const template = track?.staves?.[0]?.tuning ?? [];
const bars = score.masterBars.length;

// alphaTab compte les positions par mesure : on reconstitue des ticks absolus.
// `note.string` va de 1 (corde la plus grave) au nombre de cordes, alors que le
// document éditable compte à partir de 0 depuis la plus grave aussi.
const found = [];
let offset = 0;
for (const bar of track?.staves?.[0]?.bars ?? []) {
  for (const voice of bar.voices) {
    for (const beat of voice.beats) {
      if (beat.isRest) continue;
      for (const note of beat.notes) {
        if (note.isTieDestination) continue;
        const tick = offset + beat.playbackStart;
        found.push({ cell: Math.round(tick / 240), string: note.string, fret: note.fret });
      }
    }
  }
  offset += bar.calculateDuration();
}
found.sort((a, b) => a.cell - b.cell || a.string - b.string);

console.log(`alphaTab    : ${paquet.version} (${paquet.license})`);
console.log(`fichier     : ${basename(path)} (${bytes.length} octets)`);
console.log(`parsing     : ${elapsed.toFixed(1)} ms`);
console.log(`titre       : ${JSON.stringify(score.title)}`);
console.log(`pistes      : ${score.tracks.length}`);
console.log(`mesures     : ${bars}`);
console.log(`accordage   : ${JSON.stringify(template)}`);
console.log(`tempo       : ${score.tempo}`);
console.log(`notes       : ${found.length}`);

if (!documentPath) {
  process.exit(0);
}

// Confrontation au document éditable : alphaTab compte en ticks de lecture
// (960 par noire dans le modèle Guitar Pro), le document en cases de 240.
const expected = JSON.parse(readFileSync(documentPath, 'utf8'));
const expectedNotes = expected.notes
  .map((note) => ({
    cell: note.cell,
    // alphaTab numérote les cordes de 1 (la plus grave) à 6.
    string: note.string + 1,
    fret: note.fret,
  }))
  .sort((a, b) => a.cell - b.cell || a.string - b.string);

const different = expectedNotes.filter((want, index) => {
  const got = found[index];
  return !got || got.cell !== want.cell || got.string !== want.string || got.fret !== want.fret;
});

if (different.length > 0) {
  console.error(`ÉCART       : ${different.length} note(s) sur ${expectedNotes.length}`);
  console.error('attendu     :', JSON.stringify(expectedNotes.slice(0, 8)));
  console.error('relu        :', JSON.stringify(found.slice(0, 8)));
  process.exit(1);
}
console.log(`verdict     : OK, ${expectedNotes.length} notes identiques au document`);
