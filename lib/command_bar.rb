# frozen_string_literal: true

require "digest"
require "json"

# The Patchwork app registry, for the shared command bar (needle).
#
# It answers two questions, and the second is the one that matters for
# security:
#
#   1. which apps this app's bar may ask, and
#   2. which origins may read this app's search results, and which origins a
#      result row may point at.
#
# The file is vendored from patchworklabsorg/needle, next to the module and
# the stylesheet it belongs with, and bin/check-vendored-needle hashes all
# three. Do not edit it here: change it there and vendor again, so every app
# agrees. A copy anywhere else would be outside that hash check, and this file
# is the CORS allowlist.
#
# The environment is chosen on the server. The browser is given one list and
# never picks its own peers.
module CommandBar
  # Required from config/application.rb before Rails.root is set, so the
  # path is worked out from this file.
  PATH = File.expand_path("../vendor/needle/apps.json", __dir__)

  # Weave runs staging with RAILS_ENV=production and tells them apart with
  # Weave.staging?, so the registry environment follows that, not Rails.env.
  def self.environment(env = ENV)
    return "staging" if Weave.staging?(env)
    return "production" if Rails.env.production?

    "development"
  end

  def self.registry
    @registry ||= JSON.parse(File.read(PATH)).freeze
  end

  # The list this app embeds in the page, for the environment it is running in.
  def self.apps(environment = self.environment)
    registry.dig("environments", environment, "apps") || []
  end

  # Every origin in this environment, including Weave's own. This is the CORS
  # allowlist and the link allowlist. An origin that is not here cannot read a
  # person's search results and cannot be linked to from a result row.
  def self.origins(environment = self.environment)
    @origins ||= {}
    @origins[environment] ||= apps(environment).map { |app| app["origin"] }.compact.freeze
  end

  # This app's key in the registry. Everything else is a peer.
  KEY = "weave"

  # This app's origin for the environment it is running in. Taken from the
  # registry, not from Weave.url, which is the production URL even in
  # development and would leave localhost:3000 in the peer list.
  def self.own_origin(environment = self.environment)
    origin_for(KEY, environment)
  end

  # One app's origin in this environment, or nil when the registry has no such
  # app. Anything in Weave that links to another Patchwork app reads it from
  # here: a link built from a hardcoded host disagrees with this list in
  # development and staging, and the bar then drops that row without a word,
  # because the registry is the link allowlist as well.
  def self.origin_for(key, environment = self.environment)
    apps(environment).find { |app| app["key"] == key }&.fetch("origin", nil)
  end

  # The peers' origins: everyone but this app. What connect-src must allow.
  def self.peer_origins(environment = self.environment)
    origins(environment) - [own_origin(environment)]
  end

  # True when this origin may read a signed-in person's search results here.
  # Compared as an exact string, never by suffix: "patchworklabs.org.example.com"
  # ends with the right letters and is a different site.
  def self.allowed_origin?(origin)
    # Plain Ruby, not present?: this file is required from
    # config/application.rb, before ActiveSupport is loaded. lib/weave.rb,
    # required on the line above it, avoids ActiveSupport for the same reason.
    # rubocop:disable Rails/Present
    !origin.nil? && !origin.empty? && origins.include?(origin)
    # rubocop:enable Rails/Present
  end

  # What the page embeds. A key starting with "$" is a note to whoever reads
  # the registry, not a field: dropped here, because the browser has no use for
  # it and it is the only part of the file written in prose.
  #
  # Weave's own entry also loses its "search", and keeps everything else. The
  # bar asks this app through local-search and calls an entry a peer when its
  # origin is not window.location.origin, so an entry with a "search" becomes a
  # peer of Weave itself whenever the page is served anywhere other than the
  # registry's origin: 127.0.0.1 for localhost, a tunnel, a preview host. The
  # bar would then ask Weave over an origin that connect-src does not hold,
  # list Weave twice and say one of them did not answer. The strip is here and
  # never in apps.json: that "search" is how every other app's bar reaches this
  # one (needle docs/PROTOCOL.md, "The element").
  def self.to_json_for_page(environment = self.environment)
    trimmed = apps(environment).map do |app|
      row = app.reject { |key, _| key.start_with?("$") }
      app["key"] == KEY ? row.except("search") : row
    end
    { "apps" => trimmed }.to_json
  end

  # What the bar keeps the recent picks under: stable for this person in this
  # app, and nothing anywhere else. The picks carry each row's label and hint (a
  # group's name, and from a peer a member's email and public id), so the next
  # person to sign in at this browser must read none of them. A digest of the
  # p_id, which is unique to one account and never changes for it: equality is
  # all the bar compares, and the value sits in localStorage where the page's
  # own scripts can read it. Empty for nobody, and then nothing is kept.
  def self.person_key(p_id)
    return "" if p_id.nil? || p_id.to_s.empty?

    Digest::SHA256.hexdigest("needle:#{p_id}")[0, 16]
  end
end
