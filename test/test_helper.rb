# frozen_string_literal: true

require "minitest/autorun"
require "webmock/minitest"
require "sweego"
require "sweego/mail"

class Minitest::Test
  SEND_URL = "https://api.sweego.io/send"

  def stub_send(status: 200, body: {transaction_id: "t-1", swg_uids: {"alice@example.com" => "02-1"}, credit_left: nil})
    stub_request(:post, SEND_URL).to_return(status:, body: JSON.generate(body), headers: {"Content-Type" => "application/json"})
  end

  def sent_payload
    payload = nil
    assert_requested(:post, SEND_URL) { |request| payload = JSON.parse(request.body) }
    payload
  end
end
