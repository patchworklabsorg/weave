import { Controller } from "@hotwired/stimulus"

const CHECK_DELAY = 500
const CHECK_TIMEOUT = 3000

// Connects to data-controller="login-form"
//
// Opens the password field when the address signs in with a password (admins
// and users linked to Active Directory). Every other address, and every check
// that fails, keeps the email-link form. A submit waits for a check that is not
// complete, so a person who presses Enter early gets the right form.
export default class extends Controller {
  static targets = ["email", "password", "passwordOnly", "linkOnly", "submitButton"]
  static values = { checkUrl: String, password: Boolean }

  connect() {
    // The server opens the password field again after a refused password.
    this.answer = this.passwordValue ? { email: this.email, password: true } : null
    this.showAnswer()
  }

  disconnect() {
    clearTimeout(this.checkTimer)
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
    if (this.answered || this.email === "" || !this.emailTarget.validity.valid) return

    this.checkTimer = setTimeout(() => this.check(), CHECK_DELAY)
  }

  async submit(event) {
    if (this.answered) return

    event.preventDefault()
    const submitter = event.submitter
    clearTimeout(this.checkTimer)
    this.submitButtonTarget.disabled = true
    await this.check()
    this.submitButtonTarget.disabled = false

    if (this.answered && this.answer.password) {
      this.passwordTarget.focus()
    } else {
      this.element.requestSubmit(submitter)
    }
  }

  sendLink() {
    this.answer = { email: this.email, password: false }
    this.showAnswer()
    this.element.requestSubmit(this.submitButtonTarget)
  }

  async check() {
    const email = this.email
    const password = await this.usesPassword(email)
    // The person typed another address while this check ran.
    if (email !== this.email) return

    this.answer = { email, password }
    this.showAnswer()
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
      return response.ok && (await response.json()).password_login_enabled === true
    } catch {
      return false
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
}
