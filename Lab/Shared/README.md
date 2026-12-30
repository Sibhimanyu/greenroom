# Lab's own copies of Greenroom files

Greenroom Lab is a separate app. These files began in Greenroom's `App/` (copied 2026-12-30; last `App/` commit on this branch: `d447c25c1`) and
now belong to Lab. Same subfolders as `App/`.

- Lab and its session helper build from `Lab/` alone. Never add a path to `../App` in `Lab/project.yml` or `Lab/Agent/helper/project.yml`.
- A fix made in Greenroom does not arrive here by itself. Bring it over by hand when Lab needs it.
- Edit these freely for Lab; nothing in Greenroom reads them.
