// The colours of code: the languages the page knows, and the pieces the
// macOS editor paints, which must be those of the page.

import { test } from "node:test";
import assert from "node:assert/strict";
import { codeRoles, codeSpans, highlightCode } from "../src/code.js";
import { all } from "./css.mjs";

/** Each coloured piece as `role:text`. */
function read(code, lang) {
  const spans = codeSpans(code, lang);
  const out = [];
  for (let i = 0; i < spans.length; i += 3) out.push(`${spans[i + 2]}:${code.slice(spans[i], spans[i] + spans[i + 1])}`);
  return out;
}

test("each role holds the classes reader.css draws in its colour", () => {
  const colours = { keyword: "--code-keyword", string: "--code-string", literal: "--code-literal", comment: "--code-comment", key: "--code-key", punctuation: "--code-punctuation", deletion: "--red" };
  for (const [role, names] of Object.entries(codeRoles)) {
    const rule = all.find((rule) => rule.selector.includes(".hljs-") && rule.body.includes(`color: var(${colours[role]})`));
    assert.deepEqual(rule.selector.split(",").map((part) => part.trim()), names.map((name) => `.hljs-${name}`), role);
  }
});

test("the pieces are where the letters are", () => {
  assert.deepEqual(read("# c\nimage: nginx\nreplicas: 3", "yaml"), ["comment:# c", "key:image:", "string:nginx", "key:replicas:", "literal:3"]);
  // `<`, `&` and quotes are one letter each, and Persian and an emoji keep UTF-16 offsets.
  assert.deepEqual(read(`a < b && echo "🐼 سلام" '&amp;' --now`, "bash"), ["keyword:echo", `string:"🐼 سلام"`, "string:'&amp;'", "key:--now"]);
  // A string over lines is one string.
  assert.deepEqual(read('x = """a\nif b"""\n', "python"), ['string:"""a\nif b"""']);
  // A variable in a string has its own colour, and the string goes on after it.
  assert.deepEqual(read('echo "x $H y"', "bash"), ["keyword:echo", 'string:"x ', "key:$H", 'string: y"']);
});

test("a language no grammar knows has no colours", () => {
  assert.equal(codeSpans("x", "nope"), null);
  assert.equal(codeSpans("x", ""), null);
  assert.equal(highlightCode("x", "nope"), "");
  assert.deepEqual(codeSpans("if 1", "text"), []);
});

test("the languages of a vault are known", () => {
  const vault = "asm bash c cmake clojure console csharp dockerfile elixir erlang go graphql groovy haskell hcl http ini java javascript jinja json kotlin lua makefile markdown nginx nix powershell promql protobuf python ruby rust shell sql swift terraform toml ts typescript xml yaml zig";
  for (const language of vault.split(" ")) assert.notEqual(codeSpans("a", language), null, language);
});

test("hcl", () => {
  assert.deepEqual(read('resource "aws_x" "a" {\n  name  = "n-${var.x}" # c\n  count = 3\n  on    = a == b ? true : null\n}', "hcl"), [
    "keyword:resource", 'string:"aws_x"', 'string:"a"', "key:name", 'string:"n-${var.x}"', "comment:# c", "key:count", "literal:3", "key:on", "literal:true", "literal:null",
  ]);
  assert.deepEqual(read("x = <<-EOT\n  if a = 1\n  EOT\ny = 1", "tf"), ["key:x", "string:<<-EOT\n  if a = 1\n  EOT", "key:y", "literal:1"]);
});

test("zig", () => {
  assert.deepEqual(read('const s = @import("std"); // c\nvar x: u32 = 0x1F;\nconst t =\n    \\\\if a\n;', "zig"), [
    "keyword:const", "keyword:@import", 'string:"std"', "comment:// c", "keyword:var", "keyword:u32", "literal:0x1F", "keyword:const", "string:\\\\if a",
  ]);
});

test("promql", () => {
  assert.deepEqual(read('sum by (job) (rate(http_requests_total{code=~"5..", job!="a"}[5m])) > 0.5', "promql"), [
    "keyword:sum", "keyword:by", "keyword:rate", "key:code", 'string:"5.."', "key:job", 'string:"a"', "literal:5m", "literal:0.5",
  ]);
});

test("a long block without an end is quick", () => {
  for (const language of ["hcl", "zig", "promql", "yaml", "bash"]) {
    for (const code of ["a".repeat(12_000), 'a "b '.repeat(2_400), "a b ".repeat(3_000), "{ ".repeat(6_000)]) {
      const start = performance.now();
      codeSpans(code, language);
      const ms = performance.now() - start;
      assert.ok(ms < 1_000, `${language}, ${JSON.stringify(code.slice(0, 8))}: ${ms.toFixed(0)} ms`);
    }
  }
});
