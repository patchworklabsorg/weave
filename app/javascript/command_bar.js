// The shared command bar (needle), plus the two commands that stay Weave's.
//
// needle does the searching, the grouping and the routing, the same in every
// Patchwork app. It never changes the theme or signs anybody out: a row with
// data-command fires `command-bar:command` and the app does the work. That
// keeps Weave's session handling in Weave.
//
// vendor/needle is a copy pinned by vendor/needle/NEEDLE-VERSION. Do not edit
// it here. Change it in patchworklabsorg/needle and vendor it again;
// bin/check-vendored-needle fails the build if it was edited in place.
import "../../vendor/needle/needle.js"

document.addEventListener("command-bar:command", (event) => {
  switch (event.detail.command) {
    case "theme":
      document.querySelector("[data-theme-toggle]")?.click()
      break
    case "signout":
      // A real form submit, so Rails gets the CSRF token and the DELETE verb.
      document.querySelector("[data-command-bar-signout]")?.requestSubmit()
      break
  }
})
