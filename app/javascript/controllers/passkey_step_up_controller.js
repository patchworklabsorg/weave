import { Controller } from "@hotwired/stimulus"
import { errorMessage, fetchOptions, requestOptions, serializeAssertion } from "../lib/webauthn"

// Connects to data-controller="passkey-step-up"
//
// Asks for a passkey before a sensitive form goes out: gets a challenge from
// the server, has the device sign it, and posts the result in the form.
export default class extends Controller {
  static targets = ["credential", "button", "error"]
  static values = { optionsUrl: String }

  async confirm() {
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
