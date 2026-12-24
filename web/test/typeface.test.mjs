// The calm look: one thing on a page has a heading's colour, the title and
// the headings are in Literata unless a font was chosen, and Persian is in
// the Vazirmatn the page ships, which never draws a Latin letter or a digit.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { all, css, declarations, palettes, contrast, paint, styleOf } from "./css.mjs";

const headings = [".inline-title", "h1", "h2", "h3", "h4", "h5", "h6"];
/** The page's `@font-face` rules; `css.mjs` leaves them out with the other at-rules. */
const faces = [...css.matchAll(/@font-face\s*\{([^}]*)\}/g)].map((match) => declarations(match[1]));
const face = (family, style = "normal") => faces.find((found) => found["font-family"] === `"${family}"` && (found["font-style"] ?? "normal") === style);

test("only the title and the first level have a colour of their own", () => {
  for (const selector of [".inline-title", "h1"]) assert.equal(styleOf(selector).color, "var(--h1-color)");
  for (const selector of ["h2", "h3", "h4", "h5"]) assert.equal(styleOf(selector).color, "var(--text)");
  assert.equal(styleOf("h6").color, "var(--text-muted)");
  assert.deepEqual(Object.entries(palettes).map(([name, palette]) => [name, palette["--h1-color"]]), [["Daylight", "#a85200"], ["naz", "#ffe0a0"], ["naz soft", "#f9da9a"], ["Albero", "#97400f"], ["Nítido", "#7d3000"], ["Carbón", "#e9b87d"], ["Nítido noche", "#ffc266"]]);
  for (const [name, palette] of Object.entries(palettes)) {
    const ratio = contrast(paint("var(--text-muted)", palette), paint("var(--background)", palette));
    assert.ok(ratio >= 4.5, `the sixth level in ${name} is ${ratio.toFixed(2)}:1`);
  }
});

test("the title and the headings are in Literata, and a chosen font takes its place", () => {
  for (const selector of headings) {
    assert.equal(styleOf(selector)["font-family"], "var(--font-heading)", selector);
    // SF Pro's alternates are other letters in Literata.
    assert.equal(styleOf(selector)["font-feature-settings"], "normal", selector);
  }
  assert.match(palettes.Daylight["--font-heading"], /^"Literata", "Persian Fallback", var\(--font-text\)$/);
  const reader = readFileSync(new URL("../src/reader.js", import.meta.url), "utf8");
  assert.match(reader, /if \(note\.fontHeading\) root\.setProperty\("--font-heading", note\.fontHeading\);\s*else root\.removeProperty\("--font-heading"\);/);
  // Paper keeps the text's face, and the text and a folded heading's hint were never Literata's.
  const paper = all.find((rule) => rule.media.includes("print") && rule.selector.includes(".inline-title"));
  assert.equal(declarations(paper.body)["font-family"], "var(--font-text)");
  assert.equal(styleOf("body")["font-family"], "var(--font-text)");
  assert.match(styleOf(".fold-hint").font, /var\(--font-text\)$/);
});

test("Persian's face is never picked for Latin letters or ASCII digits", () => {
  const ranges = face("Persian Fallback")["unicode-range"].split(",").map((range) => range.trim().slice(2).split("-").map((end) => parseInt(end, 16)));
  const covers = (letter) => ranges.some(([low, high = low]) => letter.codePointAt(0) >= low && letter.codePointAt(0) <= high);
  for (const letter of "سلامپچژگکی۰۹٠٩،؟\u200c") assert.ok(covers(letter), `${letter} is not in Vazirmatn's range`);
  for (let code = 0x20; code < 0x250; code++) assert.ok(!covers(String.fromCodePoint(code)), `U+${code.toString(16)} is`);
});

test("the faces come with the page, each with its licence, and from no site", () => {
  assert.equal(faces.length, 3);
  for (const found of faces) {
    const file = /^url\("(fonts\/[^":]+)"\) format\("truetype"\)$/.exec(found.src)?.[1];
    assert.ok(file, `${found.src} is not a file of the page`);
    const url = new URL(`../src/${file}`, import.meta.url);
    // A TrueType file, whole.
    assert.equal(readFileSync(url).readUInt32BE(0), 0x00010000, file);
    assert.match(readFileSync(new URL("OFL.txt", url), "utf8"), /SIL OPEN FONT LICENSE Version 1\.1/);
  }
  assert.ok(face("Literata") && face("Literata", "italic"));
  assert.match(readFileSync(new URL("../build.mjs", import.meta.url), "utf8"), /cpSync\("src\/fonts"/);
});
