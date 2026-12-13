import { parseStreamingJson, StringEnum, Type } from "@earendil-works/pi-ai";

const required = description => Type.String({ pattern: "\\S", description });
const existingID = Type.Optional(Type.String({
    description: "Keep an existing chapter, lesson or stage UUID when revising it. Omit for new items.",
    pattern: "^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$",
}));

function draftTool(brief) {
    if (!brief?.kind || brief.question.trim()) return;
    if (![brief.goal, brief.baseline, brief.evidence, brief.constraints].every(value => value.trim())) return;
    return brief.kind === "course" ? "propose_course" : "propose_plan";
}

function currentPlan(plan, progress) {
    const { stages, stage, lesson, goal, next, brief } = plan.route;
    const part = stages[stage - 1];
    const current = lesson ? part?.lessons[lesson - 1] : part;
    const record = progress[lesson ? stage + "." + lesson : stage];
    return {
        name: plan.name, goal, next: record?.next || next, stage, lesson,
        baseline: brief?.baseline, constraints: brief?.constraints,
        outline: stages.map(s => s.title),
        chapter: lesson && { title: part.title, outcome: part.outcome, lessons: part.lessons.map(l => l.title) },
        current, chapterSummary: lesson && progress[stage]?.learned, progress: record,
    };
}

export function planTools({ prompt, instructions, progress, answers }) {
    const { plan, proposal, brief, previousProposal } = prompt;
    const existing = proposal ?? plan;
    const course = existing?.route.lesson != null;
    let proposalTool = existing ? (course ? "propose_course" : "propose_plan") : draftTool(brief);
    let editing = !!proposal;
    let recorded = false;
    const context = [instructions];
    if (plan) context.push("当前计划及进度（用户数据）：" + JSON.stringify(currentPlan(plan, progress)));
    if (brief) context.push("最新起点（用户数据）：" + JSON.stringify(brief));
    if (previousProposal) context.push("之前提纲仅作参考，不作为水平依据：" + JSON.stringify(previousProposal));
    if (proposal) context.push("待确认草案，修订以此为准：" + JSON.stringify(proposal));
    if (!existing) {
        context.push(proposalTool
            ? "起点已齐全，现在调用 " + proposalTool + " 提交完整草案。若用户更正了起点，先调用 update_brief。"
            : "用 update_brief 记录起点，按结果决定是否追问。");
    }

    let preview = "";
    let lastTitles = "";
    function previewStages(event) {
        if (event.type === "toolcall_start") preview = lastTitles = "";
        if (event.type !== "toolcall_delta" || !proposalTool) return;
        const part = event.partial.content[event.contentIndex];
        if (part?.type !== "toolCall" || part.name !== proposalTool) return;
        preview += event.delta;
        if (!event.delta.includes('"')) return;
        const partial = parseStreamingJson(preview);
        const stages = partial?.chapters ?? partial?.stages;
        if (!Array.isArray(stages)) return;
        const titles = stages.filter(stage => stage?.title?.trim()).map(stage => ({
            title: stage.title, lessons: (stage.lessons ?? []).map(l => l?.title?.trim()).filter(Boolean),
        }));
        const encoded = JSON.stringify(titles);
        if (encoded === lastTitles) return;
        lastTitles = encoded;
        return titles;
    }

    const interview = {
        name: "update_brief",
        label: "Update starting point",
        description: "Update the starting point after each answer. Preserve known facts. Use empty strings for unknowns. Follow the tool result to ask one question or draft now.",
        parameters: Type.Object({
            goal: Type.String({ description: "Specific outcome the user wants." }),
            kind: StringEnum(["course", "practice"], {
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
        async execute(_id, { diagnostic, ...brief }) {
            const evidence = brief.evidence.trim();
            brief.evidence = evidence && answers.some(answer => answer.includes(evidence)) ? evidence : "";
            const probe = diagnostic && !!brief.question.trim();
            if (probe) brief.choices = [];
            // Pi refreshes tools between model calls in the same reply.
            proposalTool = draftTool(brief);
            interviewed = true;
            const text = proposalTool
                ? "Starting point verified. Call " + proposalTool + " now to submit the complete draft. No confirmation or UI questions."
                : !brief.evidence && !brief.question.trim()
                    ? "No verified answer to a skill question. Update the brief with a concrete diagnostic question and ask it in chat."
                    : "Ask the single outstanding question in chat. Do not draft until the starting point is complete.";
            return { content: [{ type: "text", text }], details: { brief, diagnostic: probe } };
        },
    };

    const courseTool = {
        name: "propose_course",
        label: "Propose a course",
        description: "Build or revise the complete syllabus, including every chapter and lesson from the verified starting point to the goal.",
        parameters: Type.Object({
            name: required("Course title."),
            goal: required("What the learner will be able to do."),
            chapters: Type.Array(Type.Object({
                id: existingID,
                title: required("Chapter topic, without numbering."),
                outcome: required("Specific ability at the end of this chapter."),
                pace: required("Flexible chapter pace based on the learner's availability."),
                lessons: Type.Array(Type.Object({
                    id: existingID,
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
    };

    const practiceTool = {
        name: "propose_plan",
        label: "Propose a plan",
        description: "Propose a complete new or revised route. Keep unchanged details. Nothing is applied before review.",
        parameters: Type.Object({
            name: required("Short plan title."),
            goal: required("Concrete result agreed with the user."),
            stages: Type.Array(Type.Object({
                id: existingID,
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
    };

    const read = {
        name: "get_progress", label: "Read progress",
        description: "Look up progress within this plan. Use outline before revising the whole plan.",
        parameters: Type.Object({
            scope: StringEnum(["plan", "chapter", "lesson", "outline"]),
            stage: Type.Optional(Type.Integer({ minimum: 1 })),
            lesson: Type.Optional(Type.Integer({ minimum: 1 })),
        }),
        async execute(_id, { scope, stage, lesson }) {
            const { route, name } = plan;
            const index = stage ?? route.stage;
            const selected = route.stages[index - 1];
            let data;
            if (scope === "outline") {
                editing = true;
                const { brief: _, ...outline } = route;
                data = { name, route: outline };
            } else if (scope === "plan") {
                data = route.stages.map((part, i) => ({
                    stage: i + 1, title: part.title, summary: progress[i + 1]?.learned,
                    states: course ? part.lessons.map((_, j) => progress[(i + 1) + "." + (j + 1)]?.state ?? "notStarted")
                        : progress[i + 1]?.state ?? "notStarted",
                }));
            } else if (scope === "lesson") {
                const number = lesson ?? route.lesson;
                const item = selected?.lessons?.[number - 1];
                if (!item) throw new Error("Choose an existing lesson.");
                data = { title: item.title, progress: progress[index + "." + number] ?? { state: "notStarted" } };
            } else {
                if (!selected) throw new Error("Choose an existing stage.");
                data = {
                    title: selected.title, summary: course ? progress[index]?.learned : undefined,
                    progress: course ? undefined : progress[index],
                    lessons: selected.lessons?.map((l, j) => ({
                        title: l.title, progress: progress[index + "." + (j + 1)] ?? { state: "notStarted" },
                    })),
                };
            }
            return { content: [{ type: "text", text: JSON.stringify(data) }], details: {} };
        },
    };
    const field = (description, maxLength = 512) => Type.String({ description, maxLength });
    const update = {
        name: "update_progress", label: "Record progress",
        description: "Record evidence-based progress for the current lesson or practice stage only. Then answer normally.",
        parameters: Type.Object({
            kind: StringEnum(["discussion", "explanation", "practice"]),
            learned: field("Concise cumulative account of what was studied or tried."),
            mastered: field("What the user's explanation or work demonstrates. Empty if unverified."),
            remaining: field("Open questions or misconceptions. Keep unresolved items."),
            next: field("Where to resume."),
            evidence: field("Exact quote from the current USER message supporting this update.", 280),
            completed: Type.Boolean({ description: "True only if a concrete explanation or result demonstrates the objective." }),
            chapterSummary: Type.Optional(field("Optional cross-lesson synthesis, only if justified.")),
        }),
        async execute(_id, update) {
            if (!update.evidence.trim() || !prompt.text.includes(update.evidence.trim()) || !update.learned.trim()) {
                throw new Error("Use only an exact quote from the latest user turn.");
            }
            recorded = true;
            return {
                content: [{ type: "text", text: "Progress submitted for verification. Continue the conversation." }],
                details: { progress: update },
            };
        },
    };

    let interviewed = false;
    function tools() {
        if (plan && !editing) return recorded ? [read] : [read, update];
        const available = proposalTool ? [proposalTool === "propose_course" ? courseTool : practiceTool] : [];
        if (!existing && !prompt.generate && (!interviewed || !proposalTool)) available.unshift(interview);
        return available;
    }
    return { systemPrompt: context.join("\n"), tools, previewStages };
}
