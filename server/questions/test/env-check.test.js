// The env file check names what is missing and never shows a value.
const test = require("node:test");
const assert = require("node:assert");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const script = path.join(__dirname, "../../../scripts/appsail-env-check.sh");
function check(text) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "env-"));
  const file = path.join(dir, "dev.env");
  fs.writeFileSync(file, text);
  const run = spawnSync("bash", [script, file], { encoding: "utf8" });
  fs.rmSync(dir, { recursive: true, force: true });
  return { code: run.status, out: run.stdout + run.stderr };
}

test("names what is missing, never a value", () => {
  const { code, out } = check("ZOHO_CLIENT_ID=abc123secret\n# ZOHO_CLIENT_SECRET=old\nWORKDRIVE_TOKEN_KEY=\nGUEST_ROOMS=1\n");
  assert.strictEqual(code, 1);
  assert.match(out, /needed: ZOHO_CLIENT_SECRET/);
  assert.match(out, /needed: WORKDRIVE_TOKEN_KEY/);
  assert.match(out, /needed: CONNECTIONS_KEY/);
  assert.match(out, /if the console has it\): PURGE_SECRET/);
  assert.doesNotMatch(out, /abc123secret|GUEST_ROOMS|X_ZOHO|DEPLOY_ID|: ZOHO_CLIENT_ID\b/);
});

test("passes with the needed ones", () => {
  assert.strictEqual(check("ZOHO_CLIENT_ID=a\nZOHO_CLIENT_SECRET=b\nWORKDRIVE_TOKEN_KEY=c\nCONNECTIONS_KEY=d\n").code, 0);
});
