import { Controller } from "@hotwired/stimulus"

// Stops a double-click from sending a form twice. For forms with Turbo off:
// Turbo disables the button on its own.
export default class extends Controller {
  connect() {
    // The browser can show this page again after Back with the button still
    // disabled.
    this.enable = () => { if (this.button) this.button.disabled = false }
    window.addEventListener("pageshow", this.enable)
  }

  disconnect() {
    window.removeEventListener("pageshow", this.enable)
  }

  submit(event) {
    this.button = event.submitter
    if (this.button) this.button.disabled = true
  }
}
