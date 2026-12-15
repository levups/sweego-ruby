# frozen_string_literal: true

module Sweego
  module Mail
    # `message.sweego_options = {campaign_tags: ["welcome"]}` before delivery; `message.sweego_delivery` after.
    module MessageExtensions
      attr_accessor :sweego_delivery

      def sweego_options
        @sweego_options || {}
      end

      # Checked here rather than at delivery: development and test rarely deliver through Sweego.
      def sweego_options=(options)
        unknown_options = options.keys.map(&:to_sym) - MessageConverter::FIELD_BY_OPTION.keys
        if unknown_options.any?
          raise ArgumentError, "Unknown Sweego options #{unknown_options.inspect}, " \
            "known: #{MessageConverter::FIELD_BY_OPTION.keys.join(", ")}"
        end

        @sweego_options = options.transform_keys(&:to_sym).freeze
      end
    end
  end
end
