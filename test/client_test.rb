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

  def test_final_errors_are_the_ones_sending_again_cannot_help
    final_errors = [Sweego::InvalidRequestError.new(422, ""), Sweego::InvalidMessageError.new, Sweego::UnreadableAnswerError.new]
    other_errors = [Sweego::ServerError.new(500, ""), Sweego::AuthenticationError.new(401, ""), Sweego::ForbiddenError.new(403, "")]

    final_errors.each { |error| assert_kind_of Sweego::FinalError, error }
    other_errors.each { |error| refute_kind_of Sweego::FinalError, error }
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

  def test_refuses_a_base_url_that_is_not_a_url
    assert_raises(ArgumentError) { Sweego::Client.new(api_key: "key", base_url: "https://exa mple.com") }
  end

  def test_refuses_a_base_url_that_would_send_the_key_in_clear_text_or_drop_parts
    ["htps://api.sweego.io", "//api.sweego.io", "ftp://api.sweego.io", "https://user@api.sweego.io",
      "https://api.sweego.io?x=1", "mailto://api.sweego.io"].each do |base_url|
      assert_raises(ArgumentError, base_url) { Sweego::Client.new(api_key: "key", base_url:) }
    end
  end

  def test_refuses_a_payload_json_cannot_hold
    variables = {}
    variables["self"] = variables

    assert_raises(Sweego::InvalidMessageError) { client.send_email(variables:) }
  end

  def test_swg_uids_is_always_a_hash
    stub_send(body: {transaction_id: "t-1", swg_uids: nil})

    assert_equal({}, client.send_email(subject: "Hello").swg_uids)
  end

  def test_refuses_an_empty_host
    ["http://", "https://", "http://:4000"].each do |base_url|
      assert_raises(ArgumentError, base_url) { Sweego::Client.new(api_key: "key", base_url:) }
    end
  end

  def test_refuses_an_api_key_on_two_lines_without_quoting_it
    error = assert_raises(ArgumentError) { Sweego::Client.new(api_key: "secret-part\nsecond-part") }

    refute_includes error.message, "secret-part"
    assert_raises(ArgumentError) { Sweego::Client.new(api_key: 42) }
  end

  def test_an_unreadable_accepted_answer_has_a_valid_message
    stub_request(:post, SEND_URL).to_return(status: 200, body: (+"R\xE9ponse").force_encoding(Encoding::BINARY))

    error = assert_raises(Sweego::UnreadableAnswerError) { client.send_email(subject: "Hello") }
    assert_predicate error.message, :valid_encoding?
  end

  def test_reaches_an_ipv6_base_url
    stub = stub_request(:post, "http://[::1]:4000/send").to_return(body: '{"transaction_id":"t-3"}')

    Sweego::Client.new(api_key: "key", base_url: "http://[::1]:4000").send_email(subject: "Hello")

    assert_requested stub
  end

  def test_an_accented_error_body_reads_as_utf8
    stub_request(:post, SEND_URL).to_return(status: 422, body: (+"réservation").force_encoding(Encoding::BINARY))

    error = assert_raises(Sweego::InvalidRequestError) { client.send_email(subject: "Hello") }
    assert_equal "réservation", error.body
    assert_equal "Sweego answered 422: réservation", error.message
  end

  def test_refuses_text_that_is_not_utf8_before_sending
    latin1_subject = (+"R\xE9servation").force_encoding(Encoding::BINARY)

    assert_raises(Sweego::InvalidMessageError) { client.send_email(subject: latin1_subject) }
    assert_not_requested :post, SEND_URL
  end

  def test_a_proxy_refusal_is_a_connection_error
    stub_request(:post, SEND_URL).to_raise(Net::HTTPFatalError.new("502 Bad Gateway", nil))

    assert_raises(Sweego::ConnectionError) { client.send_email(subject: "Hello") }
  end

  def test_an_accepted_send_cut_short_is_not_retried
    server = TCPServer.new("127.0.0.1", 0)
    Thread.new do
      connection = server.accept
      connection.readpartial(65_536)
      connection.write("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n40\r\n{\"transaction_id\"")
      connection.close
    end
    WebMock.disable_net_connect!(allow_localhost: true)
    local_client = Sweego::Client.new(api_key: "key", base_url: "http://127.0.0.1:#{server.addr[1]}")

    assert_raises(Sweego::UnreadableAnswerError) { local_client.send_email(subject: "Hello") }
  ensure
    WebMock.disable_net_connect!
    server.close
  end

  def test_needs_an_api_key
    assert_raises(ArgumentError) { Sweego::Client.new(api_key: nil) }
  end
end
