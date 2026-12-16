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
    # Net::ProtocolError a proxy refusing to connect, and the garbled answers Net::HTTP reads or inflates.
    NETWORK_ERRORS = [
      Timeout::Error,
      SystemCallError,
      IOError,
      SocketError,
      OpenSSL::SSL::SSLError,
      Net::HTTPBadResponse,
      Net::HTTPHeaderSyntaxError,
      Net::ProtocolError,
      Zlib::Error
    ].freeze

    def initialize(api_key: ENV.fetch("SWEEGO_API_KEY", nil), base_url: BASE_URL)
      raise ArgumentError, "Sweego needs an API key: pass api_key: or set SWEEGO_API_KEY" if api_key.to_s.empty?
      # Net::HTTP's own error would quote the whole key.
      raise ArgumentError, "The Sweego API key is a String on one line" unless api_key.is_a?(String) &&
        !api_key.match?(/[\r\n]/)

      @api_key = api_key
      @base_uri = origin(base_url)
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

    def origin(base_url)
      uri = URI(base_url)
      return uri if origin?(uri)

      raise ArgumentError, "base_url is an origin, http(s)://host[:port], and nothing more: #{base_url.inspect}"
    rescue URI::Error => exception
      raise ArgumentError, "base_url is not a URL: #{exception.message}"
    end

    # Net::HTTP reads http and https only: another scheme, a typo such as htps:, would go out as plain HTTP.
    def origin?(uri)
      uri.is_a?(URI::HTTP) && !uri.host.to_s.empty? && uri.path.delete_suffix("/").empty? &&
        [uri.userinfo, uri.query, uri.fragment].none?
    end

    def email_payload(payload)
      {"channel" => "email", "provider" => "sweego"}.merge(payload.transform_keys(&:to_s))
    end

    def post(path, payload)
      request = Net::HTTP::Post.new(path, "Api-Key" => @api_key, "Content-Type" => "application/json")
      request.body = json(payload)
      parse(perform(request))
    end

    def json(payload)
      JSON.generate(payload)
    rescue JSON::JSONError => exception
      raise InvalidMessageError, "The payload cannot be sent as JSON: #{exception.message}"
    end

    # hostname, not host: an IPv6 host keeps its brackets.
    def perform(request)
      Net::HTTP.start(@base_uri.hostname, @base_uri.port, **connection_options) do |http|
        http.request(request) { |response| read_body(response) }
      end
    rescue *NETWORK_ERRORS => exception
      raise ConnectionError, "#{exception.class}: #{exception.message}"
    end

    # After a 2xx the email is sent: a body cut short or garbled must not be retried.
    def read_body(response)
      response.read_body
    rescue *NETWORK_ERRORS => exception
      raise unless response.is_a?(Net::HTTPSuccess)

      raise UnreadableAnswerError, "Sweego accepted the send but its answer is unreadable (#{exception.class})"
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
      raise error_class(status).new(status, utf8(response.body)) unless response.is_a?(Net::HTTPSuccess)

      accepted_send(response.body)
    end

    # Net::HTTP reads bodies as BINARY: an accented error message would break the text it is put in.
    def utf8(body)
      String.new(body.to_s, encoding: Encoding::UTF_8).scrub
    end

    def accepted_send(body)
      parsed = JSON.parse(body.to_s)
      raise TypeError, "not a JSON object" unless parsed.is_a?(Hash)

      parsed
    rescue JSON::ParserError, TypeError => exception
      # json quotes raw body bytes as UTF-8 without checking them.
      raise UnreadableAnswerError, "Sweego accepted the send but its answer is unreadable (#{exception.message.scrub})"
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
