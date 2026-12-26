// Checks when the fallback sign-in form lets the member submit.
// Run with: bun test spec/javascript
import { describe, expect, jest, test } from "bun:test"
import LoginFormController from "../../app/javascript/controllers/login_form_controller"

// Stimulus defines the target getters when it registers the controller. Here
// they are plain properties.
function form() {
  const controller = Object.create(LoginFormController.prototype)
  return Object.assign(controller, {
    emailTarget: { value: "" },
    passwordTarget: { value: "", required: false },
    passwordContainerTarget: { hidden: true, style: {} },
    submitButtonTarget: { disabled: false, value: "" },
    loadingIndicatorTarget: { hidden: true },
    emailCheckTimeout: null,
  })
}

async function type(controller, email) {
  controller.emailTarget.value = email
  controller.emailChanged()
  jest.advanceTimersByTime(800)
  for (let i = 0; i < 10; i++) await Promise.resolve()
}

describe("login form", () => {
  test("enables submit again when the email returns to the address of the last check", async () => {
    jest.useFakeTimers()
    globalThis.document = { querySelector: () => ({ getAttribute: () => "token" }) }
    globalThis.fetch = async () => ({ json: async () => ({ password_login_enabled: false }) })
    const controller = form()

    await type(controller, "ada@example.com")
    expect(controller.submitButtonTarget.disabled).toBe(false)

    await type(controller, "ada@example.com ")
    expect(controller.submitButtonTarget.disabled).toBe(false)
    expect(controller.loadingIndicatorTarget.hidden).toBe(true)
    jest.useRealTimers()
  })
})
