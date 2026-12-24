// A page is read by its shape: the room over a heading says its level, and
// the accent is kept for what can be clicked or must be seen. Read from the
// text of reader.css, so a rule added later cannot bring back a marker in
// the accent, or state a block's look twice, without this saying so.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const css = readFileSync(new URL("../src/reader.css", import.meta.url), "utf8").replace(/\/\*[\s\S]*?\*\//g, "");

/** The rules outside every at-rule, each `{ selectors, body }`; a comma inside `:is(…)` parts no selector. */
function rules(text) {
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
    if (!selector.startsWith("@")) out.push({ selectors: selector.split(/,(?![^()]*\))/).map((part) => part.trim()), body: text.slice(open + 1, close - 1) });
    at = close;
  }
  return out;
}

const all = rules(css);

function declarations(body) {
  const out = {};
  for (const part of body.split(";")) {
    const colon = part.indexOf(":");
    if (colon > 0) out[part.slice(0, colon).trim()] = part.slice(colon + 1).trim();
  }
  return out;
}

/** What the rules that name [selector] give it, the later over the earlier. */
const styleOf = (selector) => Object.assign({}, ...all.filter((rule) => rule.selectors.includes(selector)).map((rule) => declarations(rule.body)));
const em = (value) => Number(/^([\d.]+)em$/.exec(value ?? "")?.[1] ?? NaN);

test("the room over a heading says its level", () => {
  const top = (level) => em(styleOf(level)["margin-top"] ?? /^([\d.]+em)/.exec(styleOf(level).margin)?.[1]);
  const bottom = (level) => em(styleOf(level)["margin-bottom"] ?? /([\d.]+em)$/.exec(styleOf(level).margin)?.[1]);
  assert.ok(top("h1") === top("h2") && top("h2") > top("h3") && top("h3") > top("h4"), "a topic's heading has more room over it than one inside it");
  assert.ok(top("h4") === top("h5") && top("h5") === top("h6"));
  assert.ok(bottom("h4") < bottom("h3"), "a small heading sits closer to its text");
  // A heading under a heading, and one after a folded section, stand close.
  const under = styleOf(":is(h1, h2, h3, h4, h5, h6) + :is(h2, h3, h4, h5, h6)");
  assert.ok(em(under["margin-top"]) < top("h4"));
  const folded = styleOf(".folded-away + :is(h1, h2, h3, h4, h5, h6)");
  assert.ok(em(folded["margin-top"]) < top("h3") && em(folded["margin-top"]) > em(under["margin-top"]));
});

test("the fifth and sixth levels are small labels, and Persian is never spaced", () => {
  assert.ok(em(styleOf("h5")["font-size"]) < 1 && styleOf("h5")["font-size"] === styleOf("h6")["font-size"]);
  // Capitals and spacing only for text read from the left: spacing takes Persian letters apart.
  assert.equal(styleOf("h5")["letter-spacing"], undefined);
  assert.equal(styleOf("h5")["text-transform"], undefined);
  const label = styleOf(":is(h5, h6):dir(ltr)");
  assert.equal(label["text-transform"], "uppercase");
  assert.ok(em(label["letter-spacing"]) > 0);
  // A name in code keeps its case, and a folded heading's hint is a sentence.
  assert.equal(styleOf(":is(h5, h6) :is(code, .fold-hint)")["text-transform"], "none");
});

test("markers, table headers and the bars of quotes and embeds are quiet", () => {
  const accent = /--(accent|list-marker|quote-color|table-header-color|h\d-color|strong-color)\b/;
  assert.equal(styleOf("li::marker").color, "var(--text-muted)");
  assert.equal(styleOf("th").color, "var(--text)");
  assert.equal(styleOf("th")["font-weight"], "600");
  for (const selector of ["blockquote", ".embed"]) {
    const style = styleOf(selector);
    assert.doesNotMatch(style["border-inline-start"], accent, `${selector}'s bar`);
    assert.doesNotMatch(style.color ?? "", accent, `${selector}'s text`);
  }
  // What can be clicked or must be seen keeps its colour.
  assert.equal(styleOf("strong").color, "var(--strong-color)");
  // Persian has no slanted letters: the colour is what shows italic.
  assert.equal(styleOf("em").color, "var(--em-color)");
  assert.equal(styleOf("a.internal-link").color, "var(--link-color)");
  assert.equal(styleOf("a.internal-link.embed-title").color, "var(--accent)");
  // A tag's words are its colour taken a little toward the text, to read on its tint (readability.test.mjs).
  assert.match(styleOf("a.tag").color, /^color-mix\(in srgb, var\(--tag-color\) var\(--chip-ink\), var\(--text\)\)$/);
});

test("a block's look is stated once", () => {
  for (const selector of ["strong", "hr", "blockquote", "li::marker", ".embed", "a.tag", "th"]) {
    const stated = all.filter((rule) => rule.selectors.length === 1 && rule.selectors[0] === selector);
    assert.equal(stated.length, 1, `${selector} has ${stated.length} rules of its own: the later one overrides the earlier unseen`);
  }
});

test("a heading's lines are balanced and a paragraph never ends on one short word", () => {
  for (const heading of ["h1", "h2", "h3", "h4", "h5", "h6", ".inline-title"]) assert.equal(styleOf(heading)["text-wrap"], "balance", heading);
  for (const block of ["p", "li"]) assert.equal(styleOf(block)["text-wrap"], "pretty", block);
});
