// The card of a link's preview and of a footnote
// (`docs/specs/look.md` in daftar-linux, "Link preview" and "Footnote popover").
import { test } from "node:test";
import assert from "node:assert/strict";
import { render } from "../src/render.js";
import { previewHead, footnoteLabel, linkHead, linkTarget, linkAddress } from "../src/controls.js";

test("the card's head is the title, the heading the link names and the folder", () => {
  const head = previewHead({ title: "Plan", anchor: "Next", folder: "Work/2026" });
  assert.match(head, /<span class="preview-title" dir="auto">Plan<\/span>/);
  assert.match(head, /<span class="preview-anchor" dir="auto">› Next<\/span>/);
  assert.match(head, /<span class="preview-path">Work › 2026<\/span>$/);
  // A note at the vault's top has no folder, and a link to the note has no heading.
  assert.equal(previewHead({ title: "Plan" }), `<span class="preview-title" dir="auto">Plan</span>`);
  // A block id is shown without its mark.
  assert.match(previewHead({ title: "Plan", anchor: "^b1" }), /› b1</);
  assert.match(previewHead({ title: "a <b>" }), /a &lt;b&gt;/);
});

test("a link to no note has its name alone, marked as missing", () => {
  const head = previewHead({ title: "Nowhere", anchor: "Next", folder: "Work", missing: true });
  assert.equal(head, `<span class="preview-title is-missing" dir="auto">Nowhere</span>`);
});

test("a footnote shows where its reference is", () => {
  const html = render("a[^1]\n\n[^1]: The note.\n");
  // The number is a link to the footnote's item, which holds its text.
  const reference = /<sup class="footnote-ref"><a href="#(fn\d+)" id="fnref\d+" aria-label="Footnote 1">(\[\d+\])<\/a><\/sup>/.exec(html);
  assert.ok(reference);
  assert.equal(footnoteLabel(reference[2]), "Footnote 1");
  const item = new RegExp(`<li id="${reference[1]}" class="footnote-item"[^>]*><p[^>]*>The note\\.`).exec(html);
  assert.ok(item);
  // A reference with no footnote is no link: nothing opens.
  assert.doesNotMatch(render("a[^2]\n"), /footnote-ref/);
});

test("a web link's card says the site it goes to", () => {
  assert.equal(linkHead("https://example.org/a/b?x=1#top"), `<span class="preview-title" dir="ltr">example.org</span>`);
  // A port is part of where it goes; a page not over https says so.
  assert.equal(linkHead("http://localhost:8080/x"), `<span class="preview-title" dir="ltr">localhost:8080</span><span class="preview-path">not encrypted</span>`);
  // Who a mail is to, not what it says; a phone's number.
  assert.deepEqual(linkTarget("mailto:sara@example.org?subject=Hello%20there"), { host: "sara@example.org", kind: "mail" });
  assert.deepEqual(linkTarget("tel:+34600000000"), { host: "+34600000000", kind: "phone" });
  // Any other scheme is named: the app decides whether it opens it.
  assert.deepEqual(linkTarget("javascript:alert(1)"), { host: "alert(1)", kind: "javascript" });
  assert.deepEqual(linkTarget("obsidian://open?vault=x"), { host: "open", kind: "obsidian" });
});

test("a site of look-alike letters is shown as the browser names it", () => {
  // Cyrillic "а" in "аpple.com": the host is its xn-- form, never the letters.
  assert.equal(linkTarget("https://\u0430pple.com/login").host, "xn--pple-43d.com");
  assert.equal(linkTarget("https://xn--pple-43d.com/").host, "xn--pple-43d.com");
});

test("the card escapes what the note wrote", () => {
  assert.doesNotMatch(linkHead('mailto:<img src=x onerror=1>"@x.org'), /<img|"@/);
  assert.match(linkHead("not a url <b>"), /not a url &lt;b&gt;/);
});

test("the card prints the whole address, readable and never longer than the card", () => {
  assert.equal(linkAddress("https://example.org/a%20b/%D8%B3%D9%84%D8%A7%D9%85?x=1"), "https://example.org/a b/سلام?x=1");
  // A reserved character stays a code: `%2F` is not a `/` of the path.
  assert.equal(linkAddress("https://example.org/a%2Fb"), "https://example.org/a%2Fb");
  // A code that would hide something (a right-to-left override, a line break) is left as written.
  assert.equal(linkAddress("https://example.org/%E2%80%AEgpj.exe"), "https://example.org/%E2%80%AEgpj.exe");
  assert.equal(linkAddress("https://example.org/a%0Ab"), "https://example.org/a%0Ab");
  // A broken code is no error.
  assert.equal(linkAddress("https://example.org/100%"), "https://example.org/100%");
  const long = linkAddress("https://example.org/?q=" + "a".repeat(2000));
  assert.equal(long.length, 301);
  assert.ok(long.endsWith("…"));
});
