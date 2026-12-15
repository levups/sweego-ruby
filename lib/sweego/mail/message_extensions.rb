# frozen_string_literal: true

module Sweego
  module Mail
    # `message.sweego_options = {campaign_tags: ["welcome"]}` before delivery; `message.sweego_delivery` after.
    module MessageExtensions
      attr_accessor :sweego_delivery
      attr_writer :sweego_options

      def sweego_options
        @sweego_options ||= {}
      end
    end
  end
end
