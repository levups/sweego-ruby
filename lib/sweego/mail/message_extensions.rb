# frozen_string_literal: true

module Sweego
  module Mail
    # `message.sweego_options = {campaign_tags: ["welcome"]}` before delivery; `message.sweego_delivery` after.
    module MessageExtensions
      NO_OPTIONS = {}.freeze

      attr_accessor :sweego_delivery

      # Frozen: options change only through the setter, which checks them.
      def sweego_options
        @sweego_options || NO_OPTIONS
      end

      # Checked here rather than at delivery: development and test rarely deliver through Sweego.
      def sweego_options=(options)
        options = options.to_h.transform_keys(&:to_sym)
        raise_on_unknown_options(options.keys)
        raise_on_unreadable_expiry(options[:expires]) if options.key?(:expires)

        @sweego_options = options.freeze
      end

      private

      def raise_on_unknown_options(names)
        unknown_options = names - MessageConverter::FIELD_BY_OPTION.keys
        return if unknown_options.empty?

        raise ArgumentError, "Unknown Sweego options #{unknown_options.inspect}, " \
          "known: #{MessageConverter::FIELD_BY_OPTION.keys.join(", ")}"
      end

      # JSON would send a Time or a Duration in a format Sweego does not read.
      def raise_on_unreadable_expiry(expires)
        return if expires.nil? || expires.is_a?(String)

        raise ArgumentError, "expires is a String Sweego reads, such as \"1 day\" or \"2026-08-20 16:31:00\", " \
          "not #{expires.class}"
      end
    end
  end
end
