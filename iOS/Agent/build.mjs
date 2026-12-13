import { build } from "esbuild";
import { readFile, writeFile } from "node:fs/promises";
import { resolve } from "node:path";

const output = "../Generated/LongtermAgent.js";
const { metafile } = await build({
    entryPoints: ["main.js"],
    outfile: output,
    nodePaths: [resolve("node_modules")],
    // The barrel also imports unrelated filesystem, proxy and session modules.
    alias: { "@earendil-works/pi-agent-core": resolve("node_modules/@earendil-works/pi-agent-core/dist/agent-loop.js") },
    bundle: true,
    minify: true,
    metafile: true,
    platform: "browser",
    target: "safari26",
    // Use TypeBox's interpreter even on hosts permitting dynamic function construction.
    plugins: [{
        name: "static-validation",
        setup(builder) {
            builder.onLoad({ filter: /typebox\/build\/system\/environment\/evaluate\.mjs$/ }, () => ({
                contents: 'export const CanEvaluate = () => false; export function Evaluate() { throw Error("Static validation only"); }',
            }));
        },
    }],
});

const code = await readFile(output, "utf8");
if (/\beval\(|\bnew Function\(|\bglobalThis\.Function\b|backend-api|node:child_process|import\(/.test(code)) {
    throw Error("The mobile bundle must be self-contained.");
}

const licenses = {
    "@earendil-works/pi-agent-core": "Pi",
    "@earendil-works/pi-ai": "Pi",
    "partial-json": "node_modules/partial-json/LICENSE",
    "typebox": "node_modules/typebox/license",
};
const included = new Set();
for (const [path, info] of Object.entries(metafile.outputs[output].inputs)) {
    const name = path.match(/node_modules\/((?:@[^/]+\/)?[^/]+)/)?.[1];
    if (!name || !info.bytesInOutput) continue;
    if (!licenses[name]) throw Error("Review the license for " + name);
    included.add(licenses[name]);
}
const mit = await readFile("../../LICENSE", "utf8");
const notices = await Promise.all([...included].map(async path => path === "Pi"
    ? "Pi (pi-agent-core, pi-ai)\n" + mit.replace("2026 WhisperPong", "2025 Mario Zechner")
    : path.split("/")[1] + "\n" + await readFile(path, "utf8")));

await writeFile("../Generated/Notices.txt", ["Longterm\n" + mit, ...notices].join("\n\n"));
