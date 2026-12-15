# greenroom.onslate.in (short address for audience questions)

A Catalyst Slate app named `greenroom` in the "greenroom" project (Development). Slate gave it
`https://greenroom.onslate.in`. Its only page sends visitors on to the questions app on AppSail
(`https://greenroom-50047860247.development.catalystappsail.in`), keeping `?c=CODE` and `#CODE`.
Slate answers its own 404 for other paths, so a typed short link is `greenroom.onslate.in`
(then the code), or `greenroom.onslate.in/#CODE`.

Deploy: `catalyst init --project 53069000044891291 --org 60083782173 -ni`, then
`catalyst deploy --only slate:greenroom -ni` from this folder (`source` is `site`; if the CLI
wants an absolute path, use one).
