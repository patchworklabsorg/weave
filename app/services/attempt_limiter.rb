# frozen_string_literal: true

# Counts the attempts to prove something (a password, a sign-in code) for one
# user, across every app process.
#
# reserve goes before the check. The count goes up with an atomic increment,
# so N parallel requests get N different counts and at most max of them go
# through. A second key marks the window as active and moves forward with each
# attempt. When it has expired (window with no attempt), the count starts
# again, so the window slides. Only a success clears the count.
#
# The counts are in the Rack::Attack store, which every app process shares
# (Redis in production) and which is reset between specs. When the store does
# not answer, reserve refuses.
class AttemptLimiter
  def self.store = Rack::Attack.cache.store

  def initialize(name, user, max:, window:)
    @key = "#{Rack::Attack.cache.prefix}:#{name}:#{user.id}"
    @max = max
    @window = window
  end

  def reserve
    store.delete(@key) unless store.exist?(active_key)
    store.write(active_key, 1, expires_in: @window)
    count = store.increment(@key, 1, expires_in: 1.day)
    count.present? && count <= @max
  end

  def exhausted?
    store.exist?(active_key) && store.read(@key, raw: true).to_i >= @max
  end

  def clear
    store.delete(@key)
    store.delete(active_key)
  end

  private

  def store = self.class.store

  def active_key = "#{@key}:active"

end
