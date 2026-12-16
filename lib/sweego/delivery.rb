# frozen_string_literal: true

module Sweego
  # What Sweego answers to a send: `transaction_id` identifies the call, each `swg_uid` one message, and
  # Sweego's webhooks carry both.
  Delivery = Data.define(:transaction_id, :swg_uids, :credit_left) do
    def self.from_response(body)
      new(
        transaction_id: body["transaction_id"],
        swg_uids: body["swg_uids"].is_a?(Hash) ? body["swg_uids"] : {},
        credit_left: body["credit_left"]
      )
    end
  end
end
