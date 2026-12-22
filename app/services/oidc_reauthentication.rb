# frozen_string_literal: true

# OpenID Connect `prompt=login` and `max_age`: a client asks that the person
# signs in again, or signed in recently.
module OidcReauthentication
  # The authorize path without the parts that a fresh sign-in or step-up
  # answers. Without this, the request would ask for the same proof again when
  # the person comes back. The client checks `auth_time` in the id_token.
  def self.satisfied_path(path)
    uri = URI.parse(path)
    query = Rack::Utils.parse_nested_query(uri.query)
    return path unless query.key?("max_age") || query.key?("prompt")

    query.delete("max_age")
    prompts = query.delete("prompt").to_s.split - ["login"]
    query["prompt"] = prompts.join(" ") if prompts.any?
    uri.query = query.to_query.presence
    uri.to_s
  end
end
