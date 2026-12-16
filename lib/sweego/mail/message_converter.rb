# frozen_string_literal: true

require "cgi/escape"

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
      UNPREFIXED_HEADER_BY_DOWNCASED_NAME = {
        "list-unsubscribe" => "List-Unsubscribe",
        "list-unsubscribe-post" => "List-Unsubscribe-Post"
      }.freeze
      # Sweego's SMTP relay acts on these; its API takes the matching option instead.
      OPTION_BY_SMTP_HEADER = {
        "x-swg-dry-run" => :dry_run,
        "x-swg-dis-t-o" => :track_opens,
        "x-campaign-id" => :campaign_id,
        "x-campaign-tags" => :campaign_tags,
        "x-campaign-type" => :campaign_type,
        "expires" => :expires
      }.freeze
      CUSTOM_HEADERS_LIMIT = 5
      ADDRESS_HEADERS = ["from", "to", "cc", "bcc", "reply-to"].freeze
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
        @addresses ||= {
          "from" => contacts(:from).first,
          "recipients" => contacts(:to),
          "cc" => contacts(:cc),
          "bcc" => contacts(:bcc),
          "reply-to" => contacts(:reply_to).first
        }
      end

      def raise_on_what_sweego_cannot_send(fields)
        refuse "#{labels(unreadable_address_fields).join(", ")} not a list of addresses" if unreadable_address_fields.any?
        refuse "Sweego needs a To recipient" if contacts(:to).empty?
        refuse "Sweego takes one From address" if contacts(:from).size > 1
        refuse "Sweego takes one Reply-To address" if contacts(:reply_to).size > 1
        refuse "The SMTP envelope differs from To, Cc and Bcc, and Sweego sends to those" if redirected_envelope?
        refuse "Sweego cannot send #{unsendable_types.join(", ")} parts" if unsendable_types.any?
        refuse "Sweego takes one text part and one HTML part, this message has #{repeated_types.join(", ")}" if
          repeated_types.any?
        refuse "Set List-Unsubscribe as headers or as the list_unsubscribe option, not both" if
          !blank_field?(fields["list-unsub"]) && unprefixed_headers.any?
        refuse "Sweego's API ignores its SMTP headers: set the #{missing_options.join(", ")} options instead" if
          missing_options.any?
        refuse "X-List-Unsubscribe would reach Sweego as List-Unsubscribe: drop the X- prefix" if
          prefixed_unsubscribe_header?
        refuse "A subject, name, filename or header value holds a line break" if line_break_in_headers?
        refuse "sweego_options is set with message.sweego_options =, not as a header" if
          fields_by_name.key?("sweego-options")
      end

      # Header names are case-insensitive. Mail keeps every field set, so one name can hold several: assigning a bad
      # address over a good one, or an action's List-Unsubscribe over the mailer's default, adds a second field.
      def fields_by_name
        @fields_by_name ||= @message.header.fields.group_by { |field| field.name.downcase }
      end

      # Mail keeps a header it cannot parse as plain text, and records why.
      def unreadable_address_fields
        @unreadable_address_fields ||= fields_by_name.slice(*ADDRESS_HEADERS).values.flat_map do |fields|
          fields.select { |field| field.errors.any? }
        end
      end

      # A raw Latin-1 header stays BINARY: joined to a UTF-8 one, it would raise.
      def labels(fields)
        fields.map { |field| "#{field.name} (#{String.new(field.value.to_s, encoding: Encoding::UTF_8).scrub})" }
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
        @body_types ||= body_parts.map { |part| body_type(part) }
      end

      def body_type(part)
        part.mime_type || "text/plain"
      end

      # An interceptor may redirect mail through the envelope alone, which the SMTP delivery methods honour.
      def redirected_envelope?
        @message.smtp_envelope_to.to_set != @message.destinations.to_set
      end

      # An SMTP header next to its option is left out: sweego-rails' migration guide keeps both for a while.
      def missing_options
        given_options = @message.sweego_options.reject { |_option, value| blank_field?(value) }.keys
        OPTION_BY_SMTP_HEADER.slice(*fields_by_name.keys).values - given_options
      end

      def prefixed_unsubscribe_header?
        UNPREFIXED_HEADER_BY_DOWNCASED_NAME.keys.any? { |name| fields_by_name.key?("x-#{name}") }
      end

      # Mail's SMTP encoding would escape a CR or LF; the API takes the value as it is.
      def line_break_in_headers?
        display_names = addresses.values.flatten.filter_map { |contact| contact&.fetch("name", nil) }
        filenames = own_attachments.map(&:filename)
        [@message.subject, *headers.values, *display_names, *filenames].any? { |value| value.to_s.match?(/[\r\n]/) }
      end

      def body_parts
        return [@message] unless @message.multipart?

        @body_parts ||= @message.all_parts.reject { |part| part.multipart? || part.attachment? }
      end

      def contacts(field_name)
        @contacts_by_field ||= {}
        @contacts_by_field[field_name] ||= read_contacts(field_name)
      end

      def read_contacts(field_name)
        field = @message[field_name]
        return [] unless field

        field.addrs.map { |address| contact(address) }
      end

      def contact(address)
        # name reads the comment form, john@example.com (John), but strips the parentheses of "(Shop) Support (FR)".
        {"email" => address.address, "name" => address.display_name || address.name}.compact
      end

      def bodies
        {"message-html" => html_body, "message-txt" => text_body}
      end

      # From the parts as they are: Mail's html_part and text_part remember a part an interceptor since replaced.
      def html_body
        body_of_type("text/html")
      end

      def text_body
        body_of_type("text/plain")
      end

      def body_of_type(mime_type)
        body_parts.find { |part| body_type(part) == mime_type }&.decoded
      end

      def headers
        @headers ||= prefixed_headers.merge(unprefixed_headers)
      end

      def prefixed_headers
        custom_fields = fields_by_name.select { |name, _fields| custom_header?(name) }.values
        raise_on_too_many_headers(custom_fields.size)
        first_value_by_name(custom_fields).transform_keys { |name| name.sub(/\AX-/i, "") }
      end

      def custom_header?(name)
        name.start_with?("x-") && !OPTION_BY_SMTP_HEADER.key?(name)
      end

      # Sent under their own spelling, whatever the message's.
      def unprefixed_headers
        @unprefixed_headers ||= first_value_by_name(unprefixed_fields)
          .transform_keys { |name| UNPREFIXED_HEADER_BY_DOWNCASED_NAME[name.downcase] }
      end

      def unprefixed_fields
        fields_by_name.slice(*UNPREFIXED_HEADER_BY_DOWNCASED_NAME.keys).values
      end

      # A header set twice must agree, since Sweego takes one value per name. Decoded values: a header parsed from
      # text keeps its =?UTF-8?Q?...?= words, an assigned copy does not.
      def first_value_by_name(same_name_fields)
        conflicting = same_name_fields.select { |fields| fields.uniq(&:to_s).size > 1 }
        refuse "#{conflicting.map { |fields| fields.first.name }.join(", ")} set twice with different values" if
          conflicting.any?

        same_name_fields.to_h { |fields| [fields.first.name, fields.first.to_s] }
      end

      def raise_on_too_many_headers(prefixed_count)
        return if prefixed_count <= CUSTOM_HEADERS_LIMIT

        refuse "Sweego takes #{CUSTOM_HEADERS_LIMIT} X- headers at most, this message has #{prefixed_count}"
      end

      # The message's own parts: Mail's attachments list also opens attached emails and lists theirs.
      def attachments
        own_attachments.map { |attachment| attachment_payload(attachment) }
      end

      def own_attachments
        @own_attachments ||= @message.all_parts.select(&:attachment?)
      end

      def attachment_payload(attachment)
        payload = {"filename" => attachment.filename, "content" => [attachment.body.decoded].pack("m0")}
        return payload unless shown_in_html?(attachment)

        payload.merge("disposition" => "inline", "content_id" => attachment.cid)
      end

      # An attachment the HTML shows through cid: is inline, whatever its Content-Disposition says.
      def shown_in_html?(attachment)
        attachment.inline? || (attachment.has_content_id? && referenced_cids.include?(attachment.cid.downcase))
      end

      # URL schemes ignore case, and the whole id must match: cid:logo@x is not cid:logo@x.dark. A mail client reads
      # the attribute, so ERB's &#39; is an apostrophe.
      def referenced_cids
        @referenced_cids ||= html_body.to_s.scan(/cid:([^"'\s>]+)/i).to_set { |(cid)| CGI.unescapeHTML(cid).downcase }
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
