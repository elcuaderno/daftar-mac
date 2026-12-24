// The colours of reader.css as the page paints them, worked out in node: the
// palettes from `:root`, a rule's declarations by selector, and a CSS colour
// value (a hex, `var()`, `transparent`, `rgba()`, `color-mix()`) turned into
// red, green, blue and alpha, laid over the ground under it. The contrast
// tests read the file itself, so a palette or a rule changed later is
// measured again.

import { readFileSync } from "node:fs";

export const css = readFileSync(new URL("../src/reader.css", import.meta.url), "utf8").replace(/\/\*[\s\S]*?\*\//g, "");

/** The rules of [text], each `{ selector, body, media }`, with those inside an at-rule under its prelude. */
export function rules(text, media = "") {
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
    const body = text.slice(open + 1, close - 1);
    if (selector.startsWith("@media")) out.push(...rules(body, selector));
    else if (!selector.startsWith("@")) out.push({ selector, body, media });
    at = close;
  }
  return out;
}

export const all = rules(css);

/** The declarations of a rule's body, by property; the last of a property wins. */
export function declarations(body) {
  const out = {};
  for (const part of body.split(";")) {
    const colon = part.indexOf(":");
    if (colon > 0) out[part.slice(0, colon).trim()] = part.slice(colon + 1).trim();
  }
  return out;
}

const variables = (wanted) =>
  Object.assign({}, ...all.filter(wanted).map((rule) => Object.fromEntries(Object.entries(declarations(rule.body)).filter(([name]) => name.startsWith("--")))));
const dark = (rule) => rule.media.includes("prefers-color-scheme: dark");
export const daylight = variables((rule) => rule.selector === ":root" && !rule.media);
export const naz = { ...daylight, ...variables((rule) => rule.selector === ":root" && dark(rule)) };
export const soft = { ...naz, ...variables((rule) => rule.selector === ':root[data-palette="soft"]' && dark(rule)) };
/** A theme of `palettes.json` by its attribute on the root, over the palette it changes. */
const theme = (attribute, id, base) => ({ ...base, ...variables((rule) => rule.selector === `:root[${attribute}="${id}"]`) });
export const palettes = {
  Daylight: daylight, naz, "naz soft": soft,
  Albero: theme("data-light-palette", "albero", daylight), "Nítido": theme("data-light-palette", "nitido", daylight),
  "Carbón": theme("data-palette", "carbon", naz), "Nítido noche": theme("data-palette", "nitido-noche", naz),
};

const listed = (rule, selector) => rule.selector.split(",").map((part) => part.trim()).includes(selector);
const screenRules = all.filter((rule) => !rule.media);

/**
 * The declarations the page gives an element that [selectors] all match, in
 * the file's order (the later rule wins), outside any media query.
 */
export function styleOf(...selectors) {
  return Object.assign({}, ...screenRules.filter((rule) => selectors.some((selector) => listed(rule, selector))).map((rule) => declarations(rule.body)));
}

/**
 * The custom properties [palette] has under an element that [selectors]
 * match. As in CSS, a colour property is worked out where it is declared:
 * `--text-muted: var(--muted-on-tint)` under a callout takes the value
 * `--muted-on-tint` had at the root, made of the root's `--text-muted`.
 * [palette] may be what `scope` gave an element around this one: a date in
 * a callout is `scope(scope(palette, ".callout"), ".query-date")`.
 */
export function scope(palette, ...selectors) {
  const settle = (vars, parent) => {
    const out = { ...parent };
    for (const [name, value] of Object.entries(vars)) {
      if (!name.startsWith("--")) continue;
      try {
        const { r, g, b, a } = paint(value, { ...parent, ...vars, [name]: undefined });
        out[name] = `rgba(${r}, ${g}, ${b}, ${a})`;
      } catch {
        out[name] = value;
      }
    }
    return out;
  };
  return settle(styleOf(...selectors), settle(palette, palette));
}

/** Splits [text] at its commas that are outside parentheses. */
function args(text) {
  const out = [];
  let depth = 0;
  let start = 0;
  for (let i = 0; i < text.length; i++) {
    if (text[i] === "(") depth++;
    else if (text[i] === ")") depth--;
    else if (text[i] === "," && depth === 0) {
      out.push(text.slice(start, i).trim());
      start = i + 1;
    }
  }
  out.push(text.slice(start).trim());
  return out;
}

/** [value] as `{ r, g, b, a }` (0-255, alpha 0-1), with its `var()`s read from [vars]. */
export function paint(value, vars) {
  const text = (value ?? "").trim();
  let match;
  if ((match = /^var\((--[\w-]+)\s*(?:,(.*))?\)$/.exec(text))) {
    const found = vars[match[1]] ?? match[2];
    if (found === undefined) throw new Error(`${match[1]} has no value`);
    return paint(found, vars);
  }
  if ((match = /^#([0-9a-f]{6})$/i.exec(text))) {
    const [r, g, b] = [0, 2, 4].map((at) => parseInt(match[1].slice(at, at + 2), 16));
    return { r, g, b, a: 1 };
  }
  if (text === "transparent") return { r: 0, g: 0, b: 0, a: 0 };
  if ((match = /^rgba?\((.*)\)$/.exec(text))) {
    const [r, g, b, a = "1"] = args(match[1]);
    return { r: Number(r), g: Number(g), b: Number(b), a: Number(a) };
  }
  if ((match = /^color-mix\(in (srgb|oklch),(.*)\)$/s.exec(text))) {
    const [first, second] = args(match[2]).map((part) => {
      // A weight is a percentage, or a variable that holds one.
      const weight = /\s(\d+(?:\.\d+)?%|var\(--[\w-]+\))$/.exec(part);
      const percent = weight?.[1].startsWith("var(") ? vars[weight[1].slice(4, -1)] : weight?.[1];
      return { color: paint(weight ? part.slice(0, weight.index) : part, vars), weight: weight ? parseFloat(percent) / 100 : null };
    });
    const p = first.weight ?? (second.weight === null ? 0.5 : 1 - second.weight);
    const q = second.weight ?? 1 - p;
    const alpha = first.color.a * p + second.color.a * q;
    if (alpha === 0) return { r: 0, g: 0, b: 0, a: 0 };
    // A mix with nothing in it is the colour made see-through, in any space.
    // Two colours mix here only in sRGB, where a channel is the weighted mean
    // of the premultiplied channels.
    if (match[1] === "oklch" && first.color.a > 0 && second.color.a > 0) throw new Error(`${text}: a mix of two colours in oklch is not worked out here`);
    const channel = (name) => (first.color[name] * first.color.a * p + second.color[name] * second.color.a * q) / alpha;
    return { r: channel("r"), g: channel("g"), b: channel("b"), a: alpha };
  }
  throw new Error(`${text} is not a colour the contrast test can read`);
}

/** [top] laid over the opaque [ground], as the page composites it. */
export function over(top, ground) {
  const mixed = (name) => top[name] * top.a + ground[name] * (1 - top.a);
  return { r: mixed("r"), g: mixed("g"), b: mixed("b"), a: 1 };
}

function luminance({ r, g, b }) {
  const [lr, lg, lb] = [r, g, b].map((c) => c / 255).map((c) => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
  return 0.2126 * lr + 0.7152 * lg + 0.0722 * lb;
}

/** WCAG's contrast ratio of two colours, each a hex or a painted colour; a see-through text is laid over the ground first. */
export function contrast(a, b) {
  const ground = typeof b === "string" ? paint(b, {}) : b;
  const text = typeof a === "string" ? paint(a, {}) : a;
  const [light, darkest] = [luminance(text.a < 1 ? over(text, ground) : text), luminance(ground)].sort((x, y) => y - x);
  return (light + 0.05) / (darkest + 0.05);
}
