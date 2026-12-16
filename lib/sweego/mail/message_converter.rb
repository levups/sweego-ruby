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
      UNPREFIXED_HEADER_BY_NAME = {
        "list-unsubscribe" => "List-Unsubscribe",
        "list-unsubscribe-post" => "List-Unsubscribe-Post"
      }.freeze
      # Sweego's SMTP relay acts on these; its API takes the matching option instead.
      OPTION_BY_SMTP_HEADER = {
        "x-swg-dry-run" => :dry_run,
        "x-swg-dis-t-o" => :track_opens,
        "x-campaign-id" => :campaign_id,
        "x-campaign-tags" => :campaign_tags,
        "x-campaign-type" => :campaign_type
      }.freeze
      CUSTOM_HEADERS_LIMIT = 5
      BODY_TYPES = ["text/plain", "text/html"].freeze

      def self.call(message)
        new(message).call
      end

      def initialize(message)
        @message = message
      end

      def call
        fields = sweego_fields
        raise_on_what_sweego_cannot_send(fields)

        payload = addresses.merge("subject" => @message.subject, "headers" => headers, "attachments" => attachments)
        payload.merge!(bodies) if blank_field?(fields["template-id"])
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

      def raise_on_what_sweego_cannot_send(fields)
        refuse "Sweego needs a To recipient" if contacts(:to).empty?
        refuse "Sweego takes one From address" if contacts(:from).size > 1
        refuse "Sweego takes one Reply-To address" if contacts(:reply_to).size > 1
        refuse "The SMTP envelope differs from To, Cc and Bcc, and Sweego sends to those" if redirected_envelope?
        refuse "Sweego cannot send #{unsendable_types.join(", ")} parts" if unsendable_types.any?
        refuse "Sweego takes one text part and one HTML part, this message has #{repeated_types.join(", ")}" if
          repeated_types.any?
        refuse "Set List-Unsubscribe as a header or as the list_unsubscribe option, not both" if
          !blank_field?(fields["list-unsub"]) && unprefixed_headers.key?("List-Unsubscribe")
        raise_on_smtp_headers
      end

      def refuse(reason)
        raise InvalidMessageError, reason
      end

      def unsendable_types
        body_types.uniq - BODY_TYPES
      end

      def repeated_types
        body_types.tally.select { |_type, count| count > 1 }.keys
      end

      def body_types
        @body_types ||= body_parts.map { |part| part.mime_type || "text/plain" }
      end

      # An interceptor may redirect mail through the envelope alone, which the SMTP delivery methods honour.
      def redirected_envelope?
        header_addresses = [:to, :cc, :bcc].flat_map { |field_name| contacts(field_name) }.map { |contact| contact["email"] }
        @message.smtp_envelope_to.to_set != header_addresses.to_set
      end

      def raise_on_smtp_headers
        options = @message.header.fields.filter_map { |field| OPTION_BY_SMTP_HEADER[field.name.downcase] }
        refuse "Sweego's API ignores its SMTP headers: set the #{options.join(", ")} options instead" if options.any?
      end

      def body_parts
        return [@message] unless @message.multipart?

        @message.all_parts.reject { |part| part.multipart? || part.attachment? }
      end

      def contacts(field_name)
        field = @message[field_name]
        return [] unless field
        # Mail keeps a header it cannot parse as plain text, without addresses.
        refuse "#{field.name} is not a list of addresses: #{field.value}" unless field.respond_to?(:addrs)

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

      # Header names are case-insensitive: X-Campaign-Id and x-campaign-id are the same header.
      def prefixed_headers
        fields = @message.header.fields.select { |field| field.name.match?(/\AX-/i) }
        fields_by_name = fields.group_by { |field| field.name.downcase }.values
        raise_on_too_many_headers(fields_by_name.size)
        raise_on_conflicting_headers(fields_by_name)
        fields_by_name.to_h { |same_name| [same_name.first.name.sub(/\AX-/i, ""), same_name.first.value] }
      end

      def raise_on_conflicting_headers(fields_by_name)
        conflicting = fields_by_name.select { |same_name| same_name.uniq(&:value).size > 1 }
        names = conflicting.map { |same_name| same_name.first.name }
        refuse "#{names.join(", ")} set twice with different values" if names.any?
      end

      def unprefixed_headers
        @unprefixed_headers ||= @message.header.fields
          .select { |field| UNPREFIXED_HEADER_BY_NAME.key?(field.name.downcase) }
          .to_h { |field| [UNPREFIXED_HEADER_BY_NAME[field.name.downcase], field.value] }
      end

      def raise_on_too_many_headers(prefixed_count)
        return if prefixed_count <= CUSTOM_HEADERS_LIMIT

        refuse "Sweego takes #{CUSTOM_HEADERS_LIMIT} X- headers at most, this message has #{prefixed_count}"
      end

      # The message's own parts: Mail's attachments list also opens attached emails and lists theirs.
      def attachments
        own_attachments = @message.all_parts.select(&:attachment?)
        own_attachments.map { |attachment| attachment_payload(attachment) }
      end

      def attachment_payload(attachment)
        payload = {"filename" => attachment.filename, "content" => [attachment.body.decoded].pack("m0")}
        return payload unless shown_in_html?(attachment)

        payload.merge("disposition" => "inline", "content_id" => attachment.cid)
      end

      # An attachment the HTML shows through cid: is inline, whatever its Content-Disposition says.
      def shown_in_html?(attachment)
        return true if attachment.inline?

        attachment.has_content_id? && html_body.to_s.include?("cid:#{attachment.cid}")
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
