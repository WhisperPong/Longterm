import { parseStreamingJson, StringEnum, Type } from "@earendil-works/pi-ai";
import { guidedStudy } from "./study.js";

const required = description => Type.String({ pattern: "\\S", description });
const existingID = Type.Optional(Type.String({
    description: "Keep an existing chapter, lesson or stage UUID when revising it. Omit for new items.",
    pattern: "^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$",
}));

function draftTool(brief) {
    if (!brief?.kind || brief.question.trim()) return;
    if (![brief.goal, brief.baseline, brief.evidence].every(value => value.trim())) return;
    if (brief.kind === "course" && !brief.constraints.trim()) return;
    return brief.kind === "course" ? "propose_course" : "propose_plan";
}

// Include details only for the level being edited. The other levels are merged locally.
function courseOutline(route, level = route.stages[route.stage - 1]?.level) {
    const { brief, ...outline } = route;
    if (!route.levels) return outline;
    const chapters = route.stages.filter(s => s.level === level);
    return {
        goal: route.goal, placement: route.placement, level,
        levels: route.levels.map(({ title, scope, criterion }) => ({ title, scope, criterion })),
        expanded: [...new Set(route.stages.map(s => s.level))],
        assessment: route.levels[level - 1]?.assessment, resources: route.levels[level - 1]?.resources,
        chapters, chapter: chapters.indexOf(route.stages[route.stage - 1]) + 1 || undefined,
        lesson: route.stages[route.stage - 1]?.level === level ? route.lesson : undefined, next: route.next,
    };
}

function courseRoute(old, { goal, levels, placement, level, assessment, resources, chapters, chapter, lesson, next }) {
    if (!levels[level - 1]) throw Error("Choose a level on the roadmap.");
    if (!chapters[chapter - 1]?.lessons[lesson - 1]) throw Error("Choose a lesson inside the proposed level.");
    const preserved = old?.levels ? old.stages.filter(s => s.level !== level) : [];
    const otherIDs = new Set(preserved.flatMap(s => [s.id, ...s.lessons.map(l => l.id)]).filter(Boolean));
    for (const part of chapters) {
        if (otherIDs.has(part.id) || part.lessons.some(l => otherIDs.has(l.id))) {
            throw Error("Submit only the selected level. Other levels and their IDs are retained automatically.");
        }
    }
    for (const number of new Set(preserved.map(s => s.level))) {
        if (!levels[number - 1]) throw Error("Keep all previously expanded levels at their original positions.");
        levels[number - 1] = old.levels[number - 1];
    }
    levels[level - 1] = { ...levels[level - 1], assessment, resources };
    const before = preserved.filter(s => s.level < level);
    const after = preserved.filter(s => s.level > level);
    const stages = [...before, ...chapters.map(s => ({ ...s, level })), ...after];
    return { goal, levels, placement, stages, stage: before.length + chapter, lesson, next };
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
        levels: plan.route.levels?.map(({ title, scope, criterion }) => ({ title, scope, criterion })),
        level: part.level, expanded: plan.route.levels && [...new Set(stages.map(s => s.level))],
        activeLevel: plan.route.levels?.[part.level - 1],
        endOfLevel: lesson && lesson === part.lessons.length && part.level && stages[stage]?.level !== part.level,
        chapter: lesson && { title: part.title, outcome: part.outcome, lessons: part.lessons.map(l => l.title) },
        current, chapterSummary: lesson && progress[stage]?.learned, progress: record,
    };
}

export function planTools({ prompt, instructions, progress, answers, answeringDiagnostic, practiceEvidence, activity }) {
    const { plan, proposal, brief, previousProposal } = prompt;
    const existing = proposal ?? plan;
    const course = existing?.route.lesson != null;
    const revisiting = previousProposal && !prompt.generate;
    let proposalTool = existing ? (course ? "propose_course" : "propose_plan") : revisiting ? undefined : draftTool(brief);
    let editing = !!proposal;
    let recorded = false;
    const context = [instructions];
    if (plan && course && !proposal) context.push(guidedStudy(activity));
    // Swift includes a pending reply in answers for quote verification. Assess it only once.
    const completed = answers.length - (answeringDiagnostic ? 1 : 0);
    if (plan) context.push("当前计划及进度（用户数据）：" + JSON.stringify(currentPlan(plan, progress)));
    if (brief) context.push("最新起点（用户数据）：" + JSON.stringify(brief));
    const draftView = item => item.route.levels ? { name: item.name, route: courseOutline(item.route) } : item;
    if (previousProposal) context.push("之前提纲仅作参考，不作为水平依据：" + JSON.stringify(draftView(previousProposal)));
    if (proposal) context.push("待确认草案，修订以此为准：" + JSON.stringify(draftView(proposal)));
    if (!existing) {
        if (brief?.kind === "course" && answeringDiagnostic) {
            context.push("在本次回答之前，已完成 " + completed + " 次能力回答。本轮只在引述了新的推理时计入。");
        }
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
        description: "Record the goal and starting point. The user sees feedback followed by question. For practice, ask only what would change the direction or first attempt. Use empty strings for unknowns.",
        parameters: Type.Object({
            goal: Type.String({ description: "What the user wants to achieve, change or explore, in their terms." }),
            kind: StringEnum(["course", "practice"], {
                description: "Course for knowledge and understanding. Practice for creating, doing or training. Keep the user's choice."
            }),
            baseline: Type.String({ description: "What they can do independently and where they get stuck. No guessed level." }),
            evidence: Type.String({ description: "Verbatim attempt to answer the current diagnostic, even if incorrect. Empty for timing, preferences and non-answers. For practice use selfReport." }),
            selfReport: Type.Optional(Type.String({ description: "Practice only. Exact quote from the current user about actual attempts, obstacles or never having tried, even in the opening message. Omit for wishes, ratings or scheduling. Earlier evidence is retained." })),
            constraints: Type.String({ description: "Time, pace or limits stated by the user. Optional for practice. For a course confirm the pace after assessment." }),
            feedback: Type.Optional(Type.String({ description: "Briefly connect a specific detail to the next step. Required after a course diagnostic to address the reasoning without solving the next question." })),
            question: Type.String({ description: "One question based on the reply. For practice, pursue the most consequential uncertainty. Empty when ready to draft." }),
            diagnostic: Type.Boolean({ description: "True only if the NEXT question probes ability using an example, explanation or past work. False for goals, scheduling and preferences." }),
            stopReason: Type.Optional(Type.String({ description: "Copy the entire current reply only for an explicit opt-out or no idea at all. Partial uncertainty or a wrong guess is an attempt, not an opt-out." })),
            choices: Type.Array(required("A short editable answer suggestion."), {
                maxItems: 4, description: "Optional shortcuts for practical preferences. Use [] for open questions and skill checks."
            }),
        }),
        async execute(_id, { diagnostic, feedback = "", stopReason = "", selfReport = "", ...brief }) {
            const probe = diagnostic && !!brief.question.trim();
            const quote = brief.evidence.trim();
            const previous = prompt.brief?.evidence ?? "";
            let answeredDiagnostic;
            if (brief.kind === "practice") {
                const report = selfReport.trim() || (answeringDiagnostic ? quote : "");
                const verified = report && prompt.text.includes(report) && !brief.constraints.includes(report);
                brief.evidence = verified ? report : practiceEvidence ?? "";
                // A practice exchange must not count towards a later course assessment.
                if (answeringDiagnostic) answeredDiagnostic = false;
            } else if (answeringDiagnostic) {
                if (!feedback.trim()) throw Error("Respond to the learner's reasoning in feedback before moving on.");
                const stopped = !!stopReason.trim() && prompt.text.trim() === stopReason.trim();
                answeredDiagnostic = !!quote && prompt.text.includes(quote) && !brief.constraints.includes(quote);
                const count = completed + Number(answeredDiagnostic);
                if (!stopped && !probe && count < 3) {
                    throw Error("Need three substantive answers. Quote this attempt in evidence or leave empty for scheduling. Ask one diagnostic variation or transfer question before moving on.");
                }
                if (probe && count >= 5) throw Error("Five answers complete. Summarize placement and ask only for missing constraints or draft.");
                brief.evidence = stopped ? stopReason.trim() : answeredDiagnostic ? quote : previous;
                if (stopped) answeredDiagnostic = undefined;
            } else {
                brief.evidence = quote || previous;
            }
            if (brief.kind === "course" && !answers.some(answer => answer.includes(brief.evidence))) brief.evidence = "";
            if (probe) brief.choices = [];
            // Pi refreshes tools between model calls in the same reply.
            proposalTool = draftTool(brief);
            if (brief.kind === "practice" && !proposalTool && !brief.question.trim()) {
                throw Error("Use selfReport for a verbatim account of the user's actual starting point. If the direction or starting point is unclear, ask one relevant question about it. No schedule is required.");
            }
            interviewed = true;
            const text = proposalTool
                ? "Starting point verified. Call " + proposalTool + " now to submit the complete draft. No confirmation or UI questions."
                : !brief.evidence && !brief.question.trim()
                    ? "No verified answer to a skill question. Update the brief with a concrete diagnostic question and ask it in chat."
                    : "Wait for the answer to the outstanding question.";
            return { content: [{ type: "text", text }], details: { brief, diagnostic: probe, answeredDiagnostic, feedback: feedback.trim() } };
        },
    };

    const courseTool = {
        name: "propose_course",
        label: "Propose a course",
        description: "Propose the full ability roadmap and detailed chapters for ONE level. Preserve all other expanded levels automatically. Choose scope and depth before scheduling.",
        parameters: Type.Object({
            name: required("Course title."),
            goal: required("What the learner will be able to do."),
            levels: Type.Array(Type.Object({
                title: required("Ability level without numbering."),
                scope: required("What this level covers and how it builds towards the goal."),
                criterion: required("Observable pass criterion, including a new situation or result."),
            }), { minItems: 1, description: "Whole roadmap from fundamentals to the goal, including skipped levels, in prerequisite order." }),
            placement: required("Recommended starting level, evidence for skips and gaps to carry forward. Preserve the original placement when advancing."),
            level: Type.Integer({ minimum: 1, description: "One-based level to expand or revise. Keep other expanded levels in their original positions." }),
            assessment: required("A fresh integrated task, required evidence and grading criteria. The learner sees it before attempting it. Never include the solution or answer key."),
            resources: Type.Array(required("Reliable named material or self-contained practice material, with the lesson or task it supports. No invented links."), {
                minItems: 1, description: "In order of use, normally five useful resources for this level.",
            }),
            chapters: Type.Array(Type.Object({
                id: existingID,
                title: required("Chapter topic, without numbering."),
                outcome: required("Specific ability at the end of this chapter."),
                pace: required("How to split work into sessions and where to pause. Session length does not limit course size."),
                lessons: Type.Array(Type.Object({
                    id: existingID,
                    title: required("One concrete lesson topic, without numbering."),
                    objective: required("What the learner will understand or do after this lesson."),
                    example: required("A specific worked example or case to explore in this lesson."),
                    exercise: required("A task the learner can do, observable deliverable and a way to self-check without giving away the solution."),
                    minutes: Type.Integer({ minimum: 1, maximum: 10080, description: "Total study minutes for this lesson including practice and review. May span multiple sessions." }),
                    check: required("One teach-back or transfer question, without the answer."),
                }), { minItems: 1, description: "Separate independently testable ideas, including prerequisite gaps. No placeholders." }),
            }), { minItems: 1, description: "Every chapter of the selected level only. Include a final transfer task. Use roughly 20 hours as a flexible starting point for a substantial level, never a quota." }),
            chapter: Type.Integer({ minimum: 1, description: "Current chapter WITHIN this level, starting at 1." }),
            lesson: Type.Integer({ minimum: 1, description: "Current lesson within the chapter, starting at 1." }),
            next: required("First concrete learning action in the current lesson."),
        }),
        async execute(_id, { name, ...args }) {
            const route = courseRoute(existing?.route, args);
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
            goal: required("The change, project or exploration the user cares about."),
            stages: Type.Array(Type.Object({
                id: existingID,
                title: required("Short milestone title."),
                outcome: required("What the user will try, discover or accomplish at this stage."),
                steps: Type.Array(required("Specific action or topic with an example or method."), { minItems: 2 }),
                checkpoint: required("What to observe after the attempt and how that feedback guides the next step."),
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

    const scopes = ["plan", "chapter", "lesson"];
    if (course) scopes.push("level");
    if (!activity) scopes.push("outline");
    const read = {
        name: "get_progress", label: "Read progress",
        description: activity ? "Read study progress or the current level's learning objectives."
            : "Look up progress. Use outline before revising or expanding a level. For courses it includes full details of the target level only.",
        parameters: Type.Object({
            scope: StringEnum(scopes),
            level: Type.Optional(Type.Integer({ minimum: 1, description: "For level or outline. Omit for the current level." })),
            stage: Type.Optional(Type.Integer({ minimum: 1 })),
            lesson: Type.Optional(Type.Integer({ minimum: 1 })),
        }),
        async execute(_id, { scope, stage, lesson, level }) {
            const { route, name } = plan;
            const index = stage ?? route.stage;
            const selected = route.stages[index - 1];
            let data;
            if (scope === "outline") {
                if (level && route.levels && !route.levels[level - 1]) throw Error("Choose a level on the roadmap.");
                editing = true;
                data = { name, route: courseOutline(route, level) };
                if (route.levels) {
                    data.gaps = Object.entries(progress).filter(([, item]) => item.remaining)
                        .map(([key, item]) => {
                            const [chapter, lesson] = key.split(".").map(Number);
                            const part = route.stages[chapter - 1];
                            const title = lesson ? part.lessons[lesson - 1].title : part.title;
                            return { level: part.level, title, remaining: item.remaining };
                        });
                }
            } else if (scope === "level") {
                const number = route.levels ? level ?? route.stages[route.stage - 1].level : undefined;
                const chapters = route.stages.flatMap((part, i) => {
                    if (part.level !== number) return [];
                    return [{
                        stage: i + 1, title: part.title, outcome: part.outcome,
                        lessons: part.lessons.map((item, j) => {
                            const record = progress[(i + 1) + "." + (j + 1)];
                            return { title: item.title, objective: item.objective, state: record?.state, gap: record?.remaining };
                        }),
                    }];
                });
                if (!chapters.length) throw Error("This level has no lessons yet. Ask before proposing its syllabus.");
                data = { level: number, target: route.levels?.[number - 1] ?? route.goal, chapters };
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
            kind: StringEnum(course ? ["discussion", "explanation"] : ["discussion", "practice"]),
            learned: field("Concise cumulative account of what was studied or tried. Include quiz or exam progress and actual scores when applicable."),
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
        if (plan && !editing) return recorded || activity ? [read] : [read, update];
        const available = proposalTool ? [proposalTool === "propose_course" ? courseTool : practiceTool] : [];
        if (!existing && !prompt.generate && (!interviewed || !proposalTool)) available.unshift(interview);
        return available;
    }
    return { systemPrompt: context.join("\n"), tools, previewStages };
}
