# frozen_string_literal: true

module Sweego
  # What Sweego answers to a send: `transaction_id` identifies the call, each `swg_uid` one message, and
  # Sweego's webhooks carry both.
  Delivery = Data.define(:transaction_id, :swg_uids, :credit_left) do
    def self.from_response(body)
      new(
        transaction_id: body["transaction_id"],
        # Sweego documents an object; anything else would break code that iterates it after the email went out.
        swg_uids: Hash.try_convert(body["swg_uids"]) || {},
        credit_left: body["credit_left"]
      )
    end
  end
end
