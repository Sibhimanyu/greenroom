# Upgrade from 1.16

- **U3 (built):** A cloud delete keeps local folders, unlinks their library ID and marks them “Deleted from the cloud · still on this Mac”. The local-only marker prevents the migration from adopting them again. A cloud delete without an identifiable row is refused; separate local-only deletion may still move the folder to Finder Trash. A retained folder remembers its former row and relinks when that row is observed live after restore. An old share record cannot reattach or auto-upload it; an explicit new cloud save may create a new link.
- **U4 (built):** A 403 or 404 on rename or delete of an upload with no channel ID explains that its channel is not connected and offers to open that video in YouTube Studio.
- **U5 (built):** The first successful Save shows a dismissible note that Save keeps a version and Export makes the video file. Dismissal is remembered.
- **U2 (built):** Ask once per service before saving local own-app keys to the account; remember the choice and allow changing it in Settings.
- **U1 (built):** A saved 1.16 channel and refresh token continue to upload through the desktop client that issued the token. Sign-in offers once to connect the channel to the account; old tokens are revoked and cleared only after the server lists a channel. A missing connection stops an automatic upload with a visible notice.
- **U6 (built):** Signed-out wording describes the connection on this Mac; source comments describe the real Account tab and the account and legacy YouTube paths.
