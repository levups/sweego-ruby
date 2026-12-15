# frozen_string_literal: true

module Sweego
  module Mail
    # `Mail.defaults { delivery_method Sweego::Mail::DeliveryMethod, api_key: "..." }`
    class DeliveryMethod
      attr_accessor :settings

      def initialize(settings = {})
        @settings = settings
      end

      def deliver!(message)
        message.ready_to_send!
        message.sweego_delivery = client.send_email(MessageConverter.call(message))
        settings[:return_response] ? message.sweego_delivery : self
      end

      private

      def client
        Client.new(**settings.slice(:api_key, :base_url))
      end
    end
  end
end
