// The reading caret's rules that need no page (`docs/specs/look.md` in
// daftar-linux, "Reader: the reading caret").
import { test } from "node:test";
import assert from "node:assert/strict";
import { letters, wordStart, nearest, arrowStep } from "../src/caret.js";

const texts = (text) => letters(text).map(({ start, end }) => text.slice(start, end));

test("a letter is a grapheme", () => {
  assert.deepEqual(texts("ab"), ["a", "b"]);
  // An emoji with a skin tone, and a family joined by ZWJ, are one letter each.
  assert.deepEqual(texts("a👋🏽b👨‍👩‍👧"), ["a", "👋🏽", "b", "👨‍👩‍👧"]);
  // A Persian letter with its mark is one.
  assert.deepEqual(texts("بِ"), ["بِ"]);
  assert.deepEqual(letters("x👋🏽"), [{ start: 0, end: 1 }, { start: 1, end: 5 }]);
});

test("w goes to the next word's start, b to this word's or the one before", () => {
  const line = [..."one two  three"];
  assert.equal(wordStart(line, 0, 1), 4);
  assert.equal(wordStart(line, 4, 1), 9);
  assert.equal(wordStart(line, 9, 1), -1);
  assert.equal(wordStart(line, 11, -1), 9);
  assert.equal(wordStart(line, 9, -1), 4);
  assert.equal(wordStart(line, 7, -1), 4);
  assert.equal(wordStart(line, 2, -1), 0);
  assert.equal(wordStart(line, 0, -1), -1);
  // From a space, forward is the next word.
  assert.equal(wordStart(line, 3, 1), 4);
});

test("the nearest place across the screen", () => {
  assert.equal(nearest([], 10), -1);
  assert.equal(nearest([0, 8, 16, 24], 13), 2);
  assert.equal(nearest([0, 8, 16, 24], 400), 3);
  assert.equal(nearest([0, 10], 5), 0);
});

test("an arrow goes right on the screen in either direction", () => {
  assert.equal(arrowStep("ArrowRight", false), 1);
  assert.equal(arrowStep("ArrowLeft", false), -1);
  assert.equal(arrowStep("ArrowRight", true), -1);
  assert.equal(arrowStep("ArrowLeft", true), 1);
  assert.equal(arrowStep("l", false), 0);
});
