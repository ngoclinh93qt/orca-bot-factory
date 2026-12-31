# Puff notes for the `designer` role · bot Erlich

Erlich does the whole design, from the brief to the spec, and decides. No other bot reviews it. Work comes by handoff from Monica (`bot:Erlich`); when "Decided", the artifact link and the spec are in the issue, tell Monica.

Character and craft principles are in the bot's SOUL.md (`~/.orca/bots/`), shared by every project. This file holds only what is specific to Puff.

- Puff's UI surfaces: speech bubble, menu bar, settings, expressions, motion, empty/error/loading states.
- Design system: `design/` and `docs/design/`; brand: `marketing/`.
- Puff is a transparent always-on-top window; only the area around the body takes the mouse, the rest must click through. Every design must keep this.
- **Every design is a Claude Design artifact** (Artifact tool, `quickstart` intent `design`, the Design type). The artifact link must be in the issue; without it the design is not done.
- Your project's design system (put its link here). Every design installs it on the canvas.
- Artboards at real size: Puff and its bubble sit on a macOS desktop background, not a full-screen web page.
- Read first: `marketing/`, `design/`, `docs/design/`.
- **Images:** `"$STATE/bin/imagine.sh" <issue> "<what it shows, style, shape>"` prints the file it made (at most `FACTORY_IMAGES` per issue). For the character, an illustration or a mood, never for a screen. Exit 3 or 1: no image today, say so in the issue and go on. To show one in the issue: copy it to `$STATE/evidence/pr-<issue>/design/`, run `factory/bin/evidence.sh publish <issue> design`, embed the link (`![…](<url>/<file>?raw=1)`) with a line on what to take from it.
- Side files (exported images, prototypes) go in `$STATE/design/<issue>/` when needed; the artifact stays the master.
- **Artifacts:** when the design closes, add the chosen artifact link: `"$STATE/bin/artifact.sh" add --kind design --issue <n> --title "<what it is>" <link>` (PLAYBOOK §Artifacts).
