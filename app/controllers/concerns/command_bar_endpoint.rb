# frozen_string_literal: true

# What a controller must do to be read by another Patchwork app's command bar.
#
# The bar in Krater, Quilt, Stash or Selvage fetches this app's search with
# `credentials: "include"`. The apps are different origins on the same site, so
# the browser sends the session cookie and the person is simply themselves
# here. No key, no token, no service account: an answer can never be wider than
# what that person may see.
#
# Two rules, and both are easy to break by accident in Rails:
#
#   1. **Never redirect.** Cross-origin, a redirect is opaque: the bar cannot
#      read where it went, so it cannot tell "sign in" from "you may not" and
#      reports that Weave did not answer. Admin::BaseController refuses by
#      redirecting, which is right for a page and wrong here.
#   2. **The CORS headers must be on the refusal too.** They are set in a
#      prepended before_action, so a 401 raised by authentication still carries
#      them. Without that the 401 arrives unreadable and reads as "did not
#      answer".
module CommandBarEndpoint
  extend ActiveSupport::Concern

  included do
    # prepend_before_action, so the headers are set before authentication can
    # halt the chain.
    prepend_before_action :allow_command_bar_origin
    prepend_before_action :answer_command_bar_preflight, if: -> { request.options? }
    # Before either, because authentication reads the format to decide between a
    # redirect and a status code.
    prepend_before_action :answer_in_json

    # Pundit's redirect is for pages. Here a refusal is a status code.
    rescue_from Pundit::NotAuthorizedError, with: :command_bar_not_authorized
  end

  private

  # The route answers the bar and nothing else, so it answers JSON whatever was
  # asked for. `defaults: { format: :json }` is only the default: `/admin/search.html`
  # resolves as HTML, and authentication answers HTML with a redirect to the
  # sign-in page. Rule 1 holds for every format, not only the one the bar sends.
  def answer_in_json
    request.format = :json
  end

  def allow_command_bar_origin
    origin = request.headers["Origin"]
    # Vary on Origin whatever the answer, or a cache may serve one app's
    # headers to another.
    response.headers["Vary"] = [response.headers["Vary"], "Origin"].compact_blank.join(", ")
    # The rows name people: their full name, their email address and their
    # Weave ID. Rails answers `private`, which keeps them out of a shared cache
    # but still lets the browser write them to its own disk, where they outlive
    # the sign-out. Set here, so a refusal carries it too.
    response.headers["Cache-Control"] = "no-store"
    return unless CommandBar.allowed_origin?(origin)

    response.headers["Access-Control-Allow-Origin"] = origin
    response.headers["Access-Control-Allow-Credentials"] = "true"
  end

  # A GET with only Accept sends no preflight today. Answering one costs
  # nothing and means a later header does not break the bar silently.
  def answer_command_bar_preflight
    allow_command_bar_origin
    response.headers["Access-Control-Allow-Methods"] = "GET, OPTIONS"
    response.headers["Access-Control-Allow-Headers"] = "Accept"
    response.headers["Access-Control-Max-Age"] = "600"
    head :no_content
  end

  # Nobody is signed in. The bar turns this into "Sign in to Weave to search
  # it", which is safe to say: it is a fact about the browser, not about the
  # person or about any record.
  def command_bar_unauthenticated
    render json: { error: "not signed in" }, status: :unauthorized
  end

  # Signed in, but not allowed to search. An empty list, not an error.
  #
  # "You may not search Weave" is itself a fact about a person's standing, and
  # the bar would ask on every keystroke. An empty answer reads exactly like
  # "nothing matched", so neither the bar nor the person can tell the
  # difference, which is the point.
  def command_bar_not_authorized(_error = nil)
    render json: [], status: :ok
  end
end
