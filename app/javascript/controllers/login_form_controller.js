import { Controller } from "@hotwired/stimulus"

const CHECK_DELAY = 500
const CHECK_TIMEOUT = 3000

// Connects to data-controller="login-form"
//
// Opens the password field when the address signs in with a password (admins
// and users linked to Active Directory). Every other address keeps the
// email-link form. A submit waits for the check, so a person who presses Enter
// early gets the right form. A check that fails gives no answer: the submit
// asks again, and then sends an email link.
export default class extends Controller {
  static targets = ["email", "password", "passwordOnly", "linkOnly", "submitButton", "status"]
  static values = { checkUrl: String, password: Boolean }

  connect() {
    // The server opens the password field again after a refused password.
    this.answer = this.passwordValue ? { email: this.email, password: true } : null
    this.showAnswer()
    // Turbo can restore a copy of the page from the middle of a submit.
    this.submitButtonTarget.disabled = false

    // The browser can keep this page and show it again after Back.
    this.leave = () => {
      this.passwordTarget.value = ""
      this.submitButtonTarget.disabled = false
    }
    window.addEventListener("pagehide", this.leave)
  }

  disconnect() {
    clearTimeout(this.checkTimer)
    window.removeEventListener("pagehide", this.leave)
  }

  get email() {
    return this.emailTarget.value.trim().toLowerCase()
  }

  get answered() {
    return this.answer?.email === this.email
  }

  emailChanged() {
    clearTimeout(this.checkTimer)
    this.showAnswer()
    this.announce()
    if (this.answered || this.email === "" || !this.emailTarget.validity.valid) return

    this.checkTimer = setTimeout(async () => {
      await this.check()
      this.announce()
    }, CHECK_DELAY)
  }

  async submit(event) {
    if (this.sending) return
    if (this.answered) {
      // A password post leaves Turbo, which stops a double click for the rest.
      if (this.answer.password) this.submitButtonTarget.disabled = true
      return
    }

    event.preventDefault()
    clearTimeout(this.checkTimer)
    this.submitButtonTarget.disabled = true
    const email = this.email
    const joined = this.running?.email === email
    let password = await this.check()
    if (password === null && joined && email === this.email) password = await this.check()
    this.submitButtonTarget.disabled = false
    // Another address needs a submit of its own.
    if (email !== this.email) return

    if (password) {
      this.passwordTarget.focus()
    } else {
      this.send()
    }
  }

  sendLink() {
    this.answer = { email: this.email, password: false }
    this.showAnswer()
    this.send()
  }

  send() {
    this.sending = true
    this.element.requestSubmit(this.submitButtonTarget)
    this.sending = false
  }

  // Resolves to true, false, or null when the check failed. Requests for one
  // address at the same time share one check.
  check() {
    const email = this.email
    if (this.running?.email === email) return this.running.result

    const running = { email }
    running.result = this.ask(email).finally(() => {
      if (this.running === running) this.running = null
    })
    this.running = running
    return running.result
  }

  async ask(email) {
    const password = await this.usesPassword(email)
    if (password !== null && email === this.email) {
      this.answer = { email, password }
      this.showAnswer()
    }
    return password
  }

  async usesPassword(email) {
    try {
      const response = await fetch(this.checkUrlValue, {
        method: "POST",
        headers: {
          "Accept": "application/json",
          "Content-Type": "application/json",
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content
        },
        body: JSON.stringify({ email }),
        signal: AbortSignal.timeout(CHECK_TIMEOUT)
      })
      return response.ok ? (await response.json()).password_login_enabled === true : null
    } catch {
      return null
    }
  }

  showAnswer() {
    const password = this.answered && this.answer.password

    this.passwordOnlyTargets.forEach((element) => {
      element.hidden = !password
      if (element.matches("fieldset")) element.disabled = !password
    })
    this.linkOnlyTargets.forEach((element) => { element.hidden = password })
    if (!password) this.passwordTarget.value = ""
    this.submitButtonTarget.value = password ? "Sign in" : "Send magic link"
    // See the comment in _magic_link_form: a password post leaves Turbo.
    this.element.dataset.turbo = password ? "false" : "true"
  }

  // Tells a screen reader that the field opened, while the focus stays on the
  // address.
  announce() {
    const password = this.answered && this.answer.password
    this.statusTarget.textContent = password ? "This address signs in with a password. The password field is next." : ""
  }
}
