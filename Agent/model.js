import { fitRequest, limits } from "./context.js";
import { createAssistantMessageEventStream } from "@earendil-works/pi-ai";

function responsesAPI(provider) {
    return provider === "chatgpt" || provider === "openai";
}

function anthropicRequest(model, { systemPrompt, messages, tools }, required) {
    const { output } = limits(model);
    return {
        model: model.id, stream: true, system: systemPrompt,
        max_tokens: tools.length ? output : Math.min(output, 1536),
        tool_choice: { type: required ? "any" : "auto", disable_parallel_tool_use: true },
        tools: tools.map(({ name, description, parameters }) => ({ name, description, input_schema: parameters })),
        messages: messages.map(({ role, content, toolCallId }) => {
            if (role === "toolResult") {
                return { role: "user", content: [{ type: "tool_result", tool_use_id: toolCallId, content }] };
            }
            return {
                role, content: content.map(part => part.type === "toolCall"
                    ? { type: "tool_use", id: part.id, name: part.name, input: part.arguments }
                    : { type: "text", text: part.text }),
            };
        }),
    };
}

function openAIInput(messages, responses, namespace) {
    const input = [];
    for (const { role, content, toolCallId } of messages) {
        const text = content.filter(part => part.type === "text").map(part => part.text).join("");
        if (role === "toolResult") {
            input.push(responses
                ? { type: "function_call_output", call_id: toolCallId, output: text }
                : { role: "tool", tool_call_id: toolCallId, content: text });
            continue;
        }
        const call = content.find(part => part.type === "toolCall");
        if (!call) {
            input.push({ role, content: text });
            continue;
        }
        const fn = { name: call.name, arguments: JSON.stringify(call.arguments) };
        if (responses) {
            if (call.reasoning) input.push(...call.reasoning);
            input.push({ type: "function_call", namespace, call_id: call.id, ...fn });
        } else {
            const tool = { type: "function", id: call.id, function: fn, extra_content: call.extraContent };
            input.push({ role, content: text || null, tool_calls: [tool] });
        }
    }
    return input;
}

function request(model, context, required) {
    const { provider } = model;
    if (provider === "anthropic") return anthropicRequest(model, context, required);

    const { systemPrompt, messages, tools } = context;
    const responses = responsesAPI(provider);
    const namespace = provider === "chatgpt" ? "longterm" : undefined;
    const input = openAIInput(messages, responses, namespace);
    const functions = tools.map(({ name, description, parameters }) =>
        ({ name, description, parameters, strict: false }));
    const common = { model: model.id, stream: true, tool_choice: required ? "required" : "auto" };
    if (responses) {
        const actions = functions.map(fn => ({ type: "function", ...fn }));
        return {
            ...common, store: false, instructions: systemPrompt, input, parallel_tool_calls: false,
            include: namespace ? undefined : ["reasoning.encrypted_content"],
            tools: namespace ? [{
                type: "namespace", name: namespace, description: "Longterm plan tools", tools: actions,
            }] : actions,
        };
    }
    // DeepSeek only permits required tools outside thinking mode.
    if (provider === "deepseek") common.thinking = { type: "disabled" };
    else if (provider !== "google") common.parallel_tool_calls = false;
    return {
        ...common, messages: [{ role: "system", content: systemPrompt }, ...input],
        tools: functions.map(fn => ({ type: "function", function: fn })),
    };
}

export function streamModel(model, context, required, send) {
    const stream = createAssistantMessageEventStream();
    const message = {
        role: "assistant", api: "native", provider: model.provider, model: model.id,
        content: [], timestamp: Date.now(),
    };
    let text = "";
    let call;
    let args = "";
    const push = event => stream.push({ ...event, partial: message });
    push({ type: "start" });

    function appendText(delta) {
        if (!delta) return;
        text += delta;
        push({ type: "text_delta", contentIndex: 0, delta });
    }
    function startCall(id, name) {
        if (call || !id || !context.tools.some(tool => tool.name === name)) throw Error("Invalid tool");
        call = { type: "toolCall", id, name };
        message.content = [call];
        push({ type: "toolcall_start", contentIndex: 0 });
    }
    function appendArgs(delta) {
        if (!delta) return;
        args += delta;
        push({ type: "toolcall_delta", contentIndex: 0, delta });
    }
    function finish() {
        if (call) {
            call.arguments = JSON.parse(args);
            message.stopReason = "toolUse";
        } else {
            if (required || !text.trim()) throw Error("Missing reply");
            message.content = [{ type: "text", text }];
            message.stopReason = "stop";
        }
        stream.push({ type: "done", reason: message.stopReason, message });
        stream.end();
    }

    function responses(event) {
        const item = event.item;
        switch (event.type) {
            case "response.output_text.delta": appendText(event.delta); break;
            case "response.output_item.added":
                if (item.type === "function_call") startCall(item.call_id, item.name);
                break;
            case "response.function_call_arguments.delta": appendArgs(event.delta); break;
            case "response.completed": {
                const output = event.response.output;
                const functions = output.filter(part => part.type === "function_call");
                if (functions.length > 1 || (call && !functions.length)) throw Error("Unexpected tools");
                const fn = functions[0];
                if (fn) {
                    if (!call) startCall(fn.call_id, fn.name);
                    const namespace = model.provider === "chatgpt" ? "longterm" : undefined;
                    if ((fn.namespace ?? undefined) !== namespace || fn.name !== call.name || fn.call_id !== call.id) {
                        throw Error("Mismatched tool");
                    }
                    call.reasoning = output.filter(part => part.type === "reasoning" && part.encrypted_content);
                    args = fn.arguments;
                } else if (!text) {
                    for (const part of output.flatMap(item => item.content ?? [])) {
                        if (part.type === "output_text") appendText(part.text);
                    }
                }
                finish();
                return;
            }
            case "response.incomplete": throw Error("Incomplete");
            case "response.failed": throw Error("Failed");
            case "error": throw Error("Error");
        }
    }

    let stopReason;
    function anthropic(event) {
        const block = event.content_block;
        const delta = event.delta;
        switch (event.type) {
            case "content_block_start":
                if (block.type === "tool_use") startCall(block.id, block.name);
                if (block.type === "text") appendText(block.text);
                break;
            case "content_block_delta":
                if (delta.type === "text_delta") appendText(delta.text);
                if (delta.type === "input_json_delta") appendArgs(delta.partial_json);
                break;
            case "message_delta": stopReason = delta.stop_reason; break;
            case "message_stop":
                if (stopReason !== (call ? "tool_use" : "end_turn")) throw Error("Incomplete");
                finish();
                break;
            case "error": throw Error("Error");
        }
    }

    function chat(event) {
        if (event.error) throw Error("Error");
        const choice = event.choices?.[0];
        if (!choice) return;
        appendText(choice.delta?.content);
        for (const part of choice.delta?.tool_calls ?? []) {
            if ((part.index ?? 0) !== 0) throw Error("Unexpected tools");
            if (part.function?.name) startCall(part.id, part.function.name);
            if (call && part.extra_content) call.extraContent = part.extra_content;
            appendArgs(part.function?.arguments);
        }
        if (choice.finish_reason) {
            if (choice.finish_reason !== (call ? "tool_calls" : "stop")) throw Error("Incomplete");
            finish();
        }
    }
    const body = fitRequest(model, context, candidate => request(model, candidate, required));
    if (context.tools.length === 0) {
        delete body.tools;
        delete body.tool_choice;
        delete body.parallel_tool_calls;
        if (responsesAPI(model.provider)) body.max_output_tokens = Math.min(limits(model).output, 1536);
        else body.max_tokens = Math.min(limits(model).output, 1536);
    }
    send(body, data => {
        const event = JSON.parse(data);
        if (responsesAPI(model.provider)) responses(event);
        else if (model.provider === "anthropic") anthropic(event);
        else chat(event);
    });
    return stream;
}
