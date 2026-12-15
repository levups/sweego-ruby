# frozen_string_literal: true

require "json"
require "net/http"
require "openssl"

module Sweego
  class Client
    BASE_URL = "https://api.sweego.io"
    OPEN_TIMEOUT_SECONDS = 5
    # A send carries up to 20 MB of attachments.
    READ_TIMEOUT_SECONDS = 30
    WRITE_TIMEOUT_SECONDS = 60

    NETWORK_ERRORS = [
      Net::OpenTimeout,
      Net::ReadTimeout,
      Net::WriteTimeout,
      Errno::ECONNRESET,
      Errno::ECONNREFUSED,
      Errno::ETIMEDOUT,
      Errno::EHOSTUNREACH,
      Errno::ENETUNREACH,
      Errno::EPIPE,
      EOFError,
      SocketError,
      OpenSSL::SSL::SSLError
    ].freeze

    def initialize(api_key: ENV.fetch("SWEEGO_API_KEY", nil), base_url: BASE_URL)
      raise ArgumentError, "Sweego needs an API key: pass api_key: or set SWEEGO_API_KEY" if api_key.to_s.empty?

      @api_key = api_key
      @base_uri = URI(base_url)
    end

    # The body of POST /send: https://learn.sweego.io/docs/sending/how_to_send_email_by_api
    def send_email(payload)
      Delivery.from_response(post("/send", email_payload(payload)))
    end

    # The body of POST /send/bulk/email: 2 to 200 recipients, each with their own variables.
    def send_bulk_email(payload)
      Delivery.from_response(post("/send/bulk/email", email_payload(payload)))
    end

    private

    def email_payload(payload)
      {"channel" => "email", "provider" => "sweego"}.merge(payload.transform_keys(&:to_s))
    end

    def post(path, payload)
      request = Net::HTTP::Post.new(path, "Api-Key" => @api_key, "Content-Type" => "application/json")
      request.body = JSON.generate(payload)
      parse(perform(request))
    end

    def perform(request)
      Net::HTTP.start(@base_uri.host, @base_uri.port, **connection_options) { |http| http.request(request) }
    rescue *NETWORK_ERRORS => exception
      raise ConnectionError, "#{exception.class}: #{exception.message}"
    end

    def connection_options
      {
        use_ssl: @base_uri.scheme == "https",
        open_timeout: OPEN_TIMEOUT_SECONDS,
        read_timeout: READ_TIMEOUT_SECONDS,
        write_timeout: WRITE_TIMEOUT_SECONDS
      }
    end

    def parse(response)
      status = response.code.to_i
      raise error_class(status).new(status, response.body) unless (200..299).cover?(status)

      JSON.parse(response.body)
    end

    def error_class(status)
      case status
      when 401 then AuthenticationError
      when 403 then ForbiddenError
      when 429 then RateLimitError
      when 500.. then ServerError
      else InvalidRequestError
      end
    end
  end
end
