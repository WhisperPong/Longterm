import { createAssistantMessageEventStream } from "@earendil-works/pi-ai";

function request(model, { systemPrompt, messages, tools }, required) {
    const responses = model.provider === "chatgpt";
    const functions = tools.map(({ name, description, parameters }) =>
        ({ name, description, parameters, strict: false }));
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
            input.push({ type: "function_call", namespace: "longterm", call_id: call.id, ...fn });
        } else {
            input.push({ role, content: text || null, tool_calls: [{ type: "function", id: call.id, function: fn }] });
        }
    }

    const common = { model: model.id, stream: true, tool_choice: required ? "required" : "auto", parallel_tool_calls: false };
    if (responses) {
        return {
            ...common, store: false, instructions: systemPrompt, input,
            tools: [{
                type: "namespace", name: "longterm", description: "Longterm plan tools",
                tools: functions.map(fn => ({ type: "function", ...fn })),
            }],
        };
    }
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
                    if (fn.namespace !== "longterm" || fn.name !== call.name || fn.call_id !== call.id) {
                        throw Error("Mismatched tool");
                    }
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

    function chat(event) {
        if (event.error) throw Error("Error");
        const choice = event.choices?.[0];
        if (!choice) return;
        appendText(choice.delta?.content);
        for (const part of choice.delta?.tool_calls ?? []) {
            if (part.index !== 0) throw Error("Unexpected tools");
            if (part.function?.name) startCall(part.id, part.function.name);
            appendArgs(part.function?.arguments);
        }
        if (choice.finish_reason) {
            if (choice.finish_reason !== (call ? "tool_calls" : "stop")) throw Error("Incomplete");
            finish();
        }
    }
    send(request(model, context, required), data => {
        const event = JSON.parse(data);
        if (model.provider === "chatgpt") responses(event);
        else chat(event);
    });
    return stream;
}
