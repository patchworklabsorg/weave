# frozen_string_literal: true

# Rack::Attack configuration for rate limiting and blocking malicious requests
# See https://github.com/rack/rack-attack for more information

class Rack::Attack
  ### Configure Cache ###

  # Throttle counters must be shared across all app processes/servers, otherwise
  # each worker keeps its own count and the effective limit is multiplied (and
  # counters reset on every deploy). Use the shared Redis cache store in
  # production/staging; fall back to an in-process MemoryStore in dev/test.
  Rack::Attack.cache.store =
    if (Rails.env.production? || Rails.env.staging?) && ENV["REDIS_CACHE_URL"].present?
      ActiveSupport::Cache::RedisCacheStore.new(
        url: ENV["REDIS_CACHE_URL"],
        ssl_params: { verify_mode: OpenSSL::SSL::VERIFY_PEER }
      )
    else
      ActiveSupport::Cache::MemoryStore.new
    end

  ### Helpers ###

  # The routes accept any format after the path (/login.json). A format that
  # Rails does not know still runs the action.
  FORMAT = /\.[^\/.]+\z/

  def self.login_post?(req) = req.post? && req.path.sub(FORMAT, "") == "/login"

  # The path with a token after it is another route.
  def self.magic_link_post?(req) = req.post? && req.path.sub(FORMAT, "") == "/auth/magic_link"

  # The parameters that the controller gets. Rack::Request reads them in
  # another way: it does not parse JSON, and it lets the body win over the
  # query string. Rails refuses a request that it cannot read.
  def self.sign_in_params(req)
    request = ActionDispatch::Request.new(req.env)
    request.request_parameters.merge(request.query_parameters)
  rescue ActionController::BadRequest, ActionDispatch::Http::Parameters::ParseError,
         ActionDispatch::Http::MimeNegotiation::InvalidType, Rack::BadRequest, EOFError
    {}
  end

  def self.login_fields(req)
    fields = sign_in_params(req)["user"]
    fields.is_a?(Hash) ? fields : {}
  end

  # AuthController#send_magic_link also reads an email outside of "user".
  def self.login_email(req)
    email = login_fields(req)["email"]
    email ||= sign_in_params(req)["email"] if magic_link_post?(req)
    email.to_s.strip.downcase.presence
  end

  def self.password_login?(req) = login_post?(req) && login_fields(req)["password"].present?

  # True for /signup and every /join/:slug page. The router also accepts a
  # format and extra slashes.
  def self.signup_post?(req) = req.post? && req.path.match?(/\A\/+(signup|join\/+[^\/]+)\/*(\.[^\/]+)?\z/)

  # The client that an IP limit counts: its address from ClientIp
  # (config/client_ip.rb), because behind Cloudflare req.ip is an edge that
  # many people share. One person can use every address of an IPv6 /64, so
  # that counts as one client.
  def self.client(req)
    address = IPAddr.new(req.env[ClientIp::ENV_KEY].to_s)
    (address.ipv6? ? address.mask(64) : address).to_s
  rescue IPAddr::Error
    req.ip
  end

  ### Throttle (Rate Limiting) Rules ###

  # Throttle login attempts by email address
  # Limit to 5 requests per 20 seconds per email
  throttle("logins/email", limit: 5, period: 20.seconds) do |req|
    # Return the email as the discriminator
    login_email(req) if login_post?(req)
  end

  # Throttle magic link requests by email
  # Limit to 3 magic link requests per 5 minutes per email. A password sign-in
  # sends no link, so it does not count here. It has its own limits below.
  throttle("magic_links/email", limit: 3, period: 5.minutes) do |req|
    login_email(req) if magic_link_post?(req) || (login_post?(req) && !password_login?(req))
  end

  # Throttle login attempts by IP address
  # Limit to 10 requests per minute per IP for any login endpoint
  throttle("logins/ip", limit: 10, period: 1.minute) do |req|
    client(req) if login_post?(req) || magic_link_post?(req)
  end

  # Password sign-in, on top of the limits above. A password attempt for a
  # user with an AD account is an LDAP bind against the domain controllers,
  # so these limits keep Weave from being a password-spraying tool against
  # AD. DirectoryPasswords also stops binding for a user after 5 failures in
  # 15 minutes, whatever the IP.
  throttle("password_logins/email", limit: 5, period: 15.minutes) do |req|
    login_email(req) if password_login?(req)
  end

  throttle("password_logins/ip", limit: 20, period: 15.minutes) do |req|
    client(req) if password_login?(req)
  end

  # The sign-in page asks if an address signs in with a password. The answer
  # is the same for a member and an unknown address, but it tells which
  # addresses are admins or linked to AD. Over the limit, the page sends an
  # email link.
  throttle("password_checks/ip", limit: 30, period: 5.minutes) do |req|
    client(req) if req.post? && req.path.sub(FORMAT, "") == "/auth/check_password_login"
  end

  # Password changes check the current password against AD too.
  throttle("password_changes/ip", limit: 10, period: 15.minutes) do |req|
    if req.path.start_with?("/password") && (req.patch? || req.post? || req.put?)
      client(req)
    end
  end

  # Passkey sign-in has no email to key on, so limit it by IP. The login page
  # asks for options once on load and again for the button, so this leaves
  # room for a few tries.
  throttle("passkeys/ip", limit: 20, period: 1.minute) do |req|
    if req.post? && (req.path.start_with?("/auth/passkey") || req.path.start_with?("/profile/passkeys"))
      client(req)
    end
  end

  # The second step of a sign-in, for each attempt. TwoFactor also counts the
  # wrong codes of each user, whatever the attempt and the IP.
  throttle("login_attempts/id", limit: 10, period: 1.minute) do |req|
    req.path[/\A\/login\/attempts\/([^\/.]+)/, 1] if req.post?
  end

  # A primary email change emails the account's address, so limit the requests.
  throttle("email_change/ip", limit: 3, period: 1.hour) do |req|
    client(req) if !req.get? && req.path.match?(/\A\/+profile\/+emails\/+[^\/]+\/+make_primary\/*(\.[^\/.]+)?\z/)
  end

  # The links of a primary email change. This also limits guessing.
  throttle("email_change_verify/ip", limit: 10, period: 5.minutes) do |req|
    client(req) if req.path.match?(/\A\/+email_change\//)
  end

  # Step-up codes and passkeys (docs/STEP_UP.md).
  throttle("step_up/ip", limit: 20, period: 1.minute) do |req|
    client(req) if req.post? && req.path.start_with?("/step_up")
  end

  throttle("signups/ip", limit: 5, period: 1.hour) do |req|
    client(req) if signup_post?(req)
  end

  # Throttle Slack invite and code-of-conduct requests by IP. Each one calls
  # Slack's admin API, which rate-limits the whole workspace.
  throttle("slack_onboarding/ip", limit: 5, period: 10.minutes) do |req|
    if req.path.start_with?("/slack") && req.post?
      client(req)
    end
  end

  # Throttle guardian consent requests by IP. Each one emails the address the
  # member typed.
  throttle("guardian_consent_request/ip", limit: 5, period: 10.minutes) do |req|
    if req.path.start_with?("/guardian-consent") && req.post?
      client(req)
    end
  end

  # Throttle changes to developer apps by IP. An invitation emails an address
  # the member typed, so it has a lower limit (DeveloperAppInvitations also
  # limits each member).
  throttle("developer/ip", limit: 40, period: 10.minutes) do |req|
    client(req) if req.path.start_with?("/developer") && !req.get? && !req.head?
  end

  throttle("developer_invitations/ip", limit: 20, period: 1.hour) do |req|
    client(req) if req.post? && req.path.match?(/\A\/+developer\/+apps\/+[^\/]+\/+collaborators/)
  end

  # Throttle the guardian consent page by IP. A wrong token answers 404, so
  # this also limits guessing.
  throttle("guardian_consent/ip", limit: 20, period: 10.minutes) do |req|
    if req.path.start_with?("/guardian/")
      client(req)
    end
  end

  # Throttle API requests
  # Limit to 300 requests per minute per IP for API endpoints. The apps in the
  # lab share one address, and together they passed 100 in a busy minute.
  throttle("api/ip", limit: 300, period: 1.minute) do |req|
    if req.path.start_with?("/api/")
      client(req)
    end
  end

  # A patch app reads one shipping address for each label it prints. A
  # lower limit than the rest of the API stops an app that reads them in bulk.
  # The router also serves the path with a trailing or doubled slash, so the
  # match allows them. Count by IP and by token: an app behind a shared IP and
  # a token used from many IPs both hit a limit.
  SHIPPING_ADDRESS_PATH = /\A\/+api\/+v1\/+directory\/+users\/+[^\/]+\/+shipping_address\/*(\.[^\/.]+)?\z/

  throttle("shipping_address/ip", limit: 30, period: 1.minute) do |req|
    client(req) if req.path.match?(SHIPPING_ADDRESS_PATH)
  end

  throttle("shipping_address/token", limit: 30, period: 1.minute) do |req|
    if req.path.match?(SHIPPING_ADDRESS_PATH) && (authorization = req.get_header("HTTP_AUTHORIZATION")).present?
      Digest::SHA256.hexdigest(authorization)
    end
  end

  # Throttle OAuth authorization requests
  # Limit to 60 requests per minute per IP. The apps in the lab share one
  # address, and each sign-in makes a few requests from it.
  throttle("oauth/ip", limit: 60, period: 1.minute) do |req|
    if req.path.start_with?("/oauth/")
      client(req)
    end
  end

  # The SAML endpoints are public, and each request to /saml/sso writes a row.
  throttle("saml/ip", limit: 20, period: 1.minute) do |req|
    client(req) if req.path.start_with?("/saml/")
  end

  ### Custom Response ###

  # A browser that posts a form gets a page. Its text also reads well without
  # the time to wait, which the responder puts in the place of "a few minutes".
  # Turbo gets the JSON, which it ignores: it answers this page with a reload,
  # because the page has no tracked assets, and the member loses the form.
  THROTTLED_PAGE = Rails.public_path.join("429.html").read.freeze

  # Programs call these, and some send text/html in their default Accept header.
  MACHINE_PATH = /\A\/(api|oauth\/(token|revoke|introspect|userinfo|discovery|\.well-known))(\/|\.|\z)/

  def self.wants_page?(req)
    accept = req.get_header("HTTP_ACCEPT").to_s
    accept.include?("text/html") && accept.exclude?("turbo-stream") && !req.path.match?(MACHINE_PATH)
  end

  # Customize the response for throttled requests
  self.throttled_responder = lambda do |request|
    match_data = request.env["rack.attack.match_data"]
    now = match_data[:epoch_time]

    headers = {
      "Content-Type"        => "application/json",
      "RateLimit-Limit"     => match_data[:limit].to_s,
      "RateLimit-Remaining" => "0",
      "RateLimit-Reset"     => (now + (match_data[:period] - (now % match_data[:period]))).to_s
    }

    if wants_page?(request)
      minutes = ((match_data[:period] - (now % match_data[:period])) / 60.0).ceil
      page = THROTTLED_PAGE.sub("a few minutes", minutes == 1 ? "1 minute" : "#{minutes} minutes")
      next [429, headers.merge("Content-Type" => "text/html; charset=utf-8"), [page]]
    end

    body = {
      error: "Rate limit exceeded. Please try again later.",
      retry_after: match_data[:period]
    }.to_json

    [429, headers, [body]]
  end

  ### Logging ###

  # Log blocked and throttled requests in production
  ActiveSupport::Notifications.subscribe("rack.attack") do |name, start, finish, request_id, payload|
    req = payload[:request]
    if [:throttle].include?(req.env["rack.attack.match_type"])
      Rails.logger.warn "Rack::Attack THROTTLED: #{req.env['rack.attack.matched']} - IP: #{req.env[ClientIp::ENV_KEY]} - Path: #{LinkTokenPath.redact(req.path)}"
    end
  end

end
