# frozen_string_literal: true

require "base64"

module Sweego
  module Mail
    # Turns a Mail::Message into the body of POST /send.
    class MessageConverter
      FIELD_BY_OPTION = {
        campaign_id: "campaign-id",
        campaign_tags: "campaign-tags",
        campaign_type: "campaign-type",
        template_id: "template-id",
        variables: "variables",
        list_unsubscribe: "list-unsub",
        track_opens: "tracking_open",
        expires: "expires",
        dry_run: "dry-run"
      }.freeze

      # Sweego prefixes every header it is given with X-, and takes 5 at most besides these two.
      # https://learn.sweego.io/docs/emails/headers/custom_headers
      UNPREFIXED_HEADERS = ["list-unsubscribe", "list-unsubscribe-post"].freeze
      CUSTOM_HEADERS_LIMIT = 5

      def self.call(message)
        new(message).call
      end

      def initialize(message)
        @message = message
      end

      def call
        payload = addresses.merge("subject" => @message.subject, "headers" => headers, "attachments" => attachments)
        payload.merge!(bodies) unless options.key?("template-id")
        payload.merge!(options)
        payload.reject { |_field, value| value.nil? || value.respond_to?(:empty?) && value.empty? }
      end

      private

      def addresses
        {
          "from" => contacts(:from).first,
          "recipients" => contacts(:to),
          "cc" => contacts(:cc),
          "bcc" => contacts(:bcc),
          "reply-to" => contacts(:reply_to).first
        }
      end

      def contacts(field_name)
        field = @message[field_name]
        return [] unless field

        field.addrs.map { |address| contact(address) }
      end

      def contact(address)
        {"email" => address.address, "name" => address.display_name}.compact
      end

      def bodies
        {"message-html" => html_body, "message-txt" => text_body}
      end

      def html_body
        return @message.html_part&.decoded if @message.multipart?

        @message.decoded if @message.mime_type == "text/html"
      end

      def text_body
        return @message.text_part&.decoded if @message.multipart?

        @message.decoded unless @message.mime_type == "text/html"
      end

      def headers
        custom_headers = @message.header.fields.filter_map { |field| custom_header(field) }.to_h
        raise_on_too_many_headers(custom_headers)
        custom_headers
      end

      def custom_header(field)
        name = field.name
        return [name, field.value] if UNPREFIXED_HEADERS.include?(name.downcase)

        [name.delete_prefix("X-").delete_prefix("x-"), field.value] if name.match?(/\AX-/i)
      end

      def raise_on_too_many_headers(custom_headers)
        prefixed_count = custom_headers.keys.count { |name| !UNPREFIXED_HEADERS.include?(name.downcase) }
        return if prefixed_count <= CUSTOM_HEADERS_LIMIT

        raise InvalidMessageError, "Sweego takes #{CUSTOM_HEADERS_LIMIT} X- headers at most, this message has #{prefixed_count}"
      end

      def attachments
        @message.attachments.map { |attachment| attachment_payload(attachment) }
      end

      def attachment_payload(attachment)
        content = Base64.strict_encode64(attachment.body.decoded)
        return {"filename" => attachment.filename, "content" => content} unless attachment.inline?

        {"filename" => attachment.filename, "content" => content, "disposition" => "inline", "content_id" => attachment.cid}
      end

      def options
        @message.sweego_options.to_h do |option, value|
          field = FIELD_BY_OPTION.fetch(option.to_sym) do
            raise ArgumentError, "Unknown Sweego option #{option.inspect}, one of: #{FIELD_BY_OPTION.keys.join(", ")}"
          end
          [field, value]
        end
      end
    end
  end
end
