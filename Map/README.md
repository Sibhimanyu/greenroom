# Map: how Greenroom works

An interactive map of the app, for engineers and for teammates who do not read code. One self-contained page, `Map/index.html`, opens by double-click with no network.

## Use it

- Opens on the 11 areas (one per codemap). Click an area to see what it does and what it touches; double-click it (or press "Open its parts") to see its parts.
- Selecting a node shows what it leans on (solid green arrows) and what leans on it (dashed grey), and fades the rest.
- Plain / Engineer switch: Plain uses everyday words and hides every file and type name. Engineer adds codemap text, "to change it, go to" lines, gotchas, file lists and type names.
- Search (`/`): areas, parts, and in Engineer mode file and type names. Enter jumps to the match.
- Flows (picker at the top): step with Prev/Next or the arrow keys, or Play. The part for each step lights up and the path so far stays drawn. Esc steps back: search, selection, flow, then up to the overview.

## Regenerate

From the repo root:

    node Map/build.mjs

Plain Node 18+, nothing to install. It reads `AGENTS.md`, `codemap/*.md`, `App/**/*.swift`, `Map/data/*.json`, `Map/template.html` and `Map/vendor/cytoscape.min.js`, and writes `Map/index.html`. It prints the counts, any Swift file it could not place (they go in an "Other" part), and warnings. A non-zero exit means a warning needs fixing.

## What is generated and what is written by hand

| Generated each run | Written by hand |
|---|---|
| Areas, from the codemaps (names and descriptions) | Plain wording, `Map/data/plain.json` |
| File lists, declared types, line counts | Flows, `Map/data/flows.json` |
| Links: file A mentions a type declared in file B (types shorter than 5 letters, very common names and names declared in more than 3 files are skipped), summed to part-to-part and area-to-area weights | Which part each file belongs to: the `PARTS` rules at the top of `build.mjs` (first matching pattern wins) |
| "To change X" and gotcha lines shown on a part: codemap lines that name one of its files or types | Page design: `Map/template.html` |

When you add a Swift file, it lands in a part by its name or folder. If no rule matches, the generator lists it as unplaced: add it to a rule in `PARTS` (or add a part there and an entry for it in `plain.json`).
When you add a part, add `areas/parts` text in `plain.json`; the generator warns about any part without one.

## Add a flow

Add an object to `Map/data/flows.json`:

    {
      "id": "short-id", "title": "I press ...", "intro": "one line",
      "steps": [
        { "part": "zoom/sdk-client",
          "plain": "One or two everyday sentences. No file or type names.",
          "engineer": "The real function and type names, in order.",
          "ref": "App/Zoom/ZoomMeetingSDKClient.swift:1566" }
      ]
    }

- `part` is a part id (`area/part`, see the ids in `build.mjs`).
- Only write steps you traced in the code. `ref` is `file:line` where the step happens; the generator checks the file and line exist and that the file belongs to the step's part.
- Write the plain sentence with "the meeting" and "everyone", never "class".
- Re-run `node Map/build.mjs`. Line numbers drift: re-check refs when the code moves.

## Files

- `build.mjs`: the generator.
- `template.html`: the page (styles, script). Tokens follow `DESIGN.md`.
- `data/plain.json`, `data/flows.json`: hand-written.
- `vendor/cytoscape.min.js`: graph library, see `vendor/README.md`.
- `index.html`: generated output.
