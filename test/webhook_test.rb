# frozen_string_literal: true

require "test_helper"

class WebhookTest < Minitest::Test
  SECRET = Base64.strict_encode64("webhook secret")
  BODY = '{"event_type":"hard_bounce","swg_uid":"02-1","idempotency_key":"k-1","recipient":"bob@example.com",' \
    '"timestamp":"2026-03-20T14:29:12.299483+00:00"}'
  NOW = Time.utc(2026, 3, 20, 14, 30)

  def sign(id, timestamp, body, secret = SECRET)
    Base64.strict_encode64(OpenSSL::HMAC.digest("SHA256", Base64.decode64(secret), "#{id}.#{timestamp}.#{body}"))
  end

  def verify(signature: sign("msg_1", NOW.to_i, BODY), timestamp: NOW.to_i, secrets: [SECRET])
    Sweego::Webhook.verify!(id: "msg_1", timestamp: timestamp.to_s, signature:, body: BODY, secrets:, now: NOW)
  end

  def test_returns_the_event_of_a_signed_webhook
    event = verify

    assert_predicate event, :hard_bounce?
    assert_equal "02-1", event.swg_uid
    assert_equal "k-1", event.idempotency_key
    assert_equal "bob@example.com", event[:recipient]
    assert_equal Time.utc(2026, 3, 20, 14, 29, 12.299483r), event.occurred_at
  end

  def test_accepts_any_of_several_secrets
    other_secret = Base64.strict_encode64("other domain")

    assert verify(signature: sign("msg_1", NOW.to_i, BODY, other_secret), secrets: [SECRET, other_secret])
  end

  def test_refuses_a_wrong_signature
    assert_raises(Sweego::Webhook::InvalidSignatureError) { verify(signature: sign("msg_2", NOW.to_i, BODY)) }
    assert_raises(Sweego::Webhook::InvalidSignatureError) { verify(signature: nil) }
  end

  def test_refuses_to_verify_without_a_usable_secret
    [[], [""], [nil], ["not base64!"]].each do |secrets|
      assert_raises(ArgumentError) { verify(secrets:) }
    end
  end

  def test_refuses_a_stale_webhook
    stale = NOW.to_i - 301

    assert_raises(Sweego::Webhook::InvalidSignatureError) do
      verify(timestamp: stale, signature: sign("msg_1", stale, BODY))
    end
  end
end
