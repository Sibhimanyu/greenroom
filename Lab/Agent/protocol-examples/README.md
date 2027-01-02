# One set of examples

A message of each kind between the laptop, the web page and the Lab Mac app (`../PROTOCOL.md` 18, `../PROTOCOL-live.md`),
good and bad. The same files are read by the agent (`../tests/examples.rs`), the server and web
(`../../../server/lab/test/protocol-examples.test.js`) and the Mac app's tests. A message changes here first; then every
side that reads it.

- `page-to-laptop.json`: sent by a page or a Mac. `does` is what the laptop does with a good one.
- `laptop-to-page.json`: sent by the laptop.
- `mac-session.json`: what only a Mac's own connection carries, and its permit.
- `signalling.json`: the data of offers and answers.
- `here.json`: a laptop's `here` with its health (PROTOCOL.md 14), as the server gets it.
