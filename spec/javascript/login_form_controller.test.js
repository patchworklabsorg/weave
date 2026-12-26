// Checks when the sign-in form opens the password field, and what it submits.
// Run with: bun test spec/javascript
import { afterEach, beforeEach, describe, expect, jest, test } from "bun:test"
import LoginFormController from "../../app/javascript/controllers/login_form_controller"

let checks

// Stimulus defines the target and value getters when it registers the
// controller. Here they are plain properties.
function form({ email = "", password = false } = {}) {
  const fieldset = { hidden: !password, disabled: !password, matches: () => true }
  const controller = Object.create(LoginFormController.prototype)
  Object.defineProperty(controller, "element", { value: { dataset: {}, requestSubmit: jest.fn() } })
  Object.assign(controller, {
    emailTarget: { value: email, validity: { valid: true } },
    passwordTarget: { value: "", focus: jest.fn() },
    passwordOnlyTargets: [fieldset],
    linkOnlyTargets: [{ hidden: password }],
    submitButtonTarget: { disabled: false, value: "" },
    checkUrlValue: "/auth/check_password_login",
    passwordValue: password,
  })
  controller.connect()
  return { controller, fieldset }
}

function answer(reply) {
  globalThis.fetch = async (_url, { body }) => {
    checks.push(JSON.parse(body).email)
    return reply(JSON.parse(body).email)
  }
}

async function settle() {
  for (let i = 0; i < 10; i++) await Promise.resolve()
}

async function type(controller, email) {
  controller.emailTarget.value = email
  controller.emailChanged()
  jest.advanceTimersByTime(500)
  await settle()
}

async function submit(controller) {
  const event = { preventDefault: jest.fn(), submitter: controller.submitButtonTarget }
  await controller.submit(event)
  return event
}

beforeEach(() => {
  jest.useFakeTimers()
  checks = []
  globalThis.document = { querySelector: () => ({ content: "token" }) }
  answer((email) => ({ ok: true, json: async () => ({ password_login_enabled: email === "admin@example.com" }) }))
})

afterEach(() => jest.useRealTimers())

describe("login form", () => {
  test("opens the password field for an address that uses a password", async () => {
    const { controller, fieldset } = form()

    await type(controller, "admin@example.com")

    expect(fieldset).toMatchObject({ hidden: false, disabled: false })
    expect(controller.submitButtonTarget.value).toBe("Sign in")
    expect(controller.element.dataset.turbo).toBe("false")
  })

  test("keeps the email-link form for every other address", async () => {
    const { controller, fieldset } = form()

    await type(controller, "ada@example.com")
    const event = await submit(controller)

    expect(fieldset).toMatchObject({ hidden: true, disabled: true })
    expect(controller.submitButtonTarget).toMatchObject({ disabled: false, value: "Send magic link" })
    expect(controller.element.dataset.turbo).toBe("true")
    expect(event.preventDefault).not.toHaveBeenCalled()
  })

  test("closes and clears the password field when the address changes, and opens it when it returns", async () => {
    const { controller, fieldset } = form()
    await type(controller, "admin@example.com")
    controller.passwordTarget.value = "secret"

    controller.emailTarget.value = "admin@example.co"
    controller.emailChanged()
    expect(fieldset.disabled).toBe(true)
    expect(controller.passwordTarget.value).toBe("")

    await type(controller, "Admin@example.com ")
    expect(fieldset.disabled).toBe(false)
    expect(checks).toEqual(["admin@example.com"])
  })

  test("checks the address first when a member submits early, then sends the form", async () => {
    const { controller } = form({ email: "ada@example.com" })

    const event = await submit(controller)

    expect(event.preventDefault).toHaveBeenCalled()
    expect(controller.element.requestSubmit).toHaveBeenCalledWith(controller.submitButtonTarget)
    expect((await submit(controller)).preventDefault).not.toHaveBeenCalled()
  })

  test("opens the password field when an admin submits early, and sends nothing", async () => {
    const { controller, fieldset } = form({ email: "admin@example.com" })

    await submit(controller)

    expect(fieldset.disabled).toBe(false)
    expect(controller.passwordTarget.focus).toHaveBeenCalled()
    expect(controller.submitButtonTarget.disabled).toBe(false)
    expect(controller.element.requestSubmit).not.toHaveBeenCalled()
  })

  test("falls back to the email link when the check fails or is over the limit", async () => {
    for (const reply of [() => { throw new Error("offline") }, () => ({ ok: false, json: async () => ({ error: "limit" }) })]) {
      answer(reply)
      const { controller, fieldset } = form({ email: "admin@example.com" })

      await submit(controller)

      expect(fieldset.disabled).toBe(true)
      expect(controller.element.requestSubmit).toHaveBeenCalled()
    }
  })

  test("sends an email link without the password when an admin asks for one", async () => {
    const { controller, fieldset } = form({ email: "admin@example.com", password: true })
    controller.passwordTarget.value = "secret"

    controller.sendLink()

    expect(fieldset.disabled).toBe(true)
    expect(controller.passwordTarget.value).toBe("")
    expect(controller.element.dataset.turbo).toBe("true")
    expect((await submit(controller)).preventDefault).not.toHaveBeenCalled()
  })
})
