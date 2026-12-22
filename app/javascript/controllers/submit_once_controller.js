import { Controller } from "@hotwired/stimulus"

// Stops a double-click from sending a form twice. For forms with Turbo off:
// Turbo disables the button on its own.
export default class extends Controller {
  submit(event) {
    if (event.submitter) event.submitter.disabled = true
  }
}
