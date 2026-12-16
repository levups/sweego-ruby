# frozen_string_literal: true

require "json"
require "openssl"
require "time"

module Sweego
  # Sweego signs each webhook: https://learn.sweego.io/docs/webhooks/webhook_signature
  module Webhook
    ID_HEADER = "webhook-id"
    TIMESTAMP_HEADER = "webhook-timestamp"
    SIGNATURE_HEADER = "webhook-signature"
    # Sweego states no window: five minutes rejects a replayed request and tolerates clock drift.
    TIMESTAMP_TOLERANCE_SECONDS = 300
    # Sweego's secrets are 48 bytes; a short placeholder left from development could be guessed.
    MINIMUM_SECRET_BYTES = 32

    class InvalidSignatureError < Error; end

    class InvalidPayloadError < Error; end

    # `headers`: anything answering `[]` with the request's headers (Rails' `request.headers`, a Hash).
    # `secrets`: the secret of each webhook that may post here, base64 as Sweego gives it.
    def self.verify!(headers:, body:, secrets:, now: Time.now)
      keys = decode_secrets(secrets)
      raise InvalidSignatureError, "Sweego webhook too old or from the future" unless fresh?(headers[TIMESTAMP_HEADER], now)
      raise InvalidSignatureError, "Sweego webhook signature mismatch" unless signed?(headers, body, keys)

      Event.parse(body)
    end

    # The signature Sweego sends for this body: for an app's tests, which post signed webhooks.
    def self.signature(id:, timestamp:, body:, secret:)
      OpenSSL::HMAC.base64digest("SHA256", decode_secret(secret), "#{id}.#{timestamp}.#{body}")
    end

    # The three headers Sweego sends with this body, signed: for an app's tests, which post signed webhooks.
    def self.signed_headers(body:, secret:, id: "msg_test", timestamp: Time.now.to_i)
      {
        ID_HEADER => id,
        TIMESTAMP_HEADER => timestamp.to_s,
        SIGNATURE_HEADER => signature(id:, timestamp:, body:, secret:)
      }
    end

    def self.fresh?(timestamp, now)
      (now.to_i - timestamp.to_i).abs <= TIMESTAMP_TOLERANCE_SECONDS
    end

    # Every secret decoded first: a bad one later in the list must fail now, not on the first forged request.
    def self.decode_secrets(secrets)
      raise ArgumentError, "Sweego webhook secrets are missing" if Array(secrets).empty?

      Array(secrets).map { |secret| decode_secret(secret) }
    end

    def self.signed?(headers, body, keys)
      # Bytes: a UTF-8 header next to a BINARY body would not concatenate.
      signed_content = [headers[ID_HEADER], headers[TIMESTAMP_HEADER], body].map { |part| part.to_s.b }.join(".")
      keys.any? do |key|
        OpenSSL.secure_compare(OpenSSL::HMAC.base64digest("SHA256", key, signed_content), headers[SIGNATURE_HEADER].to_s)
      end
    end

    # An empty key would let anyone sign: a blank or malformed secret is a configuration error, raised loudly.
    def self.decode_secret(secret)
      key = base64_secret(secret)
      raise ArgumentError, "A Sweego webhook secret is shorter than Sweego's" if key.bytesize < MINIMUM_SECRET_BYTES

      key
    end

    def self.base64_secret(secret)
      secret.to_s.strip.unpack1("m0")
    rescue ArgumentError => exception
      raise ArgumentError, "Sweego webhook secrets are base64, as Sweego gives them: #{exception.message}"
    end

    private_class_method :fresh?, :decode_secrets, :signed?, :decode_secret, :base64_secret

    # One webhook: https://learn.sweego.io/docs/webhooks/payload
    Event = Data.define(:type, :swg_uid, :idempotency_key, :recipient, :occurred_at, :payload) do
      def self.parse(body)
        from_payload(JSON.parse(body))
      rescue JSON::ParserError, ArgumentError, TypeError => exception
        # json quotes raw body bytes as UTF-8 without checking them.
        raise InvalidPayloadError, "Not a Sweego event: #{exception.message.scrub}"
      end

      # The Hash JSON.parse gives (string keys): a job that received an event's `payload` rebuilds the event.
      def self.from_payload(payload)
        raise InvalidPayloadError, "A Sweego event is a JSON object with an event_type" unless event?(payload)

        new(
          type: payload["event_type"],
          swg_uid: payload["swg_uid"],
          idempotency_key: payload["idempotency_key"],
          # An inbound email names its addresses in to, a list of email and name pairs.
          recipient: payload["recipient"] || payload.dig("to", 0, "email"),
          occurred_at: parse_timestamp(payload["timestamp"]),
          payload:
        )
      rescue ArgumentError, TypeError => exception
        raise InvalidPayloadError, "Not a Sweego event: #{exception.message.scrub}"
      end

      def self.event?(payload)
        payload.is_a?(Hash) && payload.key?("event_type")
      end

      # Sweego's SMS events carry no offset ("2024-09-02T16:03:05"): Ruby would read them in the server's zone.
      def self.parse_timestamp(timestamp)
        return if timestamp.nil?

        time = Time.iso8601(timestamp)
        time if Date._iso8601(timestamp).key?(:offset)
      end
      private_class_method :event?, :parse_timestamp

      def [](key)
        payload[key.to_s]
      end

      def sent?
        type == "email_sent"
      end

      def delivered?
        type == "delivered"
      end

      def soft_bounce?
        type == "soft_bounce"
      end

      def hard_bounce?
        type == "hard_bounce"
      end

      def complaint?
        type == "complaint"
      end

      # The recipient unsubscribed through Sweego's List-Unsubscribe.
      def unsubscribed?
        type == "list_unsub"
      end

      # Someone, or a link scanner (`self["click"]["proxy"]`), clicked an unsubscribe link of the email.
      def unsubscribe_link_clicked?
        type == "email_clicked_unsub"
      end

      def opened?
        type == "email_opened"
      end

      def clicked?
        type == "email_clicked"
      end

      def inbound?
        type == "email_inbound"
      end
    end
  end
end
