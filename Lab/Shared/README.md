# Lab's own copies of Greenroom files

Greenroom Lab is a separate app. These files began in Greenroom's `App/` (copied 2026-12-30; last `App/` commit on this branch: `d447c25c1`) and
now belong to Lab. Same subfolders as `App/`.

- Lab and its session helper build from `Lab/` alone. Never add a path to `../App` in `Lab/project.yml` or `Lab/Agent/helper/project.yml`.
- A fix made in Greenroom does not arrive here by itself. Bring it over by hand when Lab needs it: `Lab/scripts/shared-drift.sh` lists what changed in `App/` since the commit in `COPIED_AT`.
- Edit these freely for Lab; nothing in Greenroom reads them.

## Copied later: account, upload and sharing (2026-12-31, docs/specs/lab-web.md)

Cut to what Lab does, and on Lab's routes (`/api/lab/...`). Listed one by one in `Lab/project.yml` (app and tests).

| File (from the same path in `App/`) | What was cut or changed |
|---|---|
| `Account/ServiceClient.swift` | the required-update screen and URLSession helpers; `LabService.identify` puts the version headers on |
| `Account/AccountRules.swift` | the session library; its own Keychain key and device name |
| `Account/ConnectionsRules.swift` | own-app credentials, their sync, the setup guide |
| `Share/ShareEngine.swift` | sharing during an upload, edited rooms recordings, reactions, posters, media outside the folder, renders; folder "Greenroom Lab" |
| `Share/ShareManifestRules.swift` | chat, questions and edit documents; Lab's include rule (the folder as it is but live logs and half-made files) |
| `Share/ShareStateRules.swift` | the receiver's side; the record keeps only the upload |
| `Share/CarrierRules.swift`, `Share/CarrierClient.swift` | download, versions, direct editing, renders, section scopes, Allow Zoho Mail; `/api/lab/` routes |
| `Share/CloudCommitRules.swift` (from `CloudLifecycleRules.swift`) | only commit and progress; video in `web/`, poster `thumbnail.jpg` |
| `Share/ShareConnectRules.swift` | only the invitation email answer |
| `Share/ShareProblem.swift` | Lab's words |
| `Share/WorkDriveClient.swift` | `PackageSource`, `DirectService`, section and remove calls |
| `Share/LiveWorkDriveClient.swift` | `LinkDownload` |
| `Share/ZohoRules.swift` | unchanged |

`SecretStore` is not copied: Lab already had its own (`App/Shims/SecretStore.swift`), now saying whether a save worked.
