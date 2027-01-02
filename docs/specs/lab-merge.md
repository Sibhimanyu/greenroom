# Bringing Greenroom Lab to main (plan)

Asked for by the owner 2027-01-02. Not started. Two apps and two web apps in one repository, each built and released on its own.

## Before
1. Architecture checks (codebase-design and code-review), read-only. What would hurt Greenroom, or cost much more to change after the merge, is fixed first; the rest goes on a list.
2. The real try on one Mac laptop: join, session, recording, upload, playback. What it turns up is fixed.
3. Everything green on the branch: server/lab, agent workspace, `care` and `live`, helper, Lab app, Windows workflow.
4. Greenroom unchanged: its server tests, `scripts/check.sh`, and a read of every file outside Lab that the branch changes (`git diff --name-only <merge base> HEAD`, without `Lab/`, `server/lab/`, `docs/lab/`, `docs/specs/lab*`).

## The merge
5. A temporary worktree of `origin/main`. Merge the branch as one commit (squash), as 2.0.0 was. `docs/lab/latest` and the installers on main are the published ones: keep the newest of the two.
6. Look for what must not be public: keys, `dev.env`, `.catalystrc`, company addresses, `plans/`, model weights, recordings, people's names.
7. Run 3 and 4 again on the merged tree. Show the owner what goes in. Push only after their yes.
8. After the push: the site is up, both install commands still fetch the same release, Greenroom's update feed is untouched.

## Not part of it
Greenroom's Production, Lab's Production, releasing either Mac app and a new agent: each needs its own yes.

## Way back
One commit, so one revert. Nothing deployed depends on it: the site's `docs/lab/` is already on main and stays.
