// The languages of code blocks and their colours: one highlighter for the
// reader, Quick Look and the macOS editor, so a block looks the same being
// read and being written.

import hljs from "highlight.js/lib/common";
import clojure from "highlight.js/lib/languages/clojure";
import cmake from "highlight.js/lib/languages/cmake";
import django from "highlight.js/lib/languages/django";
import dockerfile from "highlight.js/lib/languages/dockerfile";
import elixir from "highlight.js/lib/languages/elixir";
import erlang from "highlight.js/lib/languages/erlang";
import groovy from "highlight.js/lib/languages/groovy";
import haskell from "highlight.js/lib/languages/haskell";
import http from "highlight.js/lib/languages/http";
import nginx from "highlight.js/lib/languages/nginx";
import nix from "highlight.js/lib/languages/nix";
import powershell from "highlight.js/lib/languages/powershell";
import protobuf from "highlight.js/lib/languages/protobuf";
import x86asm from "highlight.js/lib/languages/x86asm";

/** HCL, Terraform's language: highlight.js has no grammar of it. */
function hcl(hljs) {
  const interpolation = { scope: "subst", begin: /[$%]\{/, end: /\}/ };
  const string = { scope: "string", begin: /"/, end: /"/, illegal: /\n/, contains: [hljs.BACKSLASH_ESCAPE, interpolation] };
  interpolation.contains = [string, hljs.C_NUMBER_MODE];
  return {
    name: "HCL",
    aliases: ["terraform", "tf", "tfvars"],
    keywords: { keyword: "for in if else endif endfor", literal: "true false null" },
    contains: [
      hljs.HASH_COMMENT_MODE,
      hljs.C_LINE_COMMENT_MODE,
      hljs.C_BLOCK_COMMENT_MODE,
      hljs.END_SAME_AS_BEGIN({ scope: "string", begin: /<<-?\s*([A-Za-z_]\w*)$/, end: /^\s*([A-Za-z_]\w*)$/, contains: [interpolation] }),
      string,
      // `name = value`, and not `a == b`.
      { scope: "attr", begin: /[A-Za-z_][\w-]*(?=\s*=(?![=>]))/ },
      // A block's type: the first word of `resource "a" "b" {`.
      { scope: "keyword", begin: /^\s*[A-Za-z_][\w-]*(?=(\s+("[^"\n]*"|[A-Za-z_][\w-]*))*\s*\{)/ },
      hljs.C_NUMBER_MODE,
    ],
  };
}

/** Zig: highlight.js has no grammar of it. */
function zig(hljs) {
  return {
    name: "Zig",
    keywords: {
      $pattern: /[A-Za-z_]\w*/,
      keyword:
        "addrspace align allowzero and anyframe anytype asm async await break callconv catch comptime const continue defer else enum errdefer error export extern fn for if inline linksection noalias noinline nosuspend opaque or orelse packed pub resume return struct suspend switch test threadlocal try union unreachable usingnamespace var volatile while",
      type: "anyerror anyopaque bool c_char c_int c_long c_longdouble c_longlong c_short c_uint c_ulong c_ulonglong c_ushort comptime_float comptime_int f16 f32 f64 f80 f128 isize noreturn type usize void",
      literal: "true false null undefined",
    },
    contains: [
      hljs.C_LINE_COMMENT_MODE,
      // A line of a string over lines.
      { scope: "string", begin: /\\\\/, end: /$/ },
      hljs.QUOTE_STRING_MODE,
      hljs.APOS_STRING_MODE,
      { scope: "built_in", begin: /@[A-Za-z_]\w*/ },
      { scope: "type", begin: /\b[iu]\d+\b/ },
      { scope: "number", begin: /\b(0x[\da-fA-F_]+(\.[\da-fA-F_]+)?([pP][+-]?\d+)?|0o[0-7_]+|0b[01_]+|\d[\d_]*(\.\d[\d_]*)?([eE][+-]?\d+)?)/ },
    ],
  };
}

/** PromQL, Prometheus's queries: highlight.js has no grammar of it. */
function promql(hljs) {
  return {
    name: "PromQL",
    keywords: {
      keyword: "and or unless by without on ignoring group_left group_right offset bool atan2",
      built_in: "sum min max avg group stddev stdvar count count_values bottomk topk quantile limitk limit_ratio",
      literal: "inf nan",
    },
    contains: [
      hljs.HASH_COMMENT_MODE,
      hljs.QUOTE_STRING_MODE,
      hljs.APOS_STRING_MODE,
      { scope: "string", begin: /`/, end: /`/ },
      // A label before its matcher: `job="api"`, `code=~"5.."`.
      { scope: "attr", begin: /[A-Za-z_]\w*(?=\s*(=~|!~|!=|=(?!=)))/ },
      // An aggregation may have its labels first, `sum by (job) (…)`: those are keywords above.
      { scope: "built_in", begin: /\b(?!(?:and|or|unless|by|without|on|ignoring|group_left|group_right|offset|bool)\b)[a-z_][a-z0-9_]*(?=\s*\()/ },
      // `5m`, `1h30m`, `0.95`.
      { scope: "number", begin: /\b(\d+(ms|[smhdwy]))+\b|\b\d+(\.\d+)?([eE][+-]?\d+)?\b/ },
    ],
  };
}

const more = { clojure, cmake, django, dockerfile, elixir, erlang, groovy, haskell, http, nginx, nix, powershell, protobuf, x86asm, hcl, zig, promql };
for (const [name, grammar] of Object.entries(more)) hljs.registerLanguage(name, grammar);
hljs.registerAliases(["asm", "nasm"], { languageName: "x86asm" });

/** The code as highlight.js's HTML, or "" when no grammar knows [lang]. */
export function highlightCode(code, lang) {
  if (!lang || !hljs.getLanguage(lang)) return "";
  try {
    return hljs.highlight(code, { language: lang, ignoreIllegals: true }).value;
  } catch (error) {
    return "";
  }
}

/**
 * The part each class of highlight.js plays, for the editor, which has no
 * stylesheet: the groups are those of `reader.css` (a test compares them).
 */
export const codeRoles = {
  keyword: ["keyword", "selector-tag", "built_in", "type", "title", "name"],
  string: ["string", "template-string", "regexp", "addition"],
  literal: ["number", "literal", "symbol"],
  comment: ["comment", "quote"],
  key: ["attr", "attribute", "property", "meta", "section", "variable", "template-variable"],
  punctuation: ["punctuation", "operator"],
  deletion: ["deletion"],
};
const roleOf = new Map(Object.entries(codeRoles).flatMap(([role, names]) => names.map((name) => [`hljs-${name}`, role])));


/**
 * Where the coloured pieces of [code] are: `[start, length, role, …]`, flat,
 * in UTF-16 units, or null when no grammar knows [lang]. A class with no
 * colour of its own has that of the piece it is in, as in the page.
 */
export function codeSpans(code, lang) {
  if (!lang || !hljs.getLanguage(lang)) return null;
  const spans = [];
  const open = [];
  let at = 0;
  for (const [piece, classes, close] of highlightCode(code, lang).matchAll(/<span class="([^"]*)">|(<\/span>)|[^<]+/g)) {
    if (classes !== undefined) {
      open.push(roleOf.get(classes.split(" ")[0]) ?? open.at(-1));
    } else if (close) {
      open.pop();
    } else {
      const length = piece.replace(/&(amp|lt|gt|quot|#x27);/g, " ").length;
      const role = open.at(-1);
      if (role) {
        // A piece that goes on in the same colour is one span.
        const last = spans.length - 3;
        if (last >= 0 && spans[last + 2] === role && spans[last] + spans[last + 1] === at) spans[last + 1] += length;
        else spans.push(at, length, role);
      }
      at += length;
    }
  }
  return spans;
}
