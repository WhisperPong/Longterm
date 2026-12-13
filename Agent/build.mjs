import { build } from "esbuild";
import { copyFile, mkdir, readFile, writeFile } from "node:fs/promises";
import { resolve } from "node:path";
import { MODELS } from "./node_modules/@earendil-works/pi-ai/dist/models.generated.js";

const output = "../Shared/Resources/Generated/LongtermAgent.js";
const { metafile } = await build({
    entryPoints: ["main.js"],
    outfile: output,
    nodePaths: [resolve("node_modules")],
    // The barrel also imports unrelated filesystem, proxy and session modules.
    alias: {
        "@earendil-works/pi-agent-core": resolve("node_modules/@earendil-works/pi-agent-core/dist/agent-loop.js"),
        "pi-compaction": resolve("node_modules/@earendil-works/pi-agent-core/dist/harness/compaction/compaction.js"),
    },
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
    throw Error("The agent bundle must be self-contained.");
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
const mit = await readFile("../LICENSE", "utf8");
const notices = await Promise.all([...included].map(async path => path === "Pi"
    ? "Pi (pi-agent-core, pi-ai)\n" + mit.replace("2026 WhisperPong", "2025 Mario Zechner")
    : path.split("/")[1] + "\n" + await readFile(path, "utf8")));

const icons = "../Shared/Resources/Icons";
notices.push("Lobe Icons\n" + await readFile(icons + "/LobeIcons-LICENSE.txt", "utf8"));
await writeFile("../Shared/Resources/Generated/Notices.txt", ["Longterm\n" + mit, ...notices].join("\n\n"));

// Export only display metadata from the pinned Pi catalog. All requests stay in Swift.
const providers = ["openai", "anthropic", "google", "deepseek", "openrouter"];
const models = providers.flatMap(provider => Object.values(MODELS[provider])
    .filter(({ id }) => !/(?:^|[-/])(realtime|image|live|computer-use|deep-research|robotics)(?:-|$)/.test(id))
    .map(({ id, name, contextWindow, maxTokens }) => ({ provider, id, name, contextWindow, maxTokens })));
await writeFile("../Shared/Resources/Generated/ProviderModels.json", JSON.stringify(models));

const catalog = "../Shared/Resources/Generated/ProviderIcons.xcassets";
const info = { author: "xcode", version: 1 };
await mkdir(catalog, { recursive: true });
await writeFile(catalog + "/Contents.json", JSON.stringify({ info }));
for (const name of ["codex", "openai", "anthropic", "gemini", "deepseek", "openrouter"]) {
    const dir = catalog + "/provider-" + name + ".imageset";
    const filename = name + ".svg";
    await mkdir(dir, { recursive: true });
    await copyFile(icons + "/" + filename, dir + "/" + filename);
    await writeFile(dir + "/Contents.json", JSON.stringify({
        images: [{ idiom: "universal", filename }], info, properties: { "preserves-vector-representation": true },
    }));
}
