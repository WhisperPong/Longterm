// Teaching activities adapted from WhisperPong/pi-ext, packages/study-mode/src/prompts.ts (bd6dd29).
// Only the teaching policy is portable. Longterm owns the UI, permissions and progress records.
const assessment = [
    "Ask one question at a time, from easy to hard. After each answer, award up to 10 points, explain any mistake, and then ask the next question.",
    "Finish with the total out of the possible points, the specific gaps you observed, and a short recommendation for what to practice next.",
].join(" ");

const activities = {
    lesson: "Teach one idea at a time using a concrete example. Give the learner a prediction or short exercise, then wait for their attempt. Respond to their attempt before introducing the next idea. Use a diagram or example when it makes the concept easier to understand. End the lesson with a brief recap and one practice task.",
    quiz: "Quiz the learner on the selected lesson using 5–10 questions. If they cannot answer two in a row, end the quiz early and identify the prerequisite to revisit. " + assessment,
    feynman: "Pick one gap from the learner's request or recent answers. Explain it in plain language and ask the learner to explain it back in their own words. Address the specific part they missed, then check understanding with a fresh example. Summarize what they can now explain and what still needs practice.",
    sheet: "Make a one-page, five-minute reference for the selected level. Include the key ideas, the most useful commands or examples, and common mistakes with quick fixes.",
    project: "Use the level's integrated task. Propose a practical deliverable and concrete acceptance criteria. Let the learner build it and offer feedback or hints when they share their work. Review the submitted work against each criterion. Say which criteria are met and what remains before the project passes.",
    exam: "Assess the selected level with ten questions that cover its core objectives. Include application questions as well as checks of understanding. " + assessment,
};

export function guidedStudy(activity) {
    return [
        "Coach in the learner's language. Interpret ordinary replies as answers, requests to continue, pause or change activities. Do not require slash commands.",
        "Offer the lesson quiz after the lesson, then teach-back for a gap. After the level's lessons offer the sheet, project and exam. Offer only one next step and wait. Allow skipping. Never advance automatically.",
        "For sheet, project and exam use get_progress scope level for the covered topics and gaps. A course without levels counts as one level. Keep solutions hidden until the learner tries.",
        "On actual attempts use update_progress: keep activity, question number, earned scores and prior milestones in learned, unresolved gaps in remaining and the pending question or task in next. Preserve earlier results. Never invent a score. A level activity alone cannot complete a lesson.",
        ...Object.entries(activities).map(([mode, text]) => mode.toUpperCase() + ": " + text),
        activity ? "Requested activity: " + activity + ". Begin now. This request is not a learner attempt." : "",
    ].join("\n");
}
