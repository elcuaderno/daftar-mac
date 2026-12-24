// The themes in reader.css are those of `palettes.json`: the app's copy in
// daftar-mac, the spec itself in daftar-linux.
import test from "node:test";
import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { withThemes } from "../palettes.mjs";
import { palettes, contrast } from "./css.mjs";

const file = ["../../Sources/DaftarUI/Resources/palettes.json", "../../docs/specs/palettes.json"].map((path) => new URL(path, import.meta.url)).find(existsSync);
const css = readFileSync(new URL("../src/reader.css", import.meta.url), "utf8");
const table = JSON.parse(readFileSync(file, "utf8"));

test("the themes are made from palettes.json", () => {
  assert.equal(css, withThemes(css, table), "run `just palettes` in daftar-mac");
  for (const theme of [...Object.values(table.light), ...Object.values(table.dark)]) assert.ok(palettes[theme.name], theme.name);
});

test("the high contrast themes have seven to one", () => {
  for (const name of ["Nítido", "Nítido noche"]) {
    const palette = palettes[name];
    for (const ink of ["--text", "--text-muted", "--accent", "--link-color", "--em-color", "--red", "--code-inline", "--code-string", "--code-literal"]) {
      const ratio = contrast(palette[ink], palette["--background"]);
      assert.ok(ratio >= 7, `${ink} in ${name} is ${ratio.toFixed(2)}:1`);
    }
  }
});

test("a chosen theme is on the screen only, and the page takes both choices", () => {
  assert.match(css, /@media screen and \(prefers-color-scheme: light\) \{\s*:root\[data-light-palette="albero"\]/);
  assert.match(css, /:root, :root\[data-palette\], :root\[data-light-palette\] \{ --text-faint: var\(--text-muted\)/);
  const reader = readFileSync(new URL("../src/reader.js", import.meta.url), "utf8");
  assert.match(reader, /for \(const palette of \["palette", "lightPalette"\]\)/);
});
