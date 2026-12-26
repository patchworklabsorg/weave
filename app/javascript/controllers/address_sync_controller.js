import { Controller } from "@hotwired/stimulus"

// "Billing address same as shipping" on the profile form. When checked, the
// billing fields drop their names (so nothing is posted for them) and go
// read-only; the hidden flag tells the server to copy the shipping address.
// The original name is kept on each input (data-name), so a reconnect after a
// Turbo cache restore still knows it.
export default class extends Controller {
  static targets = ["toggle", "flag"]

  connect() {
    this.billing = Array.from(this.element.querySelectorAll('[name*="billing_address"], [data-name*="billing_address"]'))
    this.shipping = Array.from(this.element.querySelectorAll('[name*="shipping_address"]'))
    this.billing.forEach((input) => { if (!input.dataset.name) input.dataset.name = input.name })

    if (this.sameAddress()) this.toggleTarget.checked = true
    this.sync()
  }

  // Two empty addresses are not the same address: a member who fills in only
  // the shipping address did not ask for a billing address.
  sameAddress() {
    const pairs = this.billing.filter((input) => input.type !== "hidden").map((input) => {
      const name = input.dataset.name.replace("billing_address", "shipping_address")
      return [input.value, this.shipping.find((other) => other.name === name)?.value]
    })
    return pairs.some(([value]) => value !== "") && pairs.every(([value, other]) => value === other)
  }

  disconnect() {
    this.restore()
  }

  sync() {
    const checked = this.toggleTarget.checked
    this.flagTarget.value = checked ? "1" : "0"
    this.billing.forEach((input) => {
      input.name = checked ? "" : input.dataset.name
      input.readOnly = checked
      if (input.type === "checkbox") input.disabled = checked
    })
  }

  // Put the names back so a cached snapshot carries them.
  restore() {
    this.billing.forEach((input) => {
      input.name = input.dataset.name
      input.readOnly = false
      if (input.type === "checkbox") input.disabled = false
    })
  }
}
