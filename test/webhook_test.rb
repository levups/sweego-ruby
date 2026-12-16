# frozen_string_literal: true

require "test_helper"

class WebhookTest < Minitest::Test
  SECRET = ["a webhook secret, as long as Sweego's own ones"].pack("m0")
  BODY = '{"event_type":"hard_bounce","swg_uid":"02-1","idempotency_key":"k-1","recipient":"bob@example.com",' \
    '"timestamp":"2026-03-20T14:29:12.299483+00:00"}'
  NOW = Time.utc(2026, 3, 20, 14, 30)

  # Written out once by hand, so that one test does not trust Sweego::Webhook.signature.
  def sign(id, timestamp, body, secret = SECRET)
    [OpenSSL::HMAC.digest("SHA256", secret.unpack1("m0"), "#{id}.#{timestamp}.#{body}")].pack("m0")
  end

  def verify(signature: sign("msg_1", NOW.to_i, BODY), timestamp: NOW.to_i, secrets: [SECRET], body: BODY)
    headers = {"webhook-id" => "msg_1", "webhook-timestamp" => timestamp.to_s, "webhook-signature" => signature}
    Sweego::Webhook.verify!(headers:, body:, secrets:, now: NOW)
  end

  def test_returns_the_event_of_a_signed_webhook
    event = verify

    assert_predicate event, :hard_bounce?
    assert_equal "02-1", event.swg_uid
    assert_equal "k-1", event.idempotency_key
    assert_equal "bob@example.com", event[:recipient]
    assert_equal Time.utc(2026, 3, 20, 14, 29, 12.299483r), event.occurred_at
  end

  def test_signature_matches_sweegos_scheme
    signature = Sweego::Webhook.signature(id: "msg_1", timestamp: NOW.to_i, body: BODY, secret: SECRET)

    assert_equal sign("msg_1", NOW.to_i, BODY), signature
  end

  def test_accepts_any_of_several_secrets
    other_secret = ["the secret of another domain's webhook, long enough"].pack("m0")

    assert verify(signature: sign("msg_1", NOW.to_i, BODY, other_secret), secrets: [SECRET, other_secret])
  end

  def test_refuses_a_wrong_signature
    assert_raises(Sweego::Webhook::InvalidSignatureError) { verify(signature: sign("msg_2", NOW.to_i, BODY)) }
    assert_raises(Sweego::Webhook::InvalidSignatureError) { verify(signature: nil) }
  end

  def test_refuses_to_verify_without_a_usable_secret
    short_secret = ["test"].pack("m0")
    [[], [""], [nil], ["not base64!"], [short_secret], [SECRET, nil]].each do |secrets|
      assert_raises(ArgumentError) { verify(secrets:) }
    end
  end

  def test_reads_a_secret_with_a_trailing_newline
    assert verify(secrets: ["#{SECRET}\n"])
  end

  def test_tells_a_list_unsubscription_from_a_click_on_an_unsubscribe_link
    unsubscribed = Sweego::Webhook::Event.parse('{"event_type":"list_unsub"}')
    clicked = Sweego::Webhook::Event.parse('{"event_type":"email_clicked_unsub"}')

    assert_predicate unsubscribed, :unsubscribed?
    refute_predicate clicked, :unsubscribed?
    assert_predicate clicked, :unsubscribe_link_clicked?
  end

  def test_refuses_a_stale_webhook
    stale = NOW.to_i - 301

    assert_raises(Sweego::Webhook::InvalidSignatureError) do
      verify(timestamp: stale, signature: sign("msg_1", stale, BODY))
    end
  end

  def test_a_bad_secret_fails_even_on_a_stale_webhook
    assert_raises(ArgumentError) { verify(timestamp: NOW.to_i - 3600, secrets: ["not base64!"]) }
  end

  def test_an_offsetless_timestamp_gives_no_time_rather_than_the_servers_zone
    event = Sweego::Webhook::Event.parse('{"event_type":"sms_sent","timestamp":"2024-09-02T16:03:05"}')

    assert_nil event.occurred_at
  end

  def test_an_accented_header_next_to_a_binary_body_is_a_signature_mismatch
    headers = {"webhook-id" => "é", "webhook-timestamp" => NOW.to_i.to_s, "webhook-signature" => "forged"}
    body = '{"event_type":"delivered","recipient":"zoé@example.com"}'.b

    assert_raises(Sweego::Webhook::InvalidSignatureError) do
      Sweego::Webhook.verify!(headers:, body:, secrets: [SECRET], now: NOW)
    end
  end

  def test_an_inbound_email_names_its_recipient_in_to
    event = Sweego::Webhook::Event.parse('{"event_type":"email_inbound","to":[{"email":"reply-42@example.com"}]}')

    assert_equal "reply-42@example.com", event.recipient
  end

  def test_signed_headers_pass_verification
    headers = Sweego::Webhook.signed_headers(body: BODY, secret: SECRET, timestamp: NOW.to_i)

    assert_predicate Sweego::Webhook.verify!(headers:, body: BODY, secrets: [SECRET], now: NOW), :hard_bounce?
    assert_equal "msg_test", headers["webhook-id"]
  end

  def test_rebuilds_an_event_from_its_payload
    event = verify

    assert_equal event, Sweego::Webhook::Event.from_payload(event.payload)
  end

  def test_refuses_a_body_that_is_not_text
    assert_raises(Sweego::Webhook::InvalidPayloadError) { Sweego::Webhook::Event.parse(nil) }
  end

  def test_refuses_a_payload_that_is_not_an_event
    [[], {}, {event_type: "delivered"}, nil, {"event_type" => "delivered", "timestamp" => "yesterday"}].each do |payload|
      assert_raises(Sweego::Webhook::InvalidPayloadError) { Sweego::Webhook::Event.from_payload(payload) }
    end
  end

  def test_refuses_a_signed_body_that_is_not_an_event
    ["[]", "{}", "not json", '{"event_type":"delivered","timestamp":"yesterday"}',
      '{"event_type":"delivered","timestamp":1734000000}'].each do |body|
      assert_raises(Sweego::Webhook::InvalidPayloadError) do
        verify(body:, signature: sign("msg_1", NOW.to_i, body))
      end
    end
  end
end
