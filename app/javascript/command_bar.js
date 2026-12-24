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

// Signing out by the top bar's button, not through the bar's own row. The bar
// drops the recent picks for its own row; every other way out has to say so, or
// the next person at this browser opens the bar and reads the last one's rows
// (needle docs/PROTOCOL.md, "The element").
document.addEventListener("submit", (event) => {
  const form = event.target
  if (!(form instanceof HTMLFormElement)) return
  if (new URL(form.action, window.location.href).pathname !== logoutPath()) return
  document.querySelector("pw-command-bar")?.forgetRecent?.()
})

// The one the hidden form in the bar's own markup posts to, so this file holds
// no path of its own.
function logoutPath() {
  const form = document.querySelector("[data-command-bar-signout]")
  return form ? new URL(form.action, window.location.href).pathname : "/logout"
}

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
