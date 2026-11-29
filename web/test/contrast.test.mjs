// Words on the page read in every palette. `--text-faint` is naz's faint
// grey, 2.6:1 on its background: right for a separator or an idle chevron,
// too weak for words. Each rule below draws words, and its colour must
// reach 4.5:1 (WCAG AA) on the ground it stands on, in Daylight, naz and
// naz soft. Pure arithmetic on the text of reader.css: a palette or a rule
// changed later cannot bring the faint words back unseen.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const css = readFileSync(new URL("../src/reader.css", import.meta.url), "utf8").replace(/\/\*[\s\S]*?\*\//g, "");

/** The rules of [text], each `{ selector, body, media }`, with those inside an at-rule under its prelude. */
function rules(text, media = "") {
  const out = [];
  let at = 0;
  while (at < text.length) {
    const open = text.indexOf("{", at);
    if (open < 0) break;
    let depth = 1;
    let close = open + 1;
    while (close < text.length && depth > 0) {
      if (text[close] === "{") depth++;
      else if (text[close] === "}") depth--;
      close++;
    }
    const selector = text.slice(at, open).trim();
    const body = text.slice(open + 1, close - 1);
    if (selector.startsWith("@media")) out.push(...rules(body, selector));
    else if (!selector.startsWith("@")) out.push({ selector, body, media });
    at = close;
  }
  return out;
}

const all = rules(css);

/** The declarations of a rule's body, by property; the last of a property wins. */
function declarations(body) {
  const out = {};
  for (const part of body.split(";")) {
    const colon = part.indexOf(":");
    if (colon > 0) out[part.slice(0, colon).trim()] = part.slice(colon + 1).trim();
  }
  return out;
}

const variables = (wanted) =>
  Object.assign({}, ...all.filter(wanted).map((rule) => Object.fromEntries(Object.entries(declarations(rule.body)).filter(([name]) => name.startsWith("--")))));
const dark = (rule) => rule.media.includes("prefers-color-scheme: dark");
const daylight = variables((rule) => rule.selector === ":root" && !rule.media);
const naz = { ...daylight, ...variables((rule) => rule.selector === ":root" && dark(rule)) };
const soft = { ...naz, ...variables((rule) => rule.selector === ':root[data-palette="soft"]' && dark(rule)) };
const palettes = { Daylight: daylight, naz, "naz soft": soft };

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

function luminance(color) {
  const [r, g, b] = [1, 3, 5].map((at) => parseInt(color.slice(at, at + 2), 16) / 255).map((c) => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

export function contrast(a, b) {
  const [light, darkest] = [luminance(a), luminance(b)].sort((x, y) => y - x);
  return (light + 0.05) / (darkest + 0.05);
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

test("the three palettes are read from reader.css", () => {
  assert.equal(daylight["--background"], "#faf9f5");
  assert.equal(naz["--background"], "#323232");
  assert.equal(soft["--background"], "#2f2f2d");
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
