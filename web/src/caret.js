// The reading caret's rules: the letters of a text, where a word starts,
// which letter of a line is nearest a place across the screen, and which way
// an arrow goes. No DOM, so node tests them; the page (`reader.js`) measures
// and draws. The spec is `docs/specs/look.md` in daftar-linux, "Reader: the
// reading caret".

const segmenter = typeof Intl !== "undefined" && Intl.Segmenter ? new Intl.Segmenter(undefined, { granularity: "grapheme" }) : null;

/**
 * The letters of [text], each `{ start, end }` in UTF-16 units: a grapheme,
 * so an emoji or a Persian letter with its marks is one.
 */
export function letters(text) {
  if (segmenter) return [...segmenter.segment(text)].map(({ index, segment }) => ({ start: index, end: index + segment.length }));
  const out = [];
  let at = 0;
  for (const point of text) {
    out.push({ start: at, end: at + point.length });
    at += point.length;
  }
  return out;
}

const space = (letter) => /^\s*$/u.test(letter);

/**
 * The word start [step] words from [at] in [texts] (each letter's text, in
 * order): forward, the next letter that is no space after a space; back, the
 * start of the word [at] is in, or of the word before when [at] is at a
 * start. The first letter is a word's start. -1 past the end; 0 is as far
 * back as it goes, and -1 when [at] is there already.
 */
export function wordStart(texts, at, step) {
  const starts = (index) => index === 0 || (!space(texts[index]) && space(texts[index - 1]));
  if (step > 0) {
    for (let index = at + 1; index < texts.length; index++) if (starts(index)) return index;
    return -1;
  }
  if (at <= 0) return -1;
  for (let index = at - 1; index > 0; index--) if (starts(index)) return index;
  return 0;
}

/** The index of the place in [xs] nearest [x]; the first of two as near. -1 when [xs] is empty. */
export function nearest(xs, x) {
  let best = -1;
  for (let index = 0; index < xs.length; index++) {
    if (best < 0 || Math.abs(xs[index] - x) < Math.abs(xs[best] - x)) best = index;
  }
  return best;
}

/**
 * The letters an arrow [key] goes, in the order the text is written: in a
 * right-to-left block (`rtl`) → goes back, so it always goes right on the
 * screen. 0 for any other key.
 */
export function arrowStep(key, rtl) {
  const step = { ArrowLeft: -1, ArrowRight: 1 }[key] ?? 0;
  return rtl ? -step : step;
}
