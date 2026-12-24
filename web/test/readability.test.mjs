// Every word on a note's page reads on the ground it really stands on: a
// callout's title and body on the callout's own tint, not on the page; a
// highlight's words on its colour; code on the code's ground; a table's
// header on its band; a task's dates and marks on their chips. Each must
// reach 4.5:1 (WCAG AA for body text) in Daylight, naz and naz soft. The
// colours are worked out from reader.css as the page paints them
// (`css.mjs`), so a palette or a rule changed later is measured again.

import { readFileSync } from "node:fs";
import { test } from "node:test";
import assert from "node:assert/strict";
import { all, palettes, styleOf, scope, paint, over, contrast } from "./css.mjs";
import { TAG_COLORS, languageColor } from "../src/render.js";

const AA = 4.5;

/** The page's ground in [palette]. */
const page = (palette) => paint("var(--background)", palette);

/** [layers] (each a `{ selectors }` whose background is laid down) over the page, under [vars]. */
function ground(palette, vars, ...layers) {
  let at = page(palette);
  for (const selectors of layers) {
    const style = styleOf(...selectors);
    const background = style["background-color"] ?? style.background;
    assert.ok(background, `${selectors.join(" ")} has no background in reader.css`);
    at = over(paint(background, vars), at);
  }
  return at;
}

/** What a highlight can hold, by the rules that colour each: every one reads on the tint. A tag has no ground of its own there. */
const inMark = { words: "mark", bold: "mark strong", italic: "mark em", "a link": "mark a:not(.tag)", "a tag": "mark a.tag" };

function markReads(colour, name, vars, on, where) {
  for (const [what, selector] of Object.entries(inMark)) {
    const { color } = styleOf(selector);
    assert.ok(color, `${selector} has no colour in reader.css`);
    reads(`${what} in a ${colour || "plain"} highlight${where}`, paint(color === "inherit" ? "var(--text)" : color, vars), on, name);
  }
  reads(`a link to no note in a ${colour || "plain"} highlight${where}`, words(vars, "a.internal-link.is-unresolved"), on, name);
}

/** The colour [selectors] give their words, under [vars]. */
function words(vars, ...selectors) {
  const color = styleOf(...selectors).color;
  assert.ok(color, `${selectors.join(" ")} has no colour in reader.css`);
  return paint(color, vars);
}

function reads(what, text, on, name, least = AA) {
  const ratio = contrast(text, on);
  assert.ok(ratio >= least, `${what} in ${name}: ${ratio.toFixed(2)}:1, under ${least}:1`);
}

// Every kind of callout the page colours, and the kind it gives any other.
const kinds = ["note", ...new Set(all.flatMap((rule) => (/--callout-color/.test(rule.body) ? [...rule.selector.matchAll(/\.callout\[data-callout="([\w-]+)"\]/g)].map((m) => m[1]) : [])))];

test("the callout kinds are read from reader.css", () => {
  for (const kind of ["warning", "danger", "tip", "todo", "question", "example", "quote", "read", "figure"]) assert.ok(kinds.includes(kind), kind);
});

for (const kind of kinds) {
  test(`a ${kind} callout reads on its own tint`, () => {
    for (const [name, palette] of Object.entries(palettes)) {
      const vars = scope(palette, ".callout", `.callout[data-callout="${kind}"]`);
      const tint = ground(palette, vars, [".callout"]);
      reads(`${kind}'s title`, words(vars, ".callout-title"), tint, name);
      reads(`${kind}'s body`, paint("var(--text)", vars), tint, name);
      reads(`${kind}'s muted words`, paint("var(--text-muted)", vars), tint, name);
      reads(`a link in ${kind}`, words(vars, "a", "a.internal-link"), tint, name);
      reads(`a web link in ${kind}`, words(vars, "a"), tint, name);
      reads(`bold in ${kind}`, words(vars, "strong"), tint, name);
      reads(`italic in ${kind}`, words(vars, "em"), tint, name);
      reads(`code in ${kind}`, words(vars, "code"), ground(palette, vars, [".callout"], [".callout :not(pre) > code"]), name);
      reads(`a done task in ${kind}`, words(vars, "li.task-list-item.is-checked > .task-line"), tint, name);
    }
  });
}

test("a callout's chips and highlights read on its tint and their own", () => {
  // A chip's tint lies over the callout's: on both, naz's red date and
  // priority, a pink tag, a highlight in naz soft and an epic's link in
  // Daylight fell under 4.5:1 with the page's mix.
  const chips = [".query-date.is-late", ".query-date.is-today", ".query-date.is-slipped", ".query-date.is-due", ".query-date.is-done"];
  const highlights = ["", ...new Set(all.flatMap((rule) => [...rule.selector.matchAll(/mark\[data-highlight="(\w+)"\]/g)].map((m) => m[1])))];
  for (const kind of kinds) {
    for (const [name, palette] of Object.entries(palettes)) {
      const vars = scope(palette, ".callout", `.callout[data-callout="${kind}"]`);
      const tint = ground(palette, vars, [".callout"]);
      for (const colour of TAG_COLORS) {
        const tagVars = { ...scope(vars, "a.tag"), "--tag-color": vars[colour] };
        const chip = over(paint(styleOf("a.tag").background, tagVars), tint);
        reads(`a tag in ${colour} in ${kind}`, words(tagVars, "a.tag"), chip, name);
      }
      for (const chip of chips) {
        const chipVars = scope(vars, ".query-date", chip);
        const style = styleOf(".query-date", chip);
        const back = style.background ? over(paint(style.background, chipVars), tint) : tint;
        reads(`a ${chip} date in ${kind}`, words(chipVars, ".query-date"), back, name);
      }
      for (const level of [".task-priority.is-high", ".task-priority.is-medium", ".task-priority.is-low"]) {
        const levelVars = scope(vars, ".task-priority", level);
        reads(`a ${level} mark in ${kind}`, words(levelVars, ".task-priority"), over(paint(styleOf(".task-priority").background, levelVars), tint), name);
      }
      for (const colour of highlights) {
        const markVars = scope(vars, "mark", ...(colour ? [`mark[data-highlight="${colour}"]`] : []));
        markReads(colour, name, markVars, over(paint(styleOf("mark").background, markVars), tint), ` in ${kind}`);
      }
      reads(`an epic's link in ${kind}`, words(vars, "a", "a.internal-link"), over(paint(styleOf(".task-epic").background, vars), tint), name);
    }
  }
});

test("inline code in a callout stands on a ground of its own", () => {
  // On the tint, the code's usual ground is the tint's own colour in
  // Daylight: the code would show no box at all.
  for (const [name, palette] of Object.entries(palettes)) {
    const vars = scope(palette, ".callout", '.callout[data-callout="question"]');
    const tint = ground(palette, vars, [".callout"]);
    const box = ground(palette, vars, [".callout"], [".callout :not(pre) > code"]);
    assert.ok(contrast(box, tint) >= 1.05, `code's box in a callout in ${name} is not told from the tint`);
  }
});

test("a highlight's words read on each of its colours", () => {
  const colours = ["", ...new Set(all.flatMap((rule) => [...rule.selector.matchAll(/mark\[data-highlight="(\w+)"\]/g)].map((m) => m[1])))];
  assert.deepEqual(colours.slice(1).sort(), ["blue", "green", "orange", "purple", "red", "yellow"]);
  for (const colour of colours) {
    for (const [name, palette] of Object.entries(palettes)) {
      const vars = scope(palette, "mark", ...(colour ? [`mark[data-highlight="${colour}"]`] : []));
      markReads(colour, name, vars, ground(palette, vars, ["mark"]), "");
    }
  }
});

test("a highlight in muted words takes the text's colour", () => {
  // A done task, a footnote and a figure's caption are muted: on the tint they fell under 4.5:1.
  const rule = all.find((one) => !one.media && one.selector === ":is(li.task-list-item.is-checked, .footnotes, figcaption) mark");
  assert.match(rule?.body ?? "", /color: var\(--text\)/);
});

test("under more contrast each highlight's colour has a line of its own kind", () => {
  const more = all.filter((rule) => rule.media.includes("prefers-contrast: more") && rule.selector.startsWith("mark[data-highlight"));
  const kinds = more.filter((rule) => rule.selector.includes("=")).map((rule) => rule.body.trim());
  assert.equal(kinds.length, 5);
  assert.equal(new Set(kinds).size, 5);
  // Without it, the colour is only a tint.
  assert.equal(styleOf("mark", 'mark[data-highlight="red"]')["text-decoration"], undefined);
});

test("a message in red reads, and a status's box is told from the page", () => {
  const statuses = [...readFileSync(new URL("../build.mjs", import.meta.url), "utf8").matchAll(/^ {2}\["(.)", "[\w-]+", "(--[\w-]+)"\]/gm)];
  assert.ok(statuses.length >= 5, `${statuses.length} statuses in build.mjs`);
  for (const [name, palette] of Object.entries(palettes)) {
    const vars = scope(palette);
    reads("a find with no match", words(vars, ".find-bar.is-empty .find-count"), ground(palette, vars, [".find-bar"]), name);
    reads("a canvas's missing file", words(vars, ".canvas-missing"), ground(palette, vars, [".canvas-node"]), name);
    reads("a diagram's mistake", words(vars, "pre.mermaid.mermaid-error"), page(palette), name);
    for (const [, status, colour] of statuses) reads(`the box of [${status}]`, paint(vars[colour], vars), page(palette), name, 3);
  }
  // A link faded with opacity is under what its colour was measured at.
  for (const faded of [".query-source", ".embed-anchor"]) assert.equal(styleOf(faded).opacity, undefined, faded);
});

test("code reads on the code's ground, every colour of it", () => {
  const roles = [".hljs-keyword", ".hljs-string", ".hljs-number", ".hljs-comment", ".hljs-attr", ".hljs-punctuation", ".hljs-deletion"];
  for (const [name, palette] of Object.entries(palettes)) {
    const vars = scope(palette);
    reads("inline code", words(vars, "code"), ground(palette, vars, ["code"]), name);
    const block = ground(palette, vars, [".code-block"]);
    reads("a code block's text", words(vars, "pre code"), block, name);
    for (const role of roles) reads(`code's ${role}`, words(vars, role), block, name);
    for (const language of ["go", "python", "bash", "yaml", "json", "sql", "c", "markdown", "diff", "elixir"]) {
      const colour = languageColor(language);
      reads(`a ${language} block's language`, words({ ...vars, "--lang-color": vars[colour] }, ".code-lang"), block, name);
    }
    reads("a code block's buttons", words(vars, ".code-copy"), block, name);
  }
});

test("a quote and a table read on their grounds", () => {
  for (const [name, palette] of Object.entries(palettes)) {
    const vars = scope(palette);
    reads("a quote", words(vars, "blockquote"), page(palette), name);
    reads("a table's header", words(vars, "th"), ground(palette, vars, ["table:not(.properties) thead th"]), name);
    reads("a table's even row", paint("var(--text)", vars), ground(palette, vars, ["tbody tr:nth-child(even)"]), name);
    reads("a table's row under the pointer", paint("var(--text)", vars), ground(palette, vars, ["table:not(.properties) tbody tr:hover"]), name);
    reads("a property's name", words(vars, "table.properties th"), ground(palette, vars, ["table.properties"]), name);
    reads("a property's value", words(vars, "table.properties td"), ground(palette, vars, ["table.properties"]), name);
  }
});

test("links read, a link to no note yet too", () => {
  for (const [name, palette] of Object.entries(palettes)) {
    const vars = scope(palette);
    reads("a link", words(vars, "a", "a.internal-link"), page(palette), name);
    reads("a web link", words(vars, "a"), page(palette), name);
    reads("a link to no note yet", words(vars, "a.internal-link.is-unresolved"), page(palette), name);
    // A tag takes a colour by its name (`hue`), set on the tag itself.
    for (const colour of TAG_COLORS) {
      const tagVars = { ...scope(palette, "a.tag"), "--tag-color": vars[colour] };
      reads(`a tag in ${colour}`, words(tagVars, "a.tag"), ground(palette, tagVars, ["a.tag"]), name);
    }
    reads("a footnote's mark", words(vars, ".footnote-ref a"), page(palette), name);
  }
  // Faded with opacity, its words fell to 2.6:1 on Daylight.
  const opacity = styleOf("a.internal-link.is-unresolved").opacity;
  assert.ok(opacity === undefined || Number(opacity) === 1, `a link to no note yet is faded to ${opacity}`);
});

test("a task's words and marks read", () => {
  const chips = [".query-date.is-due", ".query-date.is-late", ".query-date.is-today", ".query-date.is-slipped", ".query-date.is-done", ".query-date.is-cancelled"];
  for (const [name, palette] of Object.entries(palettes)) {
    const vars = scope(palette);
    reads("a done task", words(vars, "li.task-list-item.is-checked > .task-line"), page(palette), name);
    reads("a date", words(scope(palette, ".query-date"), ".query-date"), page(palette), name);
    for (const chip of chips) {
      const chipVars = scope(palette, ".query-date", chip);
      const style = styleOf(".query-date", chip);
      const on = style.background ? ground(palette, chipVars, [".query-date", chip]) : page(palette);
      reads(`a ${chip} date`, words(chipVars, ".query-date"), on, name);
    }
    for (const level of [".task-priority", ".task-priority.is-high", ".task-priority.is-medium", ".task-priority.is-low"]) {
      const levelVars = scope(palette, ".task-priority", level);
      reads(`a ${level} mark`, words(levelVars, ".task-priority"), ground(palette, levelVars, [".task-priority"]), name);
    }
    for (const field of [".task-reason", ".task-waiting", ".task-blocked", ".task-progress"]) reads(field, words(vars, field), page(palette), name);
    reads("an epic", words(vars, ".task-epic"), ground(palette, vars, [".task-epic"]), name);
    reads("a status's name", words(vars, ".task-status-name"), ground(palette, vars, [".task-status-name"]), name);
    reads("a query's note", words(vars, "a.query-source"), ground(palette, vars, ["a.query-source"]), name);
  }
});

test("headings, bold and italic read on the page", () => {
  for (const [name, palette] of Object.entries(palettes)) {
    const vars = scope(palette);
    for (const level of ["h1", "h2", "h3", "h4", "h5", "h6", ".inline-title", "strong", "em"]) reads(level, words(vars, level), page(palette), name);
  }
});
