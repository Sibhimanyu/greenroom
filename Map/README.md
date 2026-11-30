# Map: how Greenroom works

An interactive map of the app, for engineers and for teammates who do not read code. One self-contained page, `docs/map.html`, opens by double-click with no network.

## Use it

The page draws diagrams in the same visual language as the site's flow diagrams (`docs/how-it-works.html`): a dashed "Your Mac" zone and an "Internet" zone, kicker labels over groups of boxes, orthogonal arrows only. Green arrows stay on the Mac, amber ones can leave it; thick = a continuous stream, thin = one-shot. Process boxes are green, inputs grey, data at rest dashed, outside services white with amber notes.

- **Overview** (opens here): the whole app at area level, hand-authored in `Map/data/overview.json`. Click a box to open its area.
- **Area**: the area's parts as boxes on a grid with only the strongest part-to-part links (top few by weight; of a pair only the stronger direction), and a dashed "other areas" strip (leans on / leaned on by). Click a part for detail, a dashed box to open that area.
- **Flow**: pick one at the top. Steps are numbered, larger boxes in three columns, laid out so consecutive steps stay neighbours (rows turn like a snake), with a kicker for the area each happens in. Long flows scroll down instead of shrinking. Steps that talk to Zoom's servers sit in the Internet zone with amber arrows. Prev/Next, Play, or the arrow keys; the current box is lit, the arrows walked so far stay drawn, the rest stays visible but quiet. Click a box to jump to its step.
- Detail panel: plain or engineer text, codemap lines and gotchas, files, uses / used by.
- Plain / Engineer switch: Plain uses everyday words and hides every file and type name. Engineer adds codemap text, "to change it, go to" lines, gotchas, file lists and type names, and swaps each box's subtitle.
- Search (`/`): areas, parts, and in Engineer mode file and type names. Enter jumps to the match.
- Breadcrumbs `Overview > Area > Flow`; Esc steps back (search, part, flow, area). Wheel/trackpad scroll pans, Ctrl or Cmd + scroll (pinch) zooms, drag pans, `-`, `+` and Fit in the corner. Diagrams scale to fit the window.
- For screenshots: `map.html?area=zoom`, `?flow=press-start&step=6`, `&mode=eng` open a view directly.

## Regenerate

From the repo root:

    node Map/build.mjs

Plain Node 18+, nothing to install. It reads `AGENTS.md`, `codemap/*.md`, `App/**/*.swift`, `Map/data/*.json` and `Map/template.html`, and writes `docs/map.html`. It prints the counts, any Swift file it could not place (they go in an "Other" part), and warnings. A non-zero exit means a warning needs fixing.

## What is generated and what is written by hand

| Generated each run | Written by hand |
|---|---|
| Areas, from the codemaps (names and descriptions) | Plain wording, `Map/data/plain.json` |
| File lists, declared types, line counts | Flows, `Map/data/flows.json` |
| Links: file A mentions a type declared in file B (types shorter than 5 letters, very common names and names declared in more than 3 files are skipped), summed to part-to-part and area-to-area weights | Which part each file belongs to: the `PARTS` rules at the top of `build.mjs` (first matching pattern wins) |
| Area diagrams: which links are strongest, grid placement, arrow routing | The overview diagram, `Map/data/overview.json` |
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
          "ref": "App/Zoom/ZoomMeetingSDKClient.swift:1566",
          "title": "Zoom: start as host", "sub": "camera and mic on, waits until you are in",
          "subEng": "startAsHost(meetingNumber:zak:)",
          "zone": "internet", "kind": "external", "arrow": "net" }
      ]
    }

- `part` is a part id (`area/part`, see the ids in `build.mjs`).
- Only write steps you traced in the code. `ref` is `file:line` where the step happens; the generator checks the file and line exist and that the file belongs to the step's part.
- Write the plain sentence with "the meeting" and "everyone", never "class".
- Optional per-step fields for the diagram; all have defaults, so a flow without them still builds:
  - `title`: the box title, a short plain phrase (default: the part's plain name).
  - `sub`: one plain line under the title (default: the first sentence of `plain`, cut to two lines).
  - `subEng`: the line shown in Engineer mode (default: the file name of `ref`).
  - `zone`: `mac` (default) or `internet`. Internet steps sit in the Internet column on the right, beside the row they belong to. An arrow into or out of an Internet step is always amber.
  - `kind`: `process` (default), `input` (grey), `data` (dashed, data at rest) or `external` (white box, amber note; the default for internet steps).
  - `arrow`: `local` or `net`, the arrow coming INTO this step (default: `net` when either end is in the Internet zone). `stream`: true draws it thick. `label`: a short amber/green edge label.
- Re-run `node Map/build.mjs`. Line numbers drift: re-check refs when the code moves.

## Overview data (`Map/data/overview.json`)

`boxes`: `id`, `title`, `plain` (plain subtitle, no file or type names), `eng` (engineer subtitle), optional `note` (the emphasised third line), `kind` (`process|input|data|external`), `zone` (`mac|internet`), `group` (the kicker over a group; shown above the first box of a run, not repeated when the box above or to the left has the same group), `col` and `row` (grid cell; internet boxes, and only they, sit in column `netCol`), `area` (an area id, where a click goes) and optional `part` (a part id in that area, selected on arrival).
`arrows`: `from`, `to`, `scope` (`local|net`), `flow` (`stream|oneshot`), optional `label` (use `\n` for a second line) and `both` (arrowheads at both ends).
Arrows are routed automatically around the boxes; leave empty grid cells where an arrow should run straight. The generator checks ids, kinds, cells and that an arrow touching the Internet zone is `net`. Keep claims true to `AGENTS.md`, the codemaps and the code.

## Files

- `build.mjs`: the generator.
- `template.html`: the page (styles, script). Tokens follow `DESIGN.md`.
- `data/plain.json`, `data/flows.json`, `data/overview.json`: hand-written.
- `vendor/`: nothing is vendored now, see `vendor/README.md`.
- `docs/map.html`: generated output, published with the site (GitHub Pages serves `docs/`).
