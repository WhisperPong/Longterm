import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

const providerId = "openai-codex";
// Catalog protocol version of the Codex client used for this integration.
const catalogURL = "https://chatgpt.com/backend-api/codex/models?client_version=0.177.1";

interface CatalogEntry {
    slug: string;
    display_name: string;
    priority: number;
    visibility: string;
    context_window?: number;
    input_modalities?: ("text" | "image")[];
    supported_reasoning_levels?: unknown[];
}

async function fetchCatalog(access: string) {
    const claims = JSON.parse(Buffer.from(access.split(".")[1], "base64url").toString());
    const account = claims["https://api.openai.com/auth"].chatgpt_account_id;
    const response = await fetch(catalogURL, {
        headers: {
            Authorization: `Bearer ${access}`,
            "ChatGPT-Account-Id": account,
            originator: "pi",
            Accept: "application/json",
        },
        redirect: "error",
        signal: AbortSignal.timeout(8000),
    });
    if (!response.ok) throw new Error(String(response.status));
    const { models }: { models: CatalogEntry[] } = await response.json();
    const seen = new Set<string>();
    return models
        .filter(model => model.visibility === "list" && model.slug)
        .sort((a, b) => a.priority - b.priority)
        .filter(({ slug }) => {
            if (seen.has(slug)) return false;
            seen.add(slug);
            return true;
        })
        .map(model => ({
            id: model.slug,
            name: model.display_name || model.slug,
            input: model.input_modalities ?? ["text"],
            contextWindow: model.context_window,
            reasoning: Boolean(model.supported_reasoning_levels?.length),
        }));
}

export function registerCodexModels(pi: ExtensionAPI) {
    pi.on("session_start", async (_, ctx) => {
        const registry = ctx.modelRegistry;
        const provider = registry.getProvider(providerId);
        if (!provider || !registry.getProviderAuthStatus(providerId).configured) return;

        const known = provider.getModels();
        let catalog: Awaited<ReturnType<typeof fetchCatalog>> = [];
        try {
            const cached = process.env.LONGTERM_CODEX_CATALOG;
            if (cached) {
                catalog = JSON.parse(cached);
            } else {
                const credential = await registry.getProviderAuth(providerId);
                if (!credential?.auth.apiKey) throw new Error("401");
                catalog = await fetchCatalog(credential.auth.apiKey);
                // switch_session rebuilds Pi's registry and reloads this extension in the same process.
                process.env.LONGTERM_CODEX_CATALOG = JSON.stringify(catalog);
                ctx.ui.setStatus("codex.catalog", process.env.LONGTERM_CODEX_CATALOG);
            }
        } catch (error) {
            process.env.LONGTERM_CODEX_CATALOG = "[]";
            const status = error instanceof Error ? error.message : "";
            ctx.ui.setStatus("codex.catalog-error", /^\d{3}$/.test(status) ? status : "unavailable");
        }

        // Pi's set_model resolves against this same registry. Keep its OAuth and streaming implementation.
        const models = catalog.map(entry => {
            const original = known.find(model => model.id === entry.id);
            const base = original ?? known.find(model => model.input.includes("image"))!;
            return {
                ...base,
                ...entry,
                contextWindow: entry.contextWindow ?? base.contextWindow,
                cost: original?.cost ?? { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
            };
        });
        pi.registerProvider({ ...provider, getModels: () => models, refreshModels: undefined });
    });
}
