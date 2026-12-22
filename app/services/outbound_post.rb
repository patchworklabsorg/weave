# frozen_string_literal: true

require "net/http"

# POSTs to a URL that an admin typed (outbound webhooks, session revokers).
#
# WebhookUrlGuard checks the address at each call. Redirects are not followed,
# so a receiver can't send Weave on to a private address. Time and the size of
# the answer are limited.
module OutboundPost
  # Raised inside the body read to stop it. Net::HTTP then closes the socket.
  class StopReading < StandardError; end

  OPEN_TIMEOUT = 5
  READ_TIMEOUT = 10
  # The whole answer, from the first byte to the last. read_timeout applies
  # to each read, so a receiver that sends a byte every few seconds would
  # hold the worker without it.
  TOTAL_TIMEOUT = 20
  BODY_LIMIT = 1000
  USER_AGENT = "Weave-Webhooks/1.0"

  class << self
    # Returns { status:, body: }, or { error: } when anything goes wrong,
    # so the caller can always store the result.
    def call(url, headers:, body:)
      uri, address = WebhookUrlGuard.check!(url)
      request = Net::HTTP::Post.new(uri.request_uri)
      # No compressed answer: Net::HTTP would inflate all of it in memory.
      request["Accept-Encoding"] = "identity"
      request["User-Agent"] = USER_AGENT
      headers.each { |name, value| request[name] = value }
      request.body = body

      read(connection(uri, address), request)
    rescue => e
      failure(e)
    end

    def failure(error) = { error: clean("#{error.class}: #{error.message}").truncate(500) }

    private

    # No proxy from the environment: the connection must go to the address
    # the guard checked, not to a new DNS answer. TLS still checks the
    # certificate against the host name.
    def connection(uri, address)
      http = Net::HTTP.new(uri.hostname, uri.port, nil)
      http.ipaddr = address
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = OPEN_TIMEOUT
      http.read_timeout = READ_TIMEOUT
      http.write_timeout = READ_TIMEOUT
      http
    end

    # Reads at most BODY_LIMIT bytes of the answer, within TOTAL_TIMEOUT.
    def read(http, request)
      status = nil
      body = +""
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + TOTAL_TIMEOUT
      begin
        http.request(request) do |result|
          status = result.code.to_i
          result.read_body do |chunk|
            body << chunk
            raise StopReading if body.bytesize >= BODY_LIMIT
            raise Timeout::Error, "the answer took more than #{TOTAL_TIMEOUT}s" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
          end
        end
      rescue StopReading
        # The status and the first part of the body are enough for the log.
      end
      { status: status, body: clean(body).truncate(BODY_LIMIT) }
    end

    # PostgreSQL jsonb takes neither invalid UTF-8 nor a NUL character.
    def clean(text) = text.to_s.dup.force_encoding(Encoding::UTF_8).scrub.delete("\u0000")

  end
end
