# frozen_string_literal: true

require "test_helper"

class ClientTest < Minitest::Test
  def client
    Sweego::Client.new(api_key: "key")
  end

  def test_sends_the_payload_with_the_api_key_and_the_email_channel
    stub_send

    client.send_email(subject: "Hello", recipients: [{email: "alice@example.com"}])

    assert_requested(:post, SEND_URL, headers: {"Api-Key" => "key", "Content-Type" => "application/json"}) do |request|
      JSON.parse(request.body) == {
        "channel" => "email",
        "provider" => "sweego",
        "subject" => "Hello",
        "recipients" => [{"email" => "alice@example.com"}]
      }
    end
  end

  def test_returns_the_delivery
    stub_send

    delivery = client.send_email(subject: "Hello")

    assert_equal "t-1", delivery.transaction_id
    assert_equal({"alice@example.com" => "02-1"}, delivery.swg_uids)
  end

  def test_sends_bulk_email
    stub = stub_request(:post, "https://api.sweego.io/send/bulk/email").to_return(body: '{"transaction_id":"t-2"}')

    assert_equal "t-2", client.send_bulk_email(subject: "Hello").transaction_id
    assert_requested stub
  end

  def test_raises_the_error_matching_the_status
    {
      401 => Sweego::AuthenticationError,
      403 => Sweego::ForbiddenError,
      422 => Sweego::InvalidRequestError,
      413 => Sweego::InvalidRequestError,
      429 => Sweego::RateLimitError,
      500 => Sweego::ServerError
    }.each do |status, error_class|
      stub_send(status:, body: {detail: "nope"})

      error = assert_raises(error_class) { client.send_email(subject: "Hello") }
      assert_equal status, error.status
      assert_includes error.body, "nope"
    end
  end

  def test_transient_errors_are_the_ones_worth_retrying
    assert_kind_of Sweego::TransientError, Sweego::ServerError.new(500, "")
    assert_kind_of Sweego::TransientError, Sweego::RateLimitError.new(429, "")
    assert_kind_of Sweego::TransientError, Sweego::ConnectionError.new("timeout")
    refute_kind_of Sweego::TransientError, Sweego::InvalidRequestError.new(422, "")
  end

  def test_an_unreadable_answer_to_an_accepted_send_is_not_worth_retrying
    ["", "[]", "not json"].each do |body|
      stub_request(:post, SEND_URL).to_return(status: 200, body:)

      error = assert_raises(Sweego::UnreadableAnswerError) { client.send_email(subject: "Hello") }
      refute_kind_of Sweego::TransientError, error
    end
  end

  def test_wraps_a_garbled_answer_as_a_connection_error
    [Net::HTTPBadResponse, Zlib::DataError].each do |error_class|
      stub_request(:post, SEND_URL).to_raise(error_class)

      assert_raises(Sweego::ConnectionError) { client.send_email(subject: "Hello") }
    end
  end

  def test_a_request_timeout_is_worth_retrying
    stub_request(:post, SEND_URL).to_return(status: 408, body: "Request Timeout")

    assert_raises(Sweego::ServerError) { client.send_email(subject: "Hello") }
  end

  def test_wraps_network_errors
    stub_request(:post, SEND_URL).to_timeout

    assert_raises(Sweego::ConnectionError) { client.send_email(subject: "Hello") }
  end

  def test_refuses_a_base_url_with_a_path_it_would_drop
    assert_raises(ArgumentError) { Sweego::Client.new(api_key: "key", base_url: "https://mock.example.com/sweego") }
    assert Sweego::Client.new(api_key: "key", base_url: "http://localhost:4000/")
  end

  def test_needs_an_api_key
    assert_raises(ArgumentError) { Sweego::Client.new(api_key: nil) }
  end
end
