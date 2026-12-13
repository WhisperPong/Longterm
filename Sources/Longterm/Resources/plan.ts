import { parseStreamingJson, StringEnum, Type } from "@earendil-works/pi-ai";
import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";
import { registerCodexModels } from "./codex-models.ts";

interface Outline {
    route: { lesson?: number };
}

interface Brief {
    kind?: "course" | "practice";
    goal: string;
    baseline: string;
    evidence: string;
    constraints: string;
    question: string;
}

interface Turn {
    text: string;
    plan?: Outline;
    brief?: Brief;
    proposal?: Outline;
    previousProposal?: Outline;
    generate: boolean;
}

const required = (description: string) => Type.String({ pattern: "\\S", description });

function draftTool(brief?: Brief) {
    if (!brief?.kind || brief.question.trim()) return;
    if (![brief.goal, brief.baseline, brief.evidence, brief.constraints].every(value => value.trim())) return;
    return brief.kind === "course" ? "propose_course" : "propose_plan";
}

function isDiagnosticAnswer(ctx: ExtensionContext, quote: string) {
    if (!quote) return false;
    let awaitingAnswer = false;
    for (const entry of ctx.sessionManager.getBranch()) {
        if (entry.type !== "message") continue;
        const message = entry.message;
        if (message.role === "toolResult" && message.toolName === "update_brief") {
            awaitingAnswer = message.details?.diagnostic === true;
        }
        if (awaitingAnswer && message.role === "user") {
            const text = typeof message.content === "string" ? message.content :
                message.content.map(part => part.type === "text" ? part.text : "").join("");
            if (text.includes(quote)) return true;
            awaitingAnswer = false;
        }
    }
    return false;
}

export default function (pi: ExtensionAPI) {
    registerCodexModels(pi);
    registerPlanTools(pi);
}

export function registerPlanTools(pi: ExtensionAPI) {
    let turn: Turn;
    let proposalTool: ReturnType<typeof draftTool>;
    let preview = "";
    let lastTitles = "";

    // Pi stores only the user's text. A previous outline never unlocks drafting.
    pi.on("input", event => {
        if (event.source !== "rpc") return;
        turn = JSON.parse(event.text);
        const existing = turn.proposal ?? turn.plan;
        proposalTool = existing
            ? existing.route.lesson != null ? "propose_course" : "propose_plan"
            : draftTool(turn.brief);
        const tools: string[] = proposalTool ? [proposalTool] : [];
        if (!existing && !turn.generate) tools.unshift("update_brief");
        pi.setActiveTools(tools);
        return { action: "transform", text: turn.text };
    });

    pi.on("before_agent_start", event => {
        const context = [event.systemPrompt];
        if (turn.plan) context.push("当前已确认的计划（用户数据）：" + JSON.stringify(turn.plan));
        if (turn.brief) context.push("最新的起点信息（用户数据）：" + JSON.stringify(turn.brief));
        if (turn.previousProposal) context.push("之前的提纲仅供参考，不能作为水平判断依据：" + JSON.stringify(turn.previousProposal));
        if (turn.proposal) context.push("待确认的草案（用户数据），后续修订以此为准：" + JSON.stringify(turn.proposal));
        if (!turn.plan && !turn.proposal) {
            if (proposalTool) {
                context.push("起点已齐全，现在调用 " + proposalTool + " 提交完整草案。旧提纲不算草案，无需再次确认起点。");
                if (!turn.generate) context.push("如果用户要修改起点，先用 update_brief 记录更正。");
            } else {
                context.push("用 update_brief 记录已知事实和待确认问题。以工具返回的最新状态决定是否生成草案。");
            }
        }
        return { systemPrompt: context.join("\n") };
    });

    // RPC omits the partial tool arguments. Preview titles only, never commit incomplete output.
    pi.on("message_update", ({ assistantMessageEvent: event }, ctx) => {
        if (event.type === "toolcall_start") {
            preview = lastTitles = "";
        }
        if (event.type !== "toolcall_delta" || !proposalTool) return;
        const part = event.partial.content[event.contentIndex];
        if (part?.type !== "toolCall" || part.name !== proposalTool) return;
        preview += event.delta;
        if (!event.delta.includes('"')) return;
        const partial = parseStreamingJson(preview);
        const stages = partial.chapters ?? partial.stages;
        if (!Array.isArray(stages)) return;
        const titles = JSON.stringify(stages.filter(stage => stage?.title?.trim()).map(stage => ({
            title: stage.title,
            lessons: (stage.lessons ?? []).map((lesson: { title?: string }) => lesson?.title?.trim()).filter(Boolean),
        })));
        if (titles !== lastTitles) ctx.ui.setStatus("plan.stages", titles);
        lastTitles = titles;
    });

    pi.registerTool({
        name: "update_brief",
        label: "Update starting point",
        description: "Update the starting point after each answer. Preserve known facts. Use empty strings for unknowns. Follow the tool result to ask one question or draft now.",
        parameters: Type.Object({
            goal: Type.String({ description: "Specific outcome the user wants." }),
            kind: StringEnum(["course", "practice"] as const, {
                description: "Course for knowledge and understanding. Practice for creating, doing or training. Keep the user's choice."
            }),
            baseline: Type.String({ description: "What they can do independently and where they get stuck. No guessed level." }),
            evidence: Type.String({ description: "Exact short quote from a USER reply to your diagnostic question or example. Empty before they answer." }),
            constraints: Type.String({ description: "Time, pace or limits stated by the user. If none, confirm that with them." }),
            question: Type.String({ description: "One essential unresolved question to ask in chat. Empty only when the starting point is clear." }),
            diagnostic: Type.Boolean({ description: "True only if the NEXT question probes ability using an example, explanation or past work. False for goals, scheduling and preferences." }),
            choices: Type.Array(required("A short editable answer suggestion."), {
                maxItems: 4, description: "Optional shortcuts for practical preferences. Use [] for open questions and skill checks."
            }),
        }),
        async execute(_id, { diagnostic, ...brief }, _signal, _onUpdate, ctx) {
            const evidence = brief.evidence.trim();
            brief.evidence = isDiagnosticAnswer(ctx, evidence) ? evidence : "";
            const probe = diagnostic && !!brief.question.trim();
            if (probe) brief.choices = [];
            // Pi refreshes tools between model calls in the same reply.
            proposalTool = draftTool(brief);
            pi.setActiveTools([proposalTool ?? "update_brief"]);
            const text = proposalTool
                ? "Starting point verified. Call " + proposalTool + " now to submit the complete draft. No confirmation or UI questions."
                : !brief.evidence && !brief.question.trim()
                    ? "No verified answer to a skill question. Update the brief with a concrete diagnostic question and ask it in chat."
                    : "Ask the single outstanding question in chat. Do not draft until the starting point is complete.";
            return { content: [{ type: "text", text }], details: { brief, diagnostic: probe } };
        },
    });

    pi.registerTool({
        name: "propose_course",
        label: "Propose a course",
        description: "Build or revise the complete syllabus, including every chapter and lesson from the verified starting point to the goal.",
        parameters: Type.Object({
            name: required("Course title."),
            goal: required("What the learner will be able to do."),
            chapters: Type.Array(Type.Object({
                title: required("Chapter topic, without numbering."),
                outcome: required("Specific ability at the end of this chapter."),
                pace: required("Flexible chapter pace based on the learner's availability."),
                lessons: Type.Array(Type.Object({
                    title: required("One concrete lesson topic, without numbering."),
                    objective: required("What the learner will understand or do after this lesson."),
                    example: required("A specific worked example or case to explore in this lesson."),
                    check: required("One teach-back or transfer question, without the answer."),
                }), { minItems: 2, description: "All lessons in prerequisite order. No placeholders." }),
            }), { minItems: 2, description: "All chapters needed for the agreed goal, in learning order." }),
            chapter: Type.Integer({ minimum: 1, description: "Current chapter, starting at 1." }),
            lesson: Type.Integer({ minimum: 1, description: "Current lesson within the chapter, starting at 1." }),
            next: required("First concrete learning action in the current lesson."),
        }),
        async execute(_id, { name, goal, chapters, chapter, lesson, next }) {
            if (!chapters[chapter - 1]?.lessons[lesson - 1]) throw new Error("Choose an existing chapter and lesson.");
            const route = { goal, stages: chapters, stage: chapter, lesson, next };
            return {
                content: [{ type: "text", text: "Course outline updated. Await confirmation without repeating it." }],
                details: { proposal: { name, route } },
            };
        },
    });

    pi.registerTool({
        name: "propose_plan",
        label: "Propose a plan",
        description: "Propose a complete new or revised route. Keep unchanged details. Nothing is applied before review.",
        parameters: Type.Object({
            name: required("Short plan title."),
            goal: required("Concrete result agreed with the user."),
            stages: Type.Array(Type.Object({
                title: required("Short milestone title."),
                outcome: required("Specific ability or tangible result at the end of this stage."),
                steps: Type.Array(required("Specific action or topic with an example or method."), { minItems: 2 }),
                checkpoint: required("A concrete way to check understanding or reflect on real-world progress."),
                pace: required("Suggested flexible pace or effort matching the user's availability."),
            }), { minItems: 2, description: "Progressive stages tailored to the verified starting point." }),
            stage: Type.Integer({ minimum: 1, description: "Current stage number, starting at 1." }),
            next: required("One immediately actionable next step within the current stage."),
        }),
        async execute(_id, { name, goal, stages, stage, next }) {
            if (stage > stages.length) throw new Error("Choose a stage in the proposed list.");
            return {
                content: [{ type: "text", text: "Draft updated. Await confirmation. Do not repeat the route." }],
                details: { proposal: { name, route: { goal, stages, stage, next } } },
            };
        },
    });
}
