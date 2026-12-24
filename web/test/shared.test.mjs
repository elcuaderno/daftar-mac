// The reader's page is one source for the macOS and the Linux app: what is
// changed in one checkout is copied to the other. With both checkouts side by
// side, the shared files are compared; alone (in CI), there is nothing to
// compare with.

import { test } from "node:test";
import assert from "node:assert/strict";
import { existsSync, readFileSync, readdirSync } from "node:fs";

const here = new URL("../", import.meta.url);
const others = ["daftar-mac", "daftar-linux"].map((name) => new URL(`../../${name}/web/`, here)).filter((other) => other.href !== here.href && existsSync(new URL("src/reader.js", other)));

/** The Quick Look extension and the editor's code colours are the Mac's alone. */
const OWN = new Set(["src/quicklook.js", "src/editor-code.js", "test/quicklook.test.mjs"]);
const under = (root, folder) => readdirSync(new URL(folder, root), { withFileTypes: true }).flatMap((entry) => (entry.isDirectory() ? under(root, `${folder}/${entry.name}`) : [`${folder}/${entry.name}`]));
const files = (root) => ["src", "test"].flatMap((folder) => under(root, folder)).filter((file) => !OWN.has(file)).sort();
/** A file's bytes as they are, one letter a byte: a font is no text. */
const read = (root, file) => readFileSync(new URL(file, root), "latin1");

test("the shared files are the same in the other app", { skip: others.length === 0 && "the other app is not checked out beside this one" }, () => {
  for (const other of others) {
    assert.deepEqual(files(other), files(here));
    for (const file of files(here)) assert.ok(read(other, file) === read(here, file), `${file} is not the same in ${other.pathname}`);
    const versions = (root) => {
      const { dependencies, devDependencies } = JSON.parse(read(root, "package.json"));
      return { ...dependencies, ...devDependencies };
    };
    assert.deepEqual(versions(other), versions(here));
  }
});
