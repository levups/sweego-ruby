# frozen_string_literal: true

module Sweego
  module Mail
    # `Mail.defaults { delivery_method Sweego::Mail::DeliveryMethod, api_key: "..." }`. With the mail gem's own
    # `return_response: true`, `message.deliver!` returns the Sweego::Delivery.
    class DeliveryMethod
      attr_accessor :settings

      # Symbol keys, as Mail reads return_response: settings from YAML or a HashWithIndifferentAccess work too.
      def initialize(settings = {})
        @settings = settings.to_h.transform_keys(&:to_sym)
      end

      def deliver!(message)
        message.ready_to_send!
        # A failed send must not leave the previous delivery behind.
        message.sweego_delivery = nil
        message.sweego_delivery = client.send_email(MessageConverter.call(message))
      end

      private

      def client
        Client.new(**settings.slice(:api_key, :base_url).compact)
      end
    end
  end
end
