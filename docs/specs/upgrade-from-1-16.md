# Upgrade from 1.16

- **U3 (built):** A cloud delete keeps local folders, unlinks their library ID and marks them “Deleted from the cloud · still on this Mac”. The local-only marker prevents the migration from adopting them again. A local-only deletion may still move the folder to Finder Trash. A retained folder remembers its former row and relinks when that row is observed live after restore.
- **U4 (built):** A 403 or 404 on rename or delete of an upload with no channel ID explains that its channel is not connected and offers to open that video in YouTube Studio.
- **U5 (built):** The first successful Save shows a dismissible note that Save keeps a version and Export makes the video file. Dismissal is remembered.
- **U2 (built):** Ask once per service before saving local own-app keys to the account; remember the choice and allow changing it in Settings.
- **U1, U6:** Not yet built.
