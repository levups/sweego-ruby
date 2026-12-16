# frozen_string_literal: true

require "test_helper"

class DeliveryMethodTest < Minitest::Test
  def build_message
    message = Mail.new do
      from "alice@example.com"
      to "bob@example.com"
      subject "Hello"
      body "Hi Bob"
    end
    message.delivery_method(Sweego::Mail::DeliveryMethod, api_key: "key")
    message
  end

  def test_delivers_through_the_api_and_keeps_the_delivery_on_the_message
    stub_send
    message = build_message

    message.deliver

    assert_equal "Hi Bob", sent_payload["message-txt"]
    assert_equal "t-1", message.sweego_delivery.transaction_id
  end

  def test_a_nil_api_key_setting_falls_back_to_the_environment
    stub_send
    api_key_before = ENV.fetch("SWEEGO_API_KEY", nil)
    ENV["SWEEGO_API_KEY"] = "from-env"
    message = build_message
    message.delivery_method(Sweego::Mail::DeliveryMethod, api_key: nil)

    message.deliver

    assert_requested(:post, SEND_URL, headers: {"Api-Key" => "from-env"})
  ensure
    ENV["SWEEGO_API_KEY"] = api_key_before
  end

  def test_reads_settings_with_string_keys
    stub = stub_request(:post, "http://mock.sweego.invalid/send").to_return(body: '{"transaction_id":"t-9"}')
    message = build_message
    message.delivery_method(Sweego::Mail::DeliveryMethod, "api_key" => "key", "base_url" => "http://mock.sweego.invalid")

    message.deliver

    assert_requested stub
  end

  def test_reads_return_response_with_a_string_key
    stub_send
    message = build_message
    message.delivery_method(Sweego::Mail::DeliveryMethod, "api_key" => "key", "return_response" => true)

    assert_equal "t-1", message.deliver!.transaction_id
  end

  def test_a_failed_send_leaves_no_earlier_delivery_behind
    stub_send
    message = build_message
    message.deliver
    stub_request(:post, SEND_URL).to_return(status: 502)

    assert_raises(Sweego::ServerError) { message.deliver }
    assert_nil message.sweego_delivery
  end

  def test_returns_the_delivery_with_the_mail_gems_return_response
    stub_send
    message = build_message
    message.delivery_method(Sweego::Mail::DeliveryMethod, api_key: "key", return_response: true)

    assert_equal "t-1", message.deliver!.transaction_id
  end
end
