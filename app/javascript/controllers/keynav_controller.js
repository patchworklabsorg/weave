import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"

// The single-key shortcuts of the admin layout (see the KeyboardHints concern
// for the list that people read):
//   j / k   focus the link of the next or previous row ([data-row-link])
//   b       go up a level (backValue)
//   ?       show or hide the hints strip
//
// The rows use real focus, so Enter, the focus outline and screen readers
// need nothing from here.
export default class extends Controller {
  static targets = ["hints", "dismiss"]
  static values = { back: String }

  key(event) {
    if (event.defaultPrevented || event.metaKey || event.ctrlKey || event.altKey || event.isComposing) return
    if (this.element.inert || document.querySelector("dialog[open]")) return

    // From the search box of a list, the arrow goes to its first row.
    if (event.key === "ArrowDown" && event.target.matches("input[type=search]")) return this.move(event, 1)
    if (event.target.closest("input, textarea, select, [contenteditable]:not([contenteditable=false])")) return

    switch (event.key) {
      case "j": return this.move(event, 1)
      case "k": return this.move(event, -1)
      case "b": return this.back(event)
      case "?": return this.toggleHints(event)
    }
  }

  move(event, step) {
    const links = Array.from(this.element.querySelectorAll("[data-row-link]")).filter((link) => link.checkVisibility())
    if (links.length === 0) return
    event.preventDefault()
    const current = links.findIndex((link) => (link.closest("tr, .record") || link).contains(document.activeElement))
    const next = current === -1 ? 0 : Math.min(Math.max(current + step, 0), links.length - 1)
    links[next].focus()
  }

  // A stray b must not throw away a half-filled form.
  edited(event) {
    if (event.target.type !== "search") this.hasEdits = true
  }

  back(event) {
    if (!this.backValue || this.hasEdits || event.repeat) return
    event.preventDefault()
    Turbo.visit(this.backValue)
  }

  toggleHints(event) {
    if (!this.hasHintsTarget) return
    event.preventDefault()
    const open = this.hintsTarget.hidden
    if (open) this.opener = document.activeElement
    this.hintsTarget.hidden = !open
    open ? this.dismissTarget.focus() : this.restoreFocus()
  }

  // "Got it": the form saves it, the strip closes now. Pages that Turbo cached
  // before still have the strip open, so they go.
  dismiss() {
    this.hintsTarget.hidden = true
    this.restoreFocus()
    Turbo.cache.clear()
  }

  restoreFocus() {
    if (this.opener?.isConnected) this.opener.focus()
    this.opener = null
  }
}
