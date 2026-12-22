import { Controller } from "@hotwired/stimulus"
import {
  errorMessage,
  fetchOptions,
  passkeysSupported,
  requestOptions,
  serializeAssertion
} from "../lib/webauthn"

// Connects to data-controller="passkey-confirm"
//
// Confirms who the signed-in person is with one of their passkeys, on
// /step_up: gets a challenge, has the passkey sign it, and posts the form.
export default class extends Controller {
  static targets = ["credential", "button", "error", "unsupported"]
  static values = { optionsUrl: String }

  connect() {
    if (passkeysSupported()) return

    this.buttonTarget.disabled = true
    this.unsupportedTarget.hidden = false
  }

  async confirm(event) {
    event.preventDefault()
    this.errorTarget.hidden = true
    this.setBusy(true)

    try {
      const options = await fetchOptions(this.optionsUrlValue)
      const credential = await navigator.credentials.get({ publicKey: requestOptions(options) })
      if (!credential) throw new Error("No passkey was returned")

      this.credentialTarget.value = serializeAssertion(credential)
      // submit(), not requestSubmit(): the submit event would start this again.
      this.element.submit()
    } catch (error) {
      this.errorTarget.textContent = errorMessage(error)
      this.errorTarget.hidden = false
      this.setBusy(false)
    }
  }

  setBusy(busy) {
    this.buttonTarget.disabled = busy
    this.buttonTarget.setAttribute("aria-busy", busy ? "true" : "false")
  }
}
