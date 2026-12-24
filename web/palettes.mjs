// Writes the themes of `docs/specs/palettes.json` (daftar-linux; the app's copy
// is Sources/DaftarUI/Resources/palettes.json) into src/reader.css, between the
// two `themes` marks: each is the Daylight or the naz block with every colour
// changed as the table says. Run by `just palettes`; a test compares them.
import { readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const start = "/* themes: made by palettes.mjs from palettes.json, never by hand */\n";
const end = "/* end of themes */\n";

/** The declarations of [css] between [from] and the block's end that hold a colour of the palette. */
function colors(css, from) {
  const at = css.indexOf(from);
  return [...css.slice(at, css.indexOf("}", at)).matchAll(/(--[a-z0-9-]+): (#[0-9a-f]{6});/g)].map(([, name, value]) => [name, value]);
}

/** [css] with its themes made again from [table]. */
export function withThemes(css, table) {
  const made = [];
  for (const [key, attribute, scheme, from] of [
    ["light", "data-light-palette", "light", "/* Daylight */"],
    ["dark", "data-palette", "dark", "/* naz */"],
  ]) {
    const base = colors(css, from);
    for (const [id, theme] of Object.entries(table[key])) {
      const lines = base.map(([name, value]) => {
        if (!theme.colors[value]) throw new Error(`${id} says nothing of ${value} (${name})`);
        return `    ${name}: ${theme.colors[value]};\n`;
      });
      made.push(`/* ${theme.name} */\n@media screen and (prefers-color-scheme: ${scheme}) {\n  :root[${attribute}="${id}"] {\n${lines.join("")}  }\n}\n`);
    }
  }
  const from = css.indexOf(start), to = css.indexOf(end);
  if (from < 0 || to < from) throw new Error("reader.css has lost the marks of the themes");
  return css.slice(0, from + start.length) + made.join("\n") + css.slice(to);
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const file = new URL("src/reader.css", import.meta.url);
  const table = JSON.parse(readFileSync(process.argv[2], "utf8"));
  writeFileSync(file, withThemes(readFileSync(file, "utf8"), table));
}
