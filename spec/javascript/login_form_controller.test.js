// Checks when the sign-in form opens the password field, and what it submits.
// Run with: bun test spec/javascript
import { afterEach, beforeEach, describe, expect, jest, test } from "bun:test"
import LoginFormController from "../../app/javascript/controllers/login_form_controller"

let checks
let listeners

// Stimulus defines the target and value getters when it registers the
// controller. Here they are plain properties.
function form({ email = "", password = false } = {}) {
  const fieldset = { hidden: !password, disabled: !password, matches: (selector) => selector === "fieldset" }
  const linkButton = { hidden: !password, matches: () => false }
  const controller = Object.create(LoginFormController.prototype)
  Object.defineProperty(controller, "element", { value: { dataset: {}, requestSubmit: jest.fn() } })
  Object.assign(controller, {
    emailTarget: { value: email, validity: { valid: true } },
    passwordTarget: { value: "", focus: jest.fn() },
    passwordOnlyTargets: [linkButton, fieldset],
    linkOnlyTargets: [{ hidden: password }],
    statusTarget: { textContent: "" },
    submitButtonTarget: { disabled: false, value: "" },
    checkUrlValue: "/auth/check_password_login",
    passwordValue: password,
  })
  controller.connect()
  return { controller, fieldset, linkButton }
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

// Answers a check only when the test says so.
function heldAnswer() {
  let release
  const reply = new Promise((resolve) => { release = (password) => resolve({ ok: true, json: async () => ({ password_login_enabled: password }) }) })
  answer(() => reply)
  return (password) => release(password)
}

const LIMITED = () => ({ ok: false, status: 429, json: async () => ({ error: "limit" }) })
const PASSWORD = () => ({ ok: true, json: async () => ({ password_login_enabled: true }) })

async function submit(controller) {
  const event = { preventDefault: jest.fn(), submitter: controller.submitButtonTarget }
  await controller.submit(event)
  return event
}

beforeEach(() => {
  jest.useFakeTimers()
  checks = []
  listeners = {}
  globalThis.window = {
    addEventListener: (name, listener) => { listeners[name] = listener },
    removeEventListener: (name, listener) => { if (listeners[name] === listener) delete listeners[name] },
  }
  globalThis.document = { querySelector: () => ({ content: "token" }) }
  answer((email) => ({ ok: true, json: async () => ({ password_login_enabled: email === "admin@example.com" }) }))
})

afterEach(() => jest.useRealTimers())

describe("login form", () => {
  test("opens the password field for an address that uses a password", async () => {
    const { controller, fieldset, linkButton } = form()

    await type(controller, "admin@example.com")

    expect(fieldset).toMatchObject({ hidden: false, disabled: false })
    expect(linkButton.hidden).toBe(false)
    expect(linkButton).not.toHaveProperty("disabled")
    expect(controller.linkOnlyTargets[0].hidden).toBe(true)
    expect(controller.statusTarget.textContent).toContain("password")
    expect(controller.submitButtonTarget.value).toBe("Sign in")
    expect(controller.element.dataset.turbo).toBe("false")
  })

  test("keeps the email-link form for every other address", async () => {
    const { controller, fieldset, linkButton } = form()

    await type(controller, "ada@example.com")
    const event = await submit(controller)

    expect(fieldset).toMatchObject({ hidden: true, disabled: true })
    expect(linkButton.hidden).toBe(true)
    expect(controller.linkOnlyTargets[0].hidden).toBe(false)
    expect(controller.statusTarget.textContent).toBe("")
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

  test("sends one email link when the check fails, and keeps no answer", async () => {
    for (const reply of [() => { throw new Error("offline") }, LIMITED]) {
      checks = []
      answer(reply)
      const { controller, fieldset } = form({ email: "admin@example.com" })
      controller.element.requestSubmit.mockImplementation(() => controller.submit({ preventDefault: () => { throw new Error("held again") } }))

      await submit(controller)

      expect(fieldset.disabled).toBe(true)
      expect(controller.element.requestSubmit).toHaveBeenCalledTimes(1)
      expect(checks).toHaveLength(1)

      answer(PASSWORD)
      await submit(controller)
      expect(fieldset.disabled).toBe(false)
    }
  })

  test("asks again on submit after a failed check, and opens the password field", async () => {
    const { controller, fieldset } = form()
    answer(LIMITED)
    await type(controller, "admin@example.com")
    expect(fieldset.disabled).toBe(true)

    answer(PASSWORD)
    await submit(controller)

    expect(fieldset.disabled).toBe(false)
    expect(controller.element.requestSubmit).not.toHaveBeenCalled()
  })

  test("asks once more when the check that the submit waited for fails", async () => {
    const { controller, fieldset } = form({ email: "admin@example.com" })
    const replies = [LIMITED, PASSWORD]
    answer(() => replies.shift()())
    controller.emailChanged()
    jest.advanceTimersByTime(500)

    await submit(controller)

    expect(checks).toHaveLength(2)
    expect(fieldset.disabled).toBe(false)
  })

  test("keeps a good answer when a later check of the same address fails", async () => {
    const { controller, fieldset } = form()
    await type(controller, "admin@example.com")

    answer(LIMITED)
    await controller.check()

    expect(fieldset.disabled).toBe(false)
  })

  test("uses the check that already runs for the same address", async () => {
    const release = heldAnswer()
    const { controller, fieldset } = form({ email: "admin@example.com" })
    controller.emailChanged()
    jest.advanceTimersByTime(500)

    const submitted = submit(controller)
    release(true)
    await submitted

    expect(checks).toEqual(["admin@example.com"])
    expect(fieldset.disabled).toBe(false)
  })

  test("sends nothing when the address changes while a submit waits", async () => {
    const release = heldAnswer()
    const { controller, fieldset } = form({ email: "ada@example.com" })

    const submitted = submit(controller)
    expect(controller.submitButtonTarget.disabled).toBe(true)
    controller.emailTarget.value = "bob@example.com"
    controller.emailChanged()
    release(true)
    await submitted

    expect(controller.element.requestSubmit).not.toHaveBeenCalled()
    expect(controller.submitButtonTarget.disabled).toBe(false)
    expect(fieldset.disabled).toBe(true)
  })

  test("enables the submit button of a page that Turbo restores", () => {
    const { controller } = form()
    controller.submitButtonTarget.disabled = true

    controller.connect()

    expect(controller.submitButtonTarget.disabled).toBe(false)
  })

  test("sends a password once, and clears it when the page goes away", async () => {
    const { controller } = form({ email: "admin@example.com", password: true })
    controller.passwordTarget.value = "secret"

    const event = await submit(controller)
    expect(event.preventDefault).not.toHaveBeenCalled()
    expect(controller.submitButtonTarget.disabled).toBe(true)
    expect(controller.passwordTarget.value).toBe("secret")

    listeners.pagehide()
    expect(controller.submitButtonTarget.disabled).toBe(false)
    expect(controller.passwordTarget.value).toBe("")

    controller.disconnect()
    expect(listeners).toEqual({})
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
