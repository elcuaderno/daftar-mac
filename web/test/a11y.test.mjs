// What a screen reader and the keyboard get from the reader page: every
// control is a real button or has a role and a name.

import { test } from "node:test";
import assert from "node:assert/strict";
import { render, taskLabel, baseName } from "../src/render.js";
import { codeHead, codeLabel, codeWraps, codePanel, hintLabels, linkHint, HINT_LETTERS, findBar, foldState, taskChip, relativeDay, baseTabs, canvasBar, zoomLabel, imageBar, imageInfo } from "../src/controls.js";
import { renderView } from "../src/bases.js";

const links = { Inbox: "Notes/Inbox.md", "logo.png": "uploads/logo.png" };

test("a task box is named by its task and says what a box cannot", () => {
  const html = render("- [ ] Call [[Inbox|Sara]] about *the trip* 📅 2026-10-27\n- [/] Build\n- [-] Drop\n- [x] Done\n");
  assert.match(html, /type="checkbox"[^>]*data-status=" " aria-label="Call Sara about the trip">/);
  assert.match(html, /data-status="\/" aria-label="Build, in progress">/);
  assert.match(html, /data-status="-" checked aria-label="Drop, cancelled">/);
  assert.match(html, /data-status="x" checked aria-label="Done">/);
  assert.equal(taskLabel("Ask [a](https://x) ⏫", "?"), "Ask a, status ?");
  assert.equal(taskLabel("Drop [reason:: no budget] ❌ 2026-10-28", "-"), "Drop, cancelled");
});

test("a picture's alt text is the embed's words or the file's name", () => {
  assert.match(render("![[logo.png]]", { links }), /alt="logo"/);
  assert.match(render("![[logo.png|The logo]]", { links }), /alt="The logo"/);
  assert.match(render("![[logo.png|300]]", { links }), /alt="logo" width="300"/);
  assert.equal(baseName("a/b/c.d.png"), "c.d");
});

test("a missing note says so in words, not only in its colour", () => {
  assert.match(render("[[Nowhere]]"), /aria-label="Nowhere, not a note yet"/);
  assert.match(render("![[Gone.png]]"), /role="link" aria-disabled="true" aria-label="Gone.png, not in the vault"/);
});

test("a callout says its kind and is a note; a folding one is a details", () => {
  const html = render("> [!warning] Mind the step\n> Body\n");
  assert.match(html, /<div class="callout" data-callout="warning" dir="auto" role="note">/);
  assert.match(html, /<span class="callout-icon" role="img" aria-label="Warning"><\/span>/);
  assert.match(render("> [!tip]- Fold\n> Body\n"), /<details class="callout"[^>]*dir="auto">.*<summary/s);
});

test("a code block's corner: its language when it says something, and two named buttons", () => {
  const head = codeHead("swift");
  assert.match(head, /^<span class="code-lang">swift<\/span>/);
  // Wrap is a toggle that says how the lines are now; a named language scrolls from the start.
  assert.match(head, /<button type="button" class="code-wrap" title="Wrap long lines" aria-label="Wrap long lines" aria-pressed="false"><span class="icon" aria-hidden="true"><\/span><\/button>/);
  assert.match(codeHead("swift", true), /class="code-wrap"[^>]*aria-pressed="true"/);
  // A block with no language, and plain text, has no label: "code" and "text" say nothing.
  for (const lang of ["", "text", "TXT", "plain", "plaintext"]) {
    assert.equal(codeLabel(lang), "");
    assert.doesNotMatch(codeHead(lang), /code-lang/);
    // Plain text reads as prose: its long lines wrap from the start.
    assert.ok(codeWraps(lang));
    assert.match(codeHead(lang), /class="code-wrap"[^>]*aria-pressed="true"/);
    assert.match(codeHead(lang), /class="code-copy"[^>]*aria-label="Copy code"/);
  }
  assert.ok(!codeWraps("bash"));
  assert.match(codeHead("<b>"), /<span class="code-lang">&lt;b&gt;<\/span>/);
  // The panel keeps the corner's room by the label's length.
  assert.deepEqual(codePanel("bash", "--aqua"), { classes: "code-block has-lang", style: "--lang-color: var(--aqua); --lang-chars: 4" });
  assert.deepEqual(codePanel("text", "--accent"), { classes: "code-block is-wrapped", style: "--lang-color: var(--accent); --lang-chars: 0" });
  assert.deepEqual(codePanel("bash", "--aqua", true).classes, "code-block has-lang is-wrapped");
});

test("the page's controls are buttons with names", () => {
  assert.match(codeHead("swift"), /<button type="button" class="code-copy"[^>]*aria-label="Copy code"><span class="icon" aria-hidden="true">/);
  const bar = findBar();
  assert.match(bar, /<input type="search"[^>]*aria-label="Find in note"/);
  assert.match(bar, /class="find-count" role="status" aria-live="polite"/);
  for (const name of ["Previous match", "Next match", "Close find"]) assert.match(bar, new RegExp(`<button type="button"[^>]*aria-label="${name}"`));
  assert.deepEqual(foldState("Plans", false), { label: "Fold “Plans”", expanded: "true" });
  assert.deepEqual(foldState("Plans", true), { label: "Unfold “Plans”", expanded: "false" });
  const canvas = canvasBar("Board");
  for (const name of ["Zoom out", "Zoom in", "Show the whole canvas"]) assert.match(canvas, new RegExp(`aria-label="${name}"`));
  assert.equal(zoomLabel("logo", false), "logo. Escape closes it.");
  assert.equal(zoomLabel("", true), "Diagram. Escape closes it.");
});

test("a task chip says its colour: overdue, priority, repeat", () => {
  assert.match(taskChip({ emoji: "📅", day: "2026-10-20", closed: false, today: "2026-10-25" }), /class="query-date is-late" role="img" aria-label="due 2026-10-20, overdue"/);
  assert.match(taskChip({ emoji: "📅", day: "2026-10-20", closed: true, today: "2026-10-25" }), /aria-label="due 2026-10-20"/);
  assert.match(taskChip({ emoji: "⏳", day: "2026-10-30", closed: false, today: "2026-10-25" }), /aria-label="scheduled 2026-10-30"/);
  assert.match(taskChip({ priority: "⏫" }), /role="img" aria-label="high priority">⇈/);
  assert.match(taskChip({ rule: " every week " }), /aria-label="repeats every week">every week/);
});

test("a base's views are tabs, and its cells and cards have names", () => {
  const tabs = baseTabs([{ name: "Table" }, { name: "Cards" }], 1);
  assert.match(tabs, /role="tablist" aria-label="Views"/);
  assert.match(tabs, /role="tab" class="base-tab" data-at="0" aria-selected="false" tabindex="-1"/);
  assert.match(tabs, /role="tab" class="base-tab is-active" data-at="1" aria-selected="true" tabindex="0"/);
  const rows = [{ path: "Notes/Inbox.md", cells: [{ check: true, parts: [] }] }];
  assert.match(renderView({ kind: "table", columns: ["Done"], groups: [{ rows }], count: 1 }), /<th scope="col" dir="auto">Done<\/th>.*aria-label="Done"/s);
  assert.match(renderView({ kind: "cards", columns: ["Done"], groups: [{ rows }], count: 1 }), /class="base-card" role="group" aria-label="Inbox"/);
});

test("a picture's zoom bar is a toolbar of named buttons", () => {
  const bar = imageBar();
  assert.match(bar, /role="toolbar" aria-label="Zoom"/);
  for (const name of ["Zoom out", "Zoom in", "Fit in the window", "Actual size"]) assert.match(bar, new RegExp(`<button type="button"[^>]*aria-label="${name}"`));
  assert.doesNotMatch(bar, /default app/);
  assert.match(imageBar({ external: true }), /<button type="button" class="image-external"[^>]*aria-label="Open in the default app">/);
  assert.equal(imageInfo(1200, 800, "245 KB", "PNG image"), "1200 × 800 · 245 KB · PNG image");
  assert.equal(imageInfo(0, 0, "3 KB", "SVG <image>"), "3 KB · SVG &lt;image&gt;");
});

test("a task's day is said as a reader says it, and only what needs the eye is marked", () => {
  const today = "2026-11-29";
  assert.equal(relativeDay("2026-11-29", today), "today");
  assert.equal(relativeDay("2026-11-30", today), "tomorrow");
  assert.equal(relativeDay("2026-11-28", today), "yesterday");
  assert.equal(relativeDay("2026-12-03", today), "Thu");
  assert.equal(relativeDay("2026-12-12", today), "12 Dec");
  assert.equal(relativeDay("2027-01-05", today), "5 Jan 2027");
  assert.equal(relativeDay("2026-11-24", today, true), "5 days late");
  assert.equal(relativeDay("2026-11-24", today), "5 days ago");
  assert.equal(relativeDay("2026-10-30", today), "4 weeks ago");
  assert.equal(relativeDay("2026-06-01", today), "6 months ago");
  // The chip shows the words and keeps the day itself in its tooltip.
  assert.match(taskChip({ emoji: "📅", day: "2026-11-24", closed: false, today }), /class="query-date is-late"[^>]*title="due 2026-11-24, overdue"[^>]*>5 days late</);
  assert.match(taskChip({ emoji: "⏳", day: "2026-11-24", closed: false, today }), /class="query-date is-scheduled is-slipped"/);
  assert.match(taskChip({ emoji: "⏳", day: today, closed: false, today }), /class="query-date is-scheduled is-today"[^>]*>today</);
  assert.match(taskChip({ emoji: "⏳", day: "2026-11-24", closed: true, today }), /class="query-date is-scheduled" /);
});

test("a task's own line is a span of its own, so a strike does not reach the tasks under it", () => {
  const html = render("- [x] parent 📅 2026-11-01\n    - [ ] child\n");
  assert.match(html, /<span class="task-line">parent 📅 2026-11-01<\/span>\s*<ul/);
  assert.match(html, /<span class="task-line">child<\/span>/);
});

test("link hints: every link has its own letters, as few as there can be, and none starts another", () => {
  assert.deepEqual(hintLabels(0), []);
  assert.deepEqual(hintLabels(3), ["a", "s", "d"]);
  // As many links as letters still have one letter each; one more and every hint has two.
  assert.deepEqual(hintLabels(HINT_LETTERS.length), [...HINT_LETTERS]);
  const ten = hintLabels(HINT_LETTERS.length + 1);
  assert.deepEqual(ten.slice(0, 3), ["aa", "as", "ad"]);
  assert.equal(ten.at(-1), "sa");
  for (const count of [1, 9, 26, 27, 676, 677, 2000]) {
    const labels = hintLabels(count);
    assert.equal(labels.length, count);
    assert.equal(new Set(labels).size, count, "no two links share a hint");
    assert.equal(new Set(labels.map((label) => label.length)).size, 1, "hints of one length: none is the start of another");
    assert.ok(labels.every((label) => [...label].every((letter) => HINT_LETTERS.includes(letter))));
  }
  assert.equal(hintLabels(HINT_LETTERS.length ** 2)[0].length, 2);
  assert.equal(hintLabels(HINT_LETTERS.length ** 2 + 1)[0].length, 3);
});

test("a link hint is for the eyes: hidden from a screen reader, with the letters typed dimmed", () => {
  assert.equal(linkHint("as"), '<span class="link-hint" aria-hidden="true">as</span>');
  assert.equal(linkHint("as", "a"), '<span class="link-hint" aria-hidden="true"><span class="is-typed">a</span>s</span>');
  // Letters that are not the hint's start dim nothing.
  assert.equal(linkHint("as", "d"), '<span class="link-hint" aria-hidden="true">as</span>');
  assert.equal(linkHint("<"), '<span class="link-hint" aria-hidden="true">&lt;</span>');
});
