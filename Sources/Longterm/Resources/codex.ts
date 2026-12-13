import { ModelRuntime, type ExtensionAPI } from "@earendil-works/pi-coding-agent";

const provider = "openai-codex";

// Only a dedicated, short-lived Pi process loads this extension.
export default function (pi: ExtensionAPI) {
    pi.on("session_start", async (_, ctx) => {
        try {
            const models = await ModelRuntime.create({ refreshOnCreate: false, modelsPath: null });
            if (process.env.LONGTERM_CODEX_ACTION === "logout") {
                await models.logout(provider);
            } else {
                const signal = AbortSignal.timeout(5 * 60_000);
                await models.login(provider, "oauth", {
                    signal,
                    notify(event) {
                        if (event.type === "auth_url") ctx.ui.setStatus("codex.login", event.url);
                    },
                    async prompt(prompt) {
                        if (prompt.type === "select") return "browser";
                        // Pi also offers manual code entry. Wait for its loopback callback instead.
                        return new Promise<string>((_, reject) => {
                            signal.addEventListener("abort", () => reject(signal.reason), { once: true });
                        });
                    },
                });
            }
            ctx.ui.setStatus("codex.result", "ok");
        } catch {
            ctx.ui.setStatus("codex.result", "error");
        }
    });
}
