// The markup of the page's own controls: the code header, the find bar,
// the fold chevron, the task chips, the base tabs. Each is a real button
// or has a role and a name, so VoiceOver and the keyboard reach it. Kept
// apart from the page runtime so node can test it.

import { escapeHtml as escape, renderInline, taskField, taskBlocked, taskLabel, isClosed, writtenInPersian } from "./render.js";
import { isJalaliRule, isPersianText, jalaliDate, jalaliRelativeDay, jalaliRuleText } from "./jalali.js";

/**
 * The language a code block names, as its corner says it: none for a block
 * with no language and for `text`, which says nothing a reader needs.
 */
export function codeLabel(lang) {
  const name = String(lang ?? "").trim();
  return /^(text|txt|plain|plaintext)?$/i.test(name) ? "" : name;
}

/** A block of plain text, with or without the word, reads as prose: its long lines wrap unless the person says otherwise. */
export function codeWraps(lang) {
  return codeLabel(lang) === "";
}

/**
 * What stands in a code block's corner: its language, when it says
 * something, then a button that wraps its long lines or lets them scroll
 * ([wrapped] is how they are now) and a Copy button.
 */
export function codeHead(lang, wrapped = codeWraps(lang)) {
  const label = codeLabel(lang);
  return (
    (label ? `<span class="code-lang">${escape(label)}</span>` : "") +
    `<button type="button" class="code-wrap" title="Wrap long lines" aria-label="Wrap long lines" aria-pressed="${wrapped ? "true" : "false"}"><span class="icon" aria-hidden="true"></span></button>` +
    `<button type="button" class="code-copy" title="Copy" aria-label="Copy code"><span class="icon" aria-hidden="true"></span><span class="label">Copy</span></button>`
  );
}

/**
 * A code block's panel around its `<pre>`, opened: its classes and the
 * language's colour and length, which `reader.css` keeps the corner's room
 * by. Quick Look writes it on a string, the page sets the same on its element.
 */
export function codePanel(lang, color, wrapped = codeWraps(lang)) {
  const label = codeLabel(lang);
  const classes = ["code-block", label && "has-lang", wrapped && "is-wrapped"].filter(Boolean).join(" ");
  return { classes, style: `--lang-color: var(${color}); --lang-chars: ${[...label].length}` };
}

/** The find bar: a search field, its count (said as it changes), and three buttons. */
export function findBar() {
  return (
    `<span class="find-icon" aria-hidden="true"></span><input type="search" placeholder="Find in note" aria-label="Find in note" spellcheck="false">` +
    `<span class="find-count" role="status" aria-live="polite"></span>` +
    `<button type="button" class="find-previous" title="Previous (⇧⌘G)" aria-label="Previous match"></button>` +
    `<button type="button" class="find-next" title="Next (⌘G)" aria-label="Next match"></button>` +
    `<button type="button" class="find-close" title="Close (Esc)" aria-label="Close find"></button>`
  );
}

/** The fold chevron's attributes for a heading's [text], open or shut. */
export function foldState(text, shut) {
  return { label: `${shut ? "Unfold" : "Fold"} “${text}”`, expanded: shut ? "false" : "true" };
}

/**
 * What a folded section holds, in a few words after its heading: how its
 * text [first] begins, and how much is under it. A section of headings only
 * says how many; one with nothing to say is "…".
 */
export function foldHint(first, words, sections) {
  const limit = 64;
  let start = first.trim();
  if (start.length > limit) {
    const cut = start.slice(0, limit);
    start = (cut.includes(" ") ? cut.slice(0, cut.lastIndexOf(" ")) : cut).replace(/[\s.,;:!?،؛]+$/, "") + "…";
  }
  // The words are counted when the beginning does not show them all.
  const shown = start ? start.split(/\s+/).length : 0;
  const parts = [];
  if (start) parts.push(start);
  if (words > shown || start.endsWith("…")) parts.push(words === 1 ? "1 word" : `${words} words`);
  if (sections > 0) parts.push(sections === 1 ? "1 section" : `${sections} sections`);
  return parts.join(" · ") || "…";
}

/** The days a task is planned for, which a Jalali task shows as Jalali days. */
const PLANNED = new Set(["📅", "⏳", "🛫"]);
const DATE_WORDS = { "📅": "due", "⏳": "scheduled", "🛫": "starts", "✅": "done", "❌": "cancelled", "➕": "created" };
const META_KIND = { "📅": "is-due", "⏳": "is-scheduled", "🛫": "is-start", "✅": "is-done", "❌": "is-cancelled", "➕": "is-created" };
export const PRIORITY = { "🔺": ["highest", "⇈!"], "⏫": ["high", "⇈"], "🔼": ["medium", "↑"], "🔽": ["low", "↓"], "⏬": ["lowest", "⇊"] };

const WEEKDAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const count = (n, word) => `${n} ${word}${n === 1 ? "" : "s"}`;
const span = (days) => (days < 14 ? count(days, "day") : days < 70 ? count(Math.floor(days / 7), "week") : count(Math.floor(days / 30), "month"));

/**
 * A day as a reader says it, as the app's lists do (`RelativeDay` in
 * TaskLists.swift): "today", "tomorrow", "Thu" in the coming week,
 * "12 Dec" after it; "yesterday", then "5 days late" for a due day that
 * passed and "5 days ago" for any other.
 */
export function relativeDay(day, today, due = false) {
  const at = (iso) => Date.UTC(+iso.slice(0, 4), +iso.slice(5, 7) - 1, +iso.slice(8, 10));
  const days = Math.round((at(day) - at(today)) / 86400000);
  if (Number.isNaN(days)) return day;
  if (days === 0) return "today";
  if (days === 1) return "tomorrow";
  if (days === -1) return "yesterday";
  if (days >= 2 && days <= 6) return WEEKDAYS[new Date(at(day)).getUTCDay()];
  if (days >= 7) {
    const text = `${+day.slice(8, 10)} ${MONTHS[+day.slice(5, 7) - 1]}`;
    return day.slice(0, 4) === today.slice(0, 4) ? text : `${text} ${day.slice(0, 4)}`;
  }
  return `${span(-days)} ${due ? "late" : "ago"}`;
}

/**
 * One of the Tasks plugin's fields as a chip: a date, a repeat rule or a
 * priority. A date is said as a reader says it, with the day itself in
 * its tooltip; its icon is its kind (`chips.css`), and only what needs
 * the eye has a colour: a late due date, a day that is today, a
 * scheduled day that slipped. A screen reader hears the kind and the day.
 * With [jalali], the task repeats by Jalali months, and its planned days
 * read as Jalali days. With [persian] (a Jalali task, or one written in
 * Persian), its chips read right to left and say their days in Persian.
 */
export function taskChip({ emoji, day, rule, priority, closed, today, jalali = false, persian = jalali }) {
  if (priority) {
    const [name, arrow] = PRIORITY[priority];
    return `<span class="task-priority is-${name}" title="${name} priority" role="img" aria-label="${name} priority">${arrow}</span>`;
  }
  // A Jalali or Persian task's chips read right to left, in Persian
  // (`jalali-dates-on-tasks.md` §3); the labels stay English and Gregorian.
  const rtl = persian ? ' dir="rtl"' : "";
  // [rule] comes from text escaped already.
  if (rule !== undefined) {
    const text = jalali ? jalaliRuleText(rule) : null;
    const said = text ? ` title="repeats ${rule.trim()}" lang="fa"` : "";
    return `<span class="query-date is-repeat" role="img" aria-label="repeats ${rule.trim()}"${said}${rtl}>${text ?? rule.trim()}</span>`;
  }
  let kind = META_KIND[emoji];
  const late = kind === "is-due" && !closed && day < today;
  const slipped = kind === "is-scheduled" && !closed && day < today;
  const now = (kind === "is-due" || kind === "is-scheduled" || kind === "is-start") && !closed && day === today;
  if (late) kind = "is-late";
  if (kind === "is-due" && closed) kind = "is-past";
  const classes = [kind, slipped && "is-slipped", now && "is-today"].filter(Boolean).join(" ");
  const words = `${DATE_WORDS[emoji]} ${day}${late ? ", overdue" : ""}`;
  // A Jalali task's planned day is its Jalali day (`jalali-dates-on-tasks.md`).
  const named = jalali && PLANNED.has(emoji) ? jalaliDate(day) : null;
  if (named) return `<span class="query-date ${classes}" role="img" aria-label="${words}" title="${words}" data-day="${day}" dir="rtl" lang="fa">${named}</span>`;
  // What it did, said in Persian: `۵ هفته پیش`.
  const said = persian ? jalaliRelativeDay(day, today, kind === "is-late") : null;
  if (said) return `<span class="query-date ${classes}" role="img" aria-label="${words}" title="${words}" data-day="${day}" dir="rtl" lang="fa">${said}</span>`;
  return `<span class="query-date ${classes}" role="img" aria-label="${words}" title="${words}" data-day="${day}"${rtl}>${relativeDay(day, today, kind === "is-late")}</span>`;
}

/**
 * A task of a query's result as a list item: its box, named by its task as
 * a note's own is, its words, its fields and dates, and the note it is in.
 * [links] are the result's, and [today] is the day a date is late against.
 */
export function queryTask(task, { links = {}, today }) {
  const closed = task.closed ?? isClosed(task.status);
  const checked = closed ? " checked" : "";
  const jalali = isJalaliRule(task.recurring);
  const persian = jalali || isPersianText(task.text);
  const inline = (text) => renderInline(text, { path: task.path, links });
  // Each date as a chip in its own colour; a due date in the past is red.
  const chip = (emoji, day) => taskChip({ emoji, day: escape(day), closed, today, jalali, persian });
  const dates = [
    task.due && chip("📅", task.due),
    task.scheduled && chip("⏳", task.scheduled),
    task.done && chip("✅", task.done),
    // That it repeats and its priority, as a note's own task line shows them.
    task.recurring && taskChip({ rule: escape(task.recurring), jalali, persian }),
    task.priority && taskChip({ priority: task.priority }),
  ].filter(Boolean).join("");
  return (
    `<li class="task-list-item${checked ? " is-checked" : ""}" data-task="${escape(task.status)}" dir="auto">` +
    `<input type="checkbox" class="task-list-item-checkbox" data-path="${escape(task.path)}" data-line="${task.line}" data-status="${escape(task.status)}"${checked} aria-label="${escape(taskLabel(task.text, task.status, task.statusName))}">` +
    `<span class="query-text"${writtenInPersian(task.text) ? ' lang="fa"' : ""}>${inline(task.text)}</span>` +
    // A status of the vault's own by its name, and the reason, muted.
    (task.statusName ? ` <span class="task-status-name">${escape(task.statusName)}</span>` : "") +
    // Then who it waits for, its epic and what blocks it (docs/specs/work-items.md, 4.1).
    ["reason", "waiting", "epic"]
      .filter((key) => task[key])
      .map((key) => (key === "epic" ? "" : " ") + taskField(key, inline(task[key])))
      .join("") +
    (task.blocked ? taskBlocked(task.blocked, { line: task.line, path: task.path }) : "") +
    (dates ? ` <span class="query-dates">${dates}</span>` : "") +
    // The note's name opens the note at this task, not at its top.
    ` <a class="internal-link query-source" href="#" data-path="${escape(task.path)}" data-line="${task.line}">${escape(task.title)}</a></li>`
  );
}

/** A box's name without its status, which a tick changes. */
const boxWords = (name) => String(name ?? "").replace(/, (?:in progress|cancelled|status .)$/u, "");

/**
 * Which of [boxes] is the one that had the focus before the page was drawn
 * again: the task of the same note with the same words, the nearest to its
 * line (a repeating task leaves its next one on the line above), else the
 * one on its line. In a query's result a task that left it gives the focus
 * to the one now at its place. Each is `{ path, line, name }`, [held] with
 * `at`, its place, and `query`. -1 for none.
 */
export function sameBox(held, boxes) {
  const here = boxes.map((box, at) => ({ ...box, at })).filter((box) => box.path === held.path);
  const same = here.filter((box) => boxWords(box.name) === boxWords(held.name)).sort((a, b) => Math.abs(a.line - held.line) - Math.abs(b.line - held.line));
  const found = same[0] ?? here.find((box) => box.line === held.line);
  if (found) return found.at;
  return held.query ? Math.min(held.at, boxes.length - 1) : -1;
}

/** A base's views as tabs: a tab list, the chosen tab selected and the only one in the Tab order. */
export function baseTabs(views, chosen) {
  const tabs = views
    .map((view, at) => {
      const on = at === chosen;
      return `<button type="button" role="tab" class="base-tab${on ? " is-active" : ""}" data-at="${at}" aria-selected="${on}" tabindex="${on ? 0 : -1}" dir="auto">${escape(view.name)}</button>`;
    })
    .join("");
  return `<div class="base-tabs" role="tablist" aria-label="Views">${tabs}</div>`;
}

/** The canvas's buttons, each with a name; − and + are not words. */
export function canvasBar(title) {
  return (
    `<div class="canvas-bar" role="toolbar" aria-label="Canvas"><span class="canvas-title" dir="auto">${escape(title)}</span>` +
    `<button type="button" class="canvas-zoom-out" title="Zoom out (−)" aria-label="Zoom out">−</button>` +
    `<button type="button" class="canvas-zoom-in" title="Zoom in (+)" aria-label="Zoom in">+</button>` +
    `<button type="button" class="canvas-fit" title="Show the whole canvas (0)" aria-label="Show the whole canvas">Fit</button></div>`
  );
}

/** What a picture opened large is called: its alt text or its diagram's name, or "Picture". */
export function zoomLabel(name) {
  return `${name ? name : "Picture"}. Escape closes it.`;
}

/** What a picture or a diagram does with a key, for a screen reader: its role says only that it is an image. */
export const ZOOM_HINT = "Enter opens it large";

/**
 * A diagram's name for a screen reader, when its source gives none
 * (`accTitle`): its [kind], as Mermaid names it, and the [words] drawn in
 * it, each once and in order, no more than [limit] letters of them.
 */
export function diagramLabel(kind, words, limit = 200) {
  const name = String(kind ?? "").replace(/[-_]+/g, " ").trim();
  const title = name && !/chart|graph|diagram|map/i.test(name) ? `${name} diagram` : name || "diagram";
  const texts = [...new Set(words.map((word) => word.replace(/\s+/g, " ").trim()).filter(Boolean))].join(", ");
  const shown = texts.length > limit ? `${texts.slice(0, limit)}…` : texts;
  return title[0].toUpperCase() + title.slice(1) + (shown ? `: ${shown}` : "");
}

/**
 * The bar of a picture: zoom out, the zoom in words, zoom in, fit, 100 %,
 * and on a picture file's own page, a button that opens it in its own app;
 * on one opened large from a note, a button that closes it.
 */
export function imageBar({ external = false, close = false } = {}) {
  return (
    `<div class="image-bar" role="toolbar" aria-label="Zoom">` +
    `<button type="button" data-zoom="out" title="Zoom out (−)" aria-label="Zoom out">−</button>` +
    `<span class="image-percent" aria-label="Zoom">100 %</span>` +
    `<button type="button" data-zoom="in" title="Zoom in (+)" aria-label="Zoom in">+</button>` +
    `<button type="button" data-zoom="fit" title="Fit in the window (0)" aria-label="Fit in the window">Fit</button>` +
    `<button type="button" data-zoom="actual" title="Actual size (1)" aria-label="Actual size">1:1</button>` +
    (external ? `<button type="button" class="image-external" title="Open in the default app" aria-label="Open in the default app">Open in Default App</button>` : "") +
    (close ? `<button type="button" class="image-close" title="Close (Esc)" aria-label="Close">✕</button>` : "") +
    `</div>`
  );
}

/** The line under a picture file: "1200 × 800 · 245 KB · PNG image", with what is known. */
export function imageInfo(width, height, size, type) {
  const parts = [];
  if (width > 0 && height > 0) parts.push(`${width} × ${height}`);
  if (size) parts.push(size);
  if (type) parts.push(type);
  return escape(parts.join(" · "));
}

/**
 * The section bar's path: a button for each heading, the last one the place
 * being read. [path] are the headings' texts; each heading takes its own
 * direction. No button is a Tab stop: the bar has no key. `…` stands for the
 * parents left out when the path is too wide, and is shown only then.
 */
export function sectionCrumbs(path) {
  const separator = `<span class="section-sep" aria-hidden="true">›</span>`;
  const crumbs = path.map((text, at) => {
    const last = at === path.length - 1;
    return `<button type="button" tabindex="-1" class="section-crumb${last ? " is-last" : ""}" data-at="${at}" dir="auto"${last ? ` aria-current="location"` : ""}>${escape(text)}</button>`;
  });
  return `<span class="section-dots" aria-hidden="true" hidden>…${separator}</span>` + crumbs.join(separator);
}

/**
 * The head of a link's preview card: the note's title, the heading the link
 * names, and the note's folder as `A › B` at the end side. A link to no note
 * has its name alone, faint.
 */
export function previewHead({ title, anchor = "", folder = "", missing = false }) {
  return (
    `<span class="preview-title${missing ? " is-missing" : ""}" dir="auto">${escape(title)}</span>` +
    (anchor && !missing ? `<span class="preview-anchor" dir="auto">› ${escape(anchor.replace(/^\^/, ""))}</span>` : "") +
    (folder && !missing ? `<span class="preview-path">${escape(folder.split("/").join(" › "))}</span>` : "")
  );
}

/**
 * The address a link was written with. A link in a diagram is an SVG
 * element: its `href` is an object, not a string, and can be an `xlink:href`.
 */
export function addressOf(link) {
  return link.getAttribute("href") ?? link.getAttributeNS("http://www.w3.org/1999/xlink", "href") ?? "";
}

/** What a link that leaves the app is, in a word, by its scheme; a web link over https needs none. */
const LINK_KINDS = { "http:": "not encrypted", "mailto:": "mail", "tel:": "phone", "sms:": "message", "geo:": "map" };

/**
 * Where a link that leaves the app goes, read as the browser reads it:
 * `host` is the site (as the browser names it, so a host of look-alike
 * letters is its `xn--` form), or the address of a mail and the number of a
 * phone link; `kind` is the word for its scheme. An address that cannot be
 * read is its own text.
 */
export function linkTarget(url) {
  const text = String(url).trim();
  let parsed;
  try {
    parsed = new URL(text);
  } catch {
    return { host: text.slice(0, 80), kind: "" };
  }
  const kind = LINK_KINDS[parsed.protocol] ?? (parsed.protocol === "https:" ? "" : parsed.protocol.slice(0, -1));
  if (parsed.host) return { host: parsed.host, kind };
  // `mailto:a@b.org?subject=x`: who it is to, not what it says.
  const to = parsed.pathname.split(/[?;]/)[0];
  return { host: plainAddress(to) || text.slice(0, 80), kind };
}

/** The head of a web link's card: where it goes, and what kind of link it is at the end side. */
export function linkHead(url) {
  const { host, kind } = linkTarget(url);
  return `<span class="preview-title" dir="ltr">${escape(host)}</span>` + (kind ? `<span class="preview-path">${escape(kind)}</span>` : "");
}

/** Marks that change how text reads or shows nothing: an address with one is shown as it is written. */
const UNSEEN = /[\u0000-\u001f\u007f-\u009f\u00ad\u061c\u200b-\u200f\u2028-\u202e\u2060-\u2069\ufeff]/;

/** [text] with its percent codes read, when that hides nothing; else as it is. */
function plainAddress(text) {
  try {
    const plain = decodeURI(text);
    return UNSEEN.test(plain) ? text : plain;
  } catch {
    return text;
  }
}

/**
 * The whole address of a link, as the card prints it: its percent codes
 * read (`%20` is a space, a Persian path is Persian), and no more than
 * [limit] characters, so the card never scrolls. It is only printed: the
 * card asks no site for anything.
 */
export function linkAddress(url, limit = 300) {
  const plain = plainAddress(String(url).trim());
  return plain.length > limit ? plain.slice(0, limit) + "…" : plain;
}

/** What the footnote popover's head says for a reference drawn as `[1]`: "Footnote 1". */
export function footnoteLabel(reference) {
  return `Footnote ${reference.replace(/[[\]]/g, "").trim()}`;
}

/** What a screen reader says when a footnote's popover opens: its label and its text, no more than [limit] letters of it. */
export function footnoteWords(reference, text, limit = 300) {
  const words = text.replace(/\s+/g, " ").trim();
  return `${footnoteLabel(reference)}: ${words.length > limit ? `${words.slice(0, limit)}…` : words}`;
}

/** The letters of a link's hint: the home row first, so the first links of a page are under the fingers, then the rows above and below it. */
export const HINT_LETTERS = "asdfghjklqwertyuiopzxcvbnm";

/**
 * The hints of [count] links, in the page's order: every hint as long as
 * the others, and as short as the letters allow, so no hint starts another
 * and the last letter typed always decides.
 */
export function hintLabels(count, letters = HINT_LETTERS) {
  if (count <= 0) return [];
  let length = 1;
  while (letters.length ** length < count) length++;
  return Array.from({ length: count }, (_, index) => {
    let label = "";
    for (let place = length - 1, rest = index; place >= 0; place--, rest = Math.floor(rest / letters.length)) label = letters[rest % letters.length] + label;
    return label;
  });
}

/**
 * A link's hint as it is drawn over the link: the letters typed so far
 * dimmed, the ones still to type after them. It is for the eyes and the
 * keys: a screen reader has the links themselves.
 */
export function linkHint(label, typed = "") {
  const done = label.startsWith(typed) ? typed.length : 0;
  return `<span class="link-hint" aria-hidden="true">${done ? `<span class="is-typed">${escape(label.slice(0, done))}</span>` : ""}${escape(label.slice(done))}</span>`;
}
