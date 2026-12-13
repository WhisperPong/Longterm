import "./primitives.js";
import { runAgentLoop } from "@earendil-works/pi-agent-core";
import { registerPlanTools } from "../../Sources/Longterm/Resources/plan.ts";
import { streamModel } from "./model.js";

// A new JSContext owns exactly one turn. Swift is responsible for networking and storage.
const queue = [];
let receive;
globalThis.takeEvents = () => JSON.stringify(queue.splice(0));
globalThis.acceptEvent = data => receive(data);
globalThis.beginTurn = data => run(JSON.parse(data)).catch(() => queue.push({ error: "agent" }));

async function run({ prompt, instructions, history, model }) {
    const tools = new Map();
    const hooks = {};
    let active = [];
    registerPlanTools({
        registerTool(tool) { tools.set(tool.name, tool); },
        on(name, hook) { hooks[name] = hook; },
        setActiveTools(names) { active = names; },
    });

    // Keep diagnostic markers local. Only recent visible text goes to the model.
    const branch = [];
    const messages = history.map(({ role, text, diagnostic }) => {
        const message = { role, content: [{ type: "text", text }] };
        branch.push({ type: "message", message });
        if (diagnostic != null) {
            branch.push({ type: "message", message: {
                role: "toolResult", toolName: "update_brief", details: { diagnostic },
            } });
        }
        return message;
    });
    const ctx = {
        sessionManager: { getBranch: () => branch },
        ui: { setStatus(key, value) {
            if (key === "plan.stages") queue.push({ stages: JSON.parse(value) });
        } },
    };
    const currentTools = () => active.map(name => {
        const tool = tools.get(name);
        return { ...tool, execute: (...args) => tool.execute(...args, ctx) };
    });

    const { text } = hooks.input({ source: "rpc", text: JSON.stringify(prompt) });
    const { systemPrompt } = hooks.before_agent_start({ systemPrompt: instructions });
    const user = { role: "user", content: [{ type: "text", text }], timestamp: Date.now() };
    const config = {
        model,
        convertToLlm: items => items,
        prepareNextTurn: ({ context }) => ({ context: { ...context, tools: currentTools() } }),
        // The app can show the verified question or proposal directly, saving another model round trip.
        shouldStopAfterTurn: ({ toolResults }) => toolResults.some(result =>
            result.details?.proposal || result.details?.brief?.question.trim()),
    };
    const context = { systemPrompt, tools: currentTools(), messages: messages.slice(-20) };
    const stream = (model, context) => streamModel(model, context, !prompt.plan && !prompt.proposal, (body, handler) => {
        receive = handler;
        queue.push({ request: JSON.stringify(body) });
    });

    await runAgentLoop([user], context, config, async event => {
        if (event.type === "message_update") {
            hooks.message_update(event, ctx);
            const update = event.assistantMessageEvent;
            if (update.type === "text_delta") queue.push({ delta: update.delta });
        }
        if (event.type === "message_end") {
            const message = event.message;
            branch.push({ type: "message", message });
            if (message.role === "toolResult" && !message.isError) queue.push(message.details);
        }
    }, undefined, stream);
    queue.push({ done: true });
}
