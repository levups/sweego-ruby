# frozen_string_literal: true

require "json"
require "net/http"
require "openssl"
require "zlib"

module Sweego
  class Client
    BASE_URL = "https://api.sweego.io"
    OPEN_TIMEOUT_SECONDS = 5
    # A send carries up to 20 MB of attachments.
    READ_TIMEOUT_SECONDS = 30
    WRITE_TIMEOUT_SECONDS = 60

    # Every transport failure: Net::*Timeout are Timeout::Errors, Errno::* SystemCallErrors, EOFError an IOError,
    # and the garbled answers Net::HTTP reads or inflates.
    NETWORK_ERRORS = [
      Timeout::Error,
      SystemCallError,
      IOError,
      SocketError,
      OpenSSL::SSL::SSLError,
      Net::HTTPBadResponse,
      Net::HTTPHeaderSyntaxError,
      Zlib::Error
    ].freeze

    def initialize(api_key: ENV.fetch("SWEEGO_API_KEY", nil), base_url: BASE_URL)
      raise ArgumentError, "Sweego needs an API key: pass api_key: or set SWEEGO_API_KEY" if api_key.to_s.empty?

      @api_key = api_key
      @base_uri = URI(base_url)
      raise ArgumentError, "base_url is an origin, scheme://host[:port], without a path" unless origin?(@base_uri)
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

    def origin?(uri)
      uri.host && uri.path.delete_suffix("/").empty?
    end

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
      raise error_class(status).new(status, response.body) unless response.is_a?(Net::HTTPSuccess)

      accepted_send(response.body)
    end

    def accepted_send(body)
      parsed = JSON.parse(body.to_s)
      raise TypeError, "not a JSON object" unless parsed.is_a?(Hash)

      parsed
    rescue JSON::ParserError, TypeError => exception
      raise UnreadableAnswerError, "Sweego accepted the send but its answer is unreadable (#{exception.message})"
    end

    def error_class(status)
      case status
      when 401 then AuthenticationError
      when 403 then ForbiddenError
      when 429 then RateLimitError
      when 408, 500.. then ServerError
      else InvalidRequestError
      end
    end
  end
end
