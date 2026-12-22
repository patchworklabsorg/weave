# frozen_string_literal: true

# Asks GitHub Education if a GitHub account belongs to a verified student.
#
#   GithubStudentStatus.fetch(access_token)  # => true, false or nil
#
# nil means that GitHub did not say: it refused the token, it was slow or it
# sent something else. GitHub does not document this endpoint and can refuse
# any client, so a caller must treat nil as "unknown", never as "not a student".
#
# The token is the one from the sign-in that links the account (see
# SocialProfilesController). It is used for this one request and not stored.
class GithubStudentStatus
  URL = "https://education.github.com/api/user"
  OPEN_TIMEOUT = 2
  TIMEOUT = 4

  def self.fetch(token)
    return if token.blank?

    response = Faraday.get(URL) do |request|
      request.options.open_timeout = OPEN_TIMEOUT
      request.options.timeout = TIMEOUT
      request.headers = { "Authorization" => "Bearer #{token}", "Accept" => "application/vnd.github.v3+json", "User-Agent" => "Weave" }
    end
    unless response.status == 200
      Rails.logger.warn("GitHub student status: HTTP #{response.status}")
      return
    end

    body = JSON.parse(response.body)
    student = body["student"] if body.is_a?(Hash)
    student if student.in?([true, false])
  # Every error, for example an odd charset in the answer: this check is extra,
  # so it must never stop the link.
  rescue => e
    Rails.logger.warn("GitHub student status: #{e.class}")
    nil
  end

end
