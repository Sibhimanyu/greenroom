#!/bin/bash
# Makes a link that lets one person create one lab (LA11): server/lab/create-link.sh <email>. It asks the Development server, with
# LAB_ORIGIN and CREATE_LINK_SECRET from server/lab/dev.env, and prints the link and nothing else. The link is for that address only, works
# once and ends after 7 days: send it to them yourself.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ENV_FILE="${LAB_DEV_ENV:-$HERE/dev.env}"
[ "$#" -eq 1 ] || { echo "usage: server/lab/create-link.sh <email>" >&2; exit 2; }
[ -s "$ENV_FILE" ] || { echo "error: $ENV_FILE is missing (README.md lists what goes in it)" >&2; exit 1; }
# In node, so that the secret is in no command line and is never printed.
exec node -e '
const fs = require("fs");
const [envFile, email] = process.argv.slice(1);
const env = {};
for (const line of fs.readFileSync(envFile, "utf8").split("\n")) {
  const m = /^\s*([A-Z][A-Z0-9_]*)\s*=\s*(.*?)\s*$/.exec(line);
  if (m) env[m[1]] = m[2].replace(/^"(.*)"$/, "$1");
}
const stop = (words) => { console.error("error: " + words); process.exitCode = 1; };
(async () => {
  for (const k of ["LAB_ORIGIN", "CREATE_LINK_SECRET"]) if (!env[k]) return stop(k + " is not in " + envFile);
  const origin = env.LAB_ORIGIN.replace(/\/+$/, "");
  if (!/^https:\/\/|^http:\/\/(127\.0\.0\.1|localhost)(:|$)/.test(origin)) return stop("LAB_ORIGIN must be https");
  let r, body;
  try {
    r = await fetch(origin + "/api/internal/lab-create-link", { method: "POST", redirect: "error", signal: AbortSignal.timeout(20000),
      headers: { "content-type": "application/json", "x-create-secret": env.CREATE_LINK_SECRET }, body: JSON.stringify({ email }) });
    body = await r.json();
  } catch (_) { return stop("the server did not answer"); }
  if (r.status === 404) return stop("refused: is CREATE_LINK_SECRET the same on the server, and is it deployed?");
  if (r.status !== 200 || !body.link) return stop(body.error || "the server answered " + r.status);
  console.log(body.link);
})();
' "$ENV_FILE" "$1"
