# frozen_string_literal: true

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
        fields = sweego_fields
        payload = addresses.merge("subject" => @message.subject, "headers" => headers, "attachments" => attachments)
        payload.merge!(bodies) unless fields.key?("template-id")
        payload.merge!(fields)
        payload.reject { |_field, value| blank_field?(value) }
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
        prefixed_headers.merge(unprefixed_headers)
      end

      def prefixed_headers
        fields = @message.header.fields.select { |field| field.name.match?(/\AX-/i) }
        raise_on_too_many_headers(fields.size)
        fields.to_h { |field| [field.name.sub(/\AX-/i, ""), field.value] }
      end

      def unprefixed_headers
        fields = @message.header.fields.select { |field| UNPREFIXED_HEADERS.include?(field.name.downcase) }
        fields.to_h { |field| [field.name, field.value] }
      end

      def raise_on_too_many_headers(prefixed_count)
        return if prefixed_count <= CUSTOM_HEADERS_LIMIT

        limit = "Sweego takes #{CUSTOM_HEADERS_LIMIT} X- headers at most"
        raise InvalidMessageError, "#{limit}, this message has #{prefixed_count}"
      end

      def attachments
        @message.attachments.map { |attachment| attachment_payload(attachment) }
      end

      def attachment_payload(attachment)
        payload = {"filename" => attachment.filename, "content" => [attachment.body.decoded].pack("m0")}
        return payload unless attachment.inline?

        payload.merge("disposition" => "inline", "content_id" => attachment.cid)
      end

      def sweego_fields
        @message.sweego_options.to_h { |option, value| [FIELD_BY_OPTION.fetch(option), value] }
      end

      # false stays: `track_opens: false` turns tracking off.
      def blank_field?(value)
        value.nil? || (value.respond_to?(:empty?) && value.empty?)
      end
    end
  end
end
