import { test } from "node:test";
import assert from "node:assert/strict";
import { render, dateField, taskLabel } from "../src/render.js";

// The date fields in the reading view (docs/specs/dates-ahead.md, 3).

const marks = (html) => [...html.matchAll(/<span class="date-field" role="img" title="([^"]*)" aria-label="\1">/g)].map((match) => match[1]);

test("a date field is a mark with its label and its day as the tooltip", () => {
  const html = render("- **Expires:** 2030-02-10 [expires:: 2030-02-10 Residence card]");
  assert.deepEqual(marks(html), ["Expires 2030-02-10, Residence card"]);
  assert.doesNotMatch(html, /expires::/);
  assert.deepEqual(marks(render("Lease [Expires ::2027-11-30]")), ["Expires 2027-11-30"]);
  assert.deepEqual(marks(render("[yearly:: 1990-05-04 Sara's birthday]")), ["Each year from 1990-05-04, Sara&#39;s birthday"]);
});

test("every field of a line counts, a table's cell and a task's line too", () => {
  assert.equal(marks(render("| A | B |\n| --- | --- |\n| [expires:: 2030-02-10 A] | x [yearly:: 1990-05-04 B] |")).length, 2);
  const task = render("- [ ] Renew [expires:: 2030-02-10 Card] the card 📅 2026-12-30");
  assert.equal(marks(task).length, 1);
  assert.match(task, /2026-12-30/);
  assert.equal(taskLabel("Renew [expires:: 2030-02-10 Card] the card 📅 2026-12-30", " "), "Renew the card");
});

test("a label with a link stays whole, and is text in the tooltip", () => {
  assert.deepEqual(marks(render('[expires:: 2030-02-10 [[Card|The "card"]] <b>]')), ["Expires 2030-02-10, The &quot;card&quot; &lt;b&gt;"]);
});

test("a day that is not real, and a field in code or in a comment, is no mark", () => {
  for (const text of ["[expires:: 2030-02-30]", "[expires:: soon]", "[expires:: 2030-02-109]", "[expires:: 2030-02-10", "`[expires:: 2030-02-10]`", "```text\n[expires:: 2030-02-10]\n```", "%% [expires:: 2030-02-10] %%"]) {
    assert.deepEqual(marks(render(text)), [], text);
  }
  assert.match(render("[expires:: 2030-02-30]"), /\[expires:: 2030-02-30\]/);
  assert.equal(dateField("[yearly:: 2000-02-29]")?.day, "2000-02-29");
  assert.equal(dateField("[yearly:: 2001-02-29]"), null);
});

test("a line of fields that never close is drawn at once", () => {
  const start = performance.now();
  render("[expires:: 2030-02-10 ".repeat(5000));
  assert.ok(performance.now() - start < 2000);
});
