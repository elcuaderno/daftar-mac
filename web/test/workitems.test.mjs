import { test } from "node:test";
import assert from "node:assert/strict";
import { render, findFields, taskLabel, taskField, taskBlocked } from "../src/render.js";

// A task's fields and what blocks it in a note's own text (docs/specs/work-items.md, 4.1).

const links = { Alireza: "People/Alireza.md", Bayat: "Epics/Bayat.md" };

test("each field is read by its key, the first of each, in any case", () => {
  const text = "Ship [reason:: staging first] [WAITING :: [[Alireza]]] [epic:: [[Bayat]]] ⏳ 2026-12-02";
  assert.deepEqual(
    findFields(text).map((field) => [field.key, field.value]),
    [["reason", "staging first"], ["waiting", "[[Alireza]]"], ["epic", "[[Bayat]]"]],
  );
  // A later field with the same key is text; an empty one is none.
  assert.deepEqual(findFields("A [waiting:: x] B [waiting:: y] [epic:: ]").map((field) => [field.key, field.value]), [["waiting", "x"], ["epic", null]]);
  assert.deepEqual(findFields("A [due:: soon]"), []);
});

test("waiting and epic leave the text and follow the reason as marks", () => {
  const html = render("- [w] Ship [reason:: staging first] [waiting:: [[Alireza]]] [epic:: [[Bayat]]] ⏳ 2026-12-02", { links });
  assert.doesNotMatch(html, /waiting::|epic::|reason::/);
  const reason = html.indexOf('class="task-reason"');
  const waiting = html.indexOf('class="task-waiting"');
  const epic = html.indexOf('class="task-epic"');
  assert.ok(reason > 0 && waiting > reason && epic > waiting, html);
  assert.match(html, /<span class="task-waiting-mark" aria-hidden="true">👤<\/span> <a [^>]*data-path="People\/Alireza.md"/);
  assert.match(html, /<span class="task-epic" aria-label="Epic"><a [^>]*data-path="Epics\/Bayat.md"/);
});

test("a field in the middle of the text leaves the words around it", () => {
  const html = render("- [ ] Call [waiting:: Sara] the bank");
  assert.match(html, /Call <span class="task-waiting"[^>]*>.*Sara<\/span> the bank/);
});

test("the checkbox's name leaves every field out", () => {
  assert.equal(taskLabel("Ship [waiting:: Sara] [epic:: E] ⏳ 2026-12-02", " "), "Ship");
});

test("a task the app says is blocked shows a lock that names its blocker", () => {
  const note = "- [ ] A 🆔 a1\n- [ ] B ⛔ a1 [waiting:: Sara]";
  const html = render(note, { blocked: { 1: "A" } });
  assert.match(html, /<button type="button" class="task-blocked" data-blocked-line="1" aria-label="Blocked by A"><span aria-hidden="true">🔒<\/span> A<\/button>/);
  // After the fields, and only on the task the app named.
  assert.ok(html.indexOf("task-blocked") > html.indexOf("task-waiting"));
  assert.equal(html.match(/task-blocked/g).length, 1);
  // Not told, nothing is blocked.
  assert.doesNotMatch(render(note), /task-blocked/);
});

test("a blocked mark is text, never markup", () => {
  assert.match(taskBlocked("<b>x</b>", { line: 3, path: "T.md" }), /data-blocked-path="T.md"[^>]*>.*&lt;b&gt;x&lt;\/b&gt;<\/button>/);
  assert.equal(taskField("waiting", "Sara"), '<span class="task-waiting" aria-label="Waiting for"><span class="task-waiting-mark" aria-hidden="true">👤</span> Sara</span>');
});
