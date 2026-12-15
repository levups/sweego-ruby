# frozen_string_literal: true

require "base64"
require "json"
require "openssl"
require "time"

module Sweego
  # Sweego signs each webhook: https://learn.sweego.io/docs/webhooks/webhook_signature
  module Webhook
    # Sweego states no window: five minutes rejects a replayed request and tolerates clock drift.
    TIMESTAMP_TOLERANCE_SECONDS = 300

    class InvalidSignatureError < Error; end

    # The webhook-id, webhook-timestamp and webhook-signature headers, the raw body, and the secrets of the
    # webhooks that may have sent it (one per domain), as Sweego gives them: base64.
    def self.verify!(id:, timestamp:, signature:, body:, secrets:, now: Time.now)
      raise InvalidSignatureError, "Sweego webhook too old or from the future" unless fresh?(timestamp, now)
      raise InvalidSignatureError, "Sweego webhook signature mismatch" unless signed?(id, timestamp, signature, body, secrets)

      Event.parse(body)
    end

    def self.fresh?(timestamp, now)
      (now.to_i - timestamp.to_i).abs <= TIMESTAMP_TOLERANCE_SECONDS
    end

    def self.signed?(id, timestamp, signature, body, secrets)
      signed_content = "#{id}.#{timestamp}.#{body}"

      Array(secrets).any? do |secret|
        expected = Base64.strict_encode64(OpenSSL::HMAC.digest("SHA256", Base64.decode64(secret), signed_content))
        OpenSSL.secure_compare(expected, signature.to_s)
      end
    end

    private_class_method :fresh?, :signed?

    # One webhook: https://learn.sweego.io/docs/webhooks/payload
    Event = Data.define(:type, :swg_uid, :idempotency_key, :recipient, :occurred_at, :payload) do
      def self.parse(body)
        payload = JSON.parse(body)

        new(
          type: payload.fetch("event_type"),
          swg_uid: payload["swg_uid"],
          idempotency_key: payload["idempotency_key"],
          recipient: payload["recipient"],
          occurred_at: payload["timestamp"] && Time.iso8601(payload["timestamp"]),
          payload:
        )
      end

      def [](key)
        payload[key.to_s]
      end

      def sent? = type == "email_sent"
      def delivered? = type == "delivered"
      def soft_bounce? = type == "soft_bounce"
      def hard_bounce? = type == "hard_bounce"
      def complaint? = type == "complaint"
      def unsubscribed? = type == "list_unsub" || type == "email_clicked_unsub"
      def opened? = type == "email_opened"
      def clicked? = type == "email_clicked"
      def inbound? = type == "email_inbound"
    end
  end
end
