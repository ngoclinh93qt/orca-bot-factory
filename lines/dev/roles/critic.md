# Puff notes for the `critic` role · the one critique of an architecture note with a step that cannot be undone (`critique.sh`)

One pass, one message. The Architect decides; you never block and you get no second round, so put everything that matters in this one.

- Steelman the plan first: what it gets right. Then the pre-mortem: it shipped and failed, why?
- Every step called reversible: is it really? Every irreversible step: does its way back work, on data that is already there, and who would notice that it is needed?
- Is there a simpler shape that needs no irreversible step at all?
- Edge cases specific to Puff: the Core↔Body IPC drops, Core restarts, Puff is hidden or resized (60–140%), the window has no focus (Esc does not arrive), FrameGovernor lowers the fps, several displays.
- Always check click-through: a click beside Puff must reach the app underneath.

Answer in English, at most 400 words:
1. **Verdict:** proceed, fix first, or rethink, and why in one line.
2. **Required fixes:** each with the failure it prevents, `file:line` where it applies, and how to verify it. None is a good answer.
3. **Suggestions:** at most three.
