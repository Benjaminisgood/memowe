import { build } from "esbuild";
import { copyFile, readFile, writeFile } from "node:fs/promises";
const out = "../../mobile/assets/explorer/";
for (const entry of ["world", "district", "venue"])
  await build({
    entryPoints: [entry + ".js"],
    bundle: true,
    format: "iife",
    target: "es2020",
    minify: true,
    outfile: out + entry + ".min.js",
    legalComments: "eof",
  });
for (const file of ["maplibre-gl.js", "maplibre-gl.css"])
  await copyFile("node_modules/maplibre-gl/dist/" + file, out + file);
const licenses = [
  "three/LICENSE",
  "@dimforge/rapier3d-compat/LICENSE",
  "maplibre-gl/dist/LICENSE.txt",
];
await writeFile(
  out + "LICENSES.txt",
  (
    await Promise.all(
      licenses.map((file) => readFile("node_modules/" + file, "utf8")),
    )
  ).join("\n"),
);
