// Words on the page read in every palette. `--text-faint` is naz's faint
// grey, 2.6:1 on its background: right for a separator or an idle chevron,
// too weak for words. Each rule below draws words, and its colour must
// reach 4.5:1 (WCAG AA) on the ground it stands on, in Daylight, naz and
// naz soft. Pure arithmetic on the text of reader.css: a palette or a rule
// changed later cannot bring the faint words back unseen.

import { test } from "node:test";
import assert from "node:assert/strict";
import { all, declarations, palettes, daylight, naz, soft, contrast } from "./css.mjs";

/** The colour the page gives [selector]: the last screen rule that names it, outside any media query. */
function colorOf(selector) {
  let found;
  for (const rule of all) {
    if (rule.media || !rule.selector.split(",").map((part) => part.trim()).includes(selector)) continue;
    found = declarations(rule.body).color ?? found;
  }
  return found;
}

function hex(value, palette) {
  const name = /^var\((--[\w-]+)\)$/.exec(value ?? "")?.[1];
  const resolved = name ? palette[name] : value;
  assert.match(resolved ?? "", /^#[0-9a-f]{6}$/i, `${value} is not a plain colour of the palette: the contrast test cannot read it`);
  return resolved;
}

// Each rule that draws words, and the ground its words stand on.
const words = {
  ".fold-hint": "--background",
  ".preview-path": "--panel",
  ".preview-empty": "--background",
  ".preview-title.is-missing": "--panel",
  ".query-count": "--background",
  ".query-empty": "--background",
  ".base-card-label": "--panel",
  ".base-list-label": "--background",
  ".base-list-values": "--background",
  ".image-info": "--panel",
  ".find-count": "--panel",
  "a.internal-link.embed-title": "--background",
  "figure.figure figcaption": "--background",
  ".footnotes": "--background",
  ".section-crumb": "--background",
};

test("the arithmetic is WCAG's", () => {
  assert.equal(contrast("#000000", "#ffffff"), 21);
  assert.equal(Math.round(contrast("#707080", "#323232") * 100) / 100, 2.64);
});

test("the palettes are read from reader.css", () => {
  assert.equal(daylight["--background"], "#faf9f5");
  assert.equal(naz["--background"], "#323232");
  assert.equal(soft["--background"], "#2f2f2d");
  assert.deepEqual(["Albero", "Nítido", "Carbón", "Nítido noche"].map((name) => palettes[name]["--background"]), ["#f7eedc", "#ffffff", "#000000", "#000000"]);
  // Daylight has no faint grey of its own; naz has, and it is too weak for words.
  assert.ok(contrast(naz["--text-faint"], naz["--background"]) < 4.5);
});

for (const [selector, ground] of Object.entries(words)) {
  test(`${selector} reads in every palette`, () => {
    const color = colorOf(selector);
    assert.ok(color, `${selector} has no colour in reader.css: is the rule still there?`);
    for (const [name, palette] of Object.entries(palettes)) {
      const ratio = contrast(hex(color, palette), hex(`var(${ground})`, palette));
      assert.ok(ratio >= 4.5, `${selector} is ${color} on ${ground} in ${name}: ${ratio.toFixed(2)}:1, under 4.5:1`);
    }
  });
}

test("no rule that draws words takes the faint grey", () => {
  // The faint grey is for marks: these are the only rules that may name it.
  const marks = [".section-sep, .section-dots", ".heading-link", ".fold-toggle", ".base-list-separator", ":root"];
  const faint = all.filter((rule) => !rule.media.includes("print") && /(^|;)\s*color:\s*var\(--text-faint\)/.test(rule.body)).map((rule) => rule.selector);
  assert.deepEqual(faint.filter((selector) => !marks.includes(selector)), []);
});
