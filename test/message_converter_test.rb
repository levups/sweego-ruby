# frozen_string_literal: true

require "test_helper"

class MessageConverterTest < Minitest::Test
  def build_message(&block)
    message = Mail.new do
      from "Alice Martin <alice@example.com>"
      to ["bob@example.com", "Carol <carol@example.com>"]
      subject "Your order"
    end
    message.instance_eval(&block) if block
    message
  end

  def convert(message)
    Sweego::Mail::MessageConverter.call(message)
  end

  def test_converts_addresses
    message = build_message do
      cc "dan@example.com"
      bcc "erin@example.com"
      reply_to "Support <support@example.com>"
      body "Hello"
    end

    payload = convert(message)

    assert_equal({"email" => "alice@example.com", "name" => "Alice Martin"}, payload["from"])
    assert_equal [{"email" => "bob@example.com"}, {"email" => "carol@example.com", "name" => "Carol"}], payload["recipients"]
    assert_equal [{"email" => "dan@example.com"}], payload["cc"]
    assert_equal [{"email" => "erin@example.com"}], payload["bcc"]
    assert_equal({"email" => "support@example.com", "name" => "Support"}, payload["reply-to"])
    assert_equal "Your order", payload["subject"]
  end

  def test_keeps_accented_display_names_and_subjects
    message = build_message do
      from "Hélène Durand <helene@example.com>"
      subject "Votre commande expédiée"
      body "Bonjour"
    end

    payload = convert(message)

    assert_equal "Hélène Durand", payload.dig("from", "name")
    assert_equal "Votre commande expédiée", payload["subject"]
  end

  def test_sends_a_text_only_message_as_text
    payload = convert(build_message { body "Hello" })

    assert_equal "Hello", payload["message-txt"]
    refute payload.key?("message-html")
  end

  def test_sends_an_html_only_message_as_html
    payload = convert(build_message {
      content_type "text/html; charset=UTF-8"
      body "<p>Hello</p>"
    })

    assert_equal "<p>Hello</p>", payload["message-html"]
    refute payload.key?("message-txt")
  end

  def test_sends_both_parts_of_a_multipart_message
    message = build_message do
      text_part { body "Hello" }
      html_part {
        content_type "text/html; charset=UTF-8"
        body "<p>Héllo</p>"
      }
    end

    payload = convert(message)

    assert_equal "Hello", payload["message-txt"]
    assert_equal "<p>Héllo</p>", payload["message-html"]
  end

  def test_sends_attachments_in_base64_and_inline_ones_with_their_content_id
    message = build_message do
      html_part {
        content_type "text/html; charset=UTF-8"
        body "<p>Hello</p>"
      }
    end
    message.attachments["invoice.pdf"] = "%PDF-1.7"
    message.attachments.inline["logo.png"] = "PNG"

    invoice, logo = convert(message)["attachments"]

    assert_equal({"filename" => "invoice.pdf", "content" => ["%PDF-1.7"].pack("m0")}, invoice)
    assert_equal "inline", logo["disposition"]
    assert_equal message.attachments["logo.png"].cid, logo["content_id"]
  end

  def test_sends_x_headers_without_their_prefix_since_sweego_adds_it
    message = build_message do
      body "Hello"
      header["X-Order-Ref"] = "42"
      header["List-Unsubscribe"] = "<mailto:unsubscribe@example.com>"
    end

    headers = convert(message)["headers"]

    assert_equal({"Order-Ref" => "42", "List-Unsubscribe" => "<mailto:unsubscribe@example.com>"}, headers)
  end

  def test_refuses_more_x_headers_than_sweego_takes
    message = build_message { body "Hello" }
    6.times { |index| message.header["X-Ref-#{index}"] = index.to_s }

    assert_raises(Sweego::InvalidMessageError) { convert(message) }
  end

  def test_maps_options_to_sweego_fields
    message = build_message { body "Hello" }
    message.sweego_options = {campaign_tags: ["welcome"], campaign_type: "transac", track_opens: false, dry_run: true}

    payload = convert(message)

    assert_equal ["welcome"], payload["campaign-tags"]
    assert_equal "transac", payload["campaign-type"]
    assert_equal false, payload["tracking_open"]
    assert_equal true, payload["dry-run"]
  end

  def test_a_template_replaces_the_bodies
    message = build_message { body "ignored" }
    message.sweego_options = {template_id: "tpl-1", variables: {first_name: "Bob"}}

    payload = convert(message)

    assert_equal "tpl-1", payload["template-id"]
    assert_equal({first_name: "Bob"}, payload["variables"])
    refute payload.key?("message-txt")
  end

  def test_refuses_an_unknown_option_when_it_is_set
    message = build_message { body "Hello" }

    assert_raises(ArgumentError) { message.sweego_options = {tag: "welcome"} }
  end

  def test_a_blank_template_id_keeps_the_bodies
    message = build_message { body "Hello" }
    message.sweego_options = {template_id: nil}

    assert_equal "Hello", convert(message)["message-txt"]
  end

  def test_options_change_only_through_the_setter
    message = build_message { body "Hello" }

    assert_raises(FrozenError) { message.sweego_options[:dry_run] = true }
    message.sweego_options = {campaign_id: "spring"}
    assert_raises(FrozenError) { message.sweego_options[:dry_run] = true }
  end

  def test_the_same_x_header_twice_counts_once_and_must_agree
    message = build_message { body "Hello" }
    2.times { message.header["X-App"] = "shop" }
    assert_equal({"App" => "shop"}, convert(message)["headers"])

    message.header["X-App"] = "erp"
    assert_raises(Sweego::InvalidMessageError) { convert(message) }
  end

  def test_refuses_what_sweego_cannot_send
    {
      "no To" => build_message {
        self[:to] = nil
        bcc "erin@example.com"
        body "Hi"
      },
      "two From" => build_message {
        from ["a@example.com", "b@example.com"]
        body "Hi"
      },
      "two Reply-To" => build_message {
        reply_to ["a@example.com", "b@example.com"]
        body "Hi"
      },
      "a calendar part" => build_message do
        text_part { body "Hi" }
        part(content_type: "text/calendar; method=REQUEST", body: "BEGIN:VCALENDAR")
      end,
      "a calendar body" => build_message {
        content_type "text/calendar"
        body "BEGIN:VCALENDAR"
      }
    }.each do |case_name, message|
      assert_raises(Sweego::InvalidMessageError, case_name) { convert(message) }
    end
  end

  def test_refuses_list_unsubscribe_as_both_header_and_option
    message = build_message { body "Hi" }
    message.header["List-Unsubscribe"] = "<mailto:unsubscribe@example.com>"
    message.sweego_options = {list_unsubscribe: {method: "one-click", value: "<https://example.com/u>"}}

    assert_raises(Sweego::InvalidMessageError) { convert(message) }
  end

  def test_header_names_are_case_insensitive
    message = build_message { body "Hi" }
    message.header["X-Order-Ref"] = "a"
    message.header["x-order-ref"] = "b"
    assert_raises(Sweego::InvalidMessageError) { convert(message) }

    message = build_message { body "Hi" }
    message.header["list-unsubscribe"] = "<mailto:unsubscribe@example.com>"
    message.sweego_options = {list_unsubscribe: {method: "one-click", value: "<https://example.com/u>"}}
    assert_raises(Sweego::InvalidMessageError) { convert(message) }
  end

  def test_refuses_an_address_mail_cannot_read
    message = build_message { body "Hi" }
    message[:reply_to] = "Bob <bob@example.com"

    error = assert_raises(Sweego::InvalidMessageError) { convert(message) }
    assert_includes error.message, "Reply-To"
  end

  def test_refuses_an_envelope_redirected_away_from_the_headers
    message = build_message { body "Hi" }
    message.smtp_envelope_to = "qa@example.com"

    assert_raises(Sweego::InvalidMessageError) { convert(message) }
  end

  def test_refuses_a_second_text_part_it_would_drop
    message = build_message { body "Hi" }
    message.add_part(Mail::Part.new(body: "Text before the image."))
    message.add_part(Mail::Part.new(body: "Text after the image."))

    assert_raises(Sweego::InvalidMessageError) { convert(message) }
  end

  def test_refuses_sweegos_smtp_headers_naming_the_option_to_use
    message = build_message { body "Hi" }
    message.header["X-Swg-Dry-Run"] = "yes"

    error = assert_raises(Sweego::InvalidMessageError) { convert(message) }
    assert_includes error.message, "dry_run"
  end

  def test_sends_list_unsubscribe_under_its_own_spelling
    message = build_message { body "Hi" }
    message[:list_unsubscribe] = "<mailto:unsubscribe@example.com>"
    message.sweego_options = {list_unsubscribe: nil}

    assert_equal({"List-Unsubscribe" => "<mailto:unsubscribe@example.com>"}, convert(message)["headers"])
  end

  def test_an_attachment_the_html_shows_is_inline
    message = build_message { body "Hi" }
    message.attachments["logo.png"] = "PNG"
    html = %(<img src="#{message.attachments["logo.png"].url}">)
    message.html_part = Mail::Part.new(content_type: "text/html; charset=UTF-8", body: html)

    logo = convert(message)["attachments"].first

    assert_equal "inline", logo["disposition"]
    assert_equal message.attachments["logo.png"].cid, logo["content_id"]
  end

  def test_an_attached_email_travels_whole
    forwarded = Mail.new { body "See the invoice" }
    forwarded.attachments["invoice.pdf"] = "%PDF-1.7"
    message = build_message { text_part { body "Forwarded" } }
    message.attachments["forwarded.eml"] = forwarded.encoded

    assert_equal ["forwarded.eml"], convert(message)["attachments"].map { |attachment| attachment["filename"] }
  end

  def test_takes_options_with_string_keys
    message = build_message { body "Hi" }
    # Stands in for a HashWithIndifferentAccess, whose transform_keys keeps String keys: only to_h gives a Hash.
    indifferent_options = Struct.new(:to_h).new({"campaign_id" => "spring"})
    message.sweego_options = indifferent_options

    assert_equal "spring", convert(message)["campaign-id"]
    message.sweego_options = nil
    refute convert(message).key?("campaign-id")
  end

  def test_refuses_unreadable_addresses_whatever_their_encoding
    message = build_message { body "Hi" }
    message.to = "QA Team <qa@example.com"
    error = assert_raises(Sweego::InvalidMessageError) { convert(message) }
    assert_includes error.message, "QA Team"

    message = build_message { body "Hi" }
    message.header["Reply-To"] = (+"Ren\xE9 <rene@example.com").force_encoding(Encoding::BINARY)
    message.header["Cc"] = "Zoé <zoe@example.com"
    assert_raises(Sweego::InvalidMessageError) { convert(message) }
  end

  def test_leaves_out_an_smtp_header_whose_option_is_set
    message = build_message { body "Hi" }
    message.header["X-Campaign-Id"] = "spring"
    message.sweego_options = {campaign_id: "spring"}

    payload = convert(message)

    assert_equal "spring", payload["campaign-id"]
    refute payload.key?("headers")
  end

  def test_refuses_a_prefixed_list_unsubscribe
    message = build_message { body "Hi" }
    message.header["X-List-Unsubscribe"] = "<mailto:unsubscribe@example.com>"

    assert_raises(Sweego::InvalidMessageError) { convert(message) }
  end

  def test_refuses_two_different_list_unsubscribe_headers
    message = build_message { body "Hi" }
    message.header["List-Unsubscribe"] = "<mailto:newsletter@example.com>"
    message.header["List-Unsubscribe"] = "<https://example.com/unsubscribe/42>"

    assert_raises(Sweego::InvalidMessageError) { convert(message) }
  end

  def test_refuses_a_line_break_in_the_subject_or_a_header
    with_subject = build_message { body "Hi" }
    with_subject.subject = "Hello\r\nBcc: evil@example.com"
    with_header = build_message { body "Hi" }
    with_header.header["X-Order-Ref"] = "42\nBcc: evil@example.com"

    [with_subject, with_header].each do |message|
      assert_raises(Sweego::InvalidMessageError) { convert(message) }
    end
  end

  def test_keeps_a_name_written_as_a_comment
    message = build_message do
      from "john@example.com (John Doe)"
      body "Hi"
    end

    assert_equal "John Doe", convert(message).dig("from", "name")
  end

  def test_an_html_reference_matches_the_whole_content_id_in_any_case
    message = build_message { body "Hi" }
    message.attachments["light.png"] = {content: "PNG", content_id: "<logo@x>"}
    message.attachments["dark.png"] = {content: "PNG", content_id: "<logo@x.dark>"}
    message.html_part = Mail::Part.new(content_type: "text/html; charset=UTF-8", body: %(<img src="CID:logo@x.dark">))

    light, dark = convert(message)["attachments"]

    refute light.key?("content_id")
    assert_equal "logo@x.dark", dark["content_id"]
  end

  def test_an_image_whose_content_id_holds_parentheses_or_an_escaped_apostrophe_is_inline
    message = build_message { body "Hi" }
    message.attachments["a.png"] = {content: "PNG", content_id: "<logo(1)@example.com>"}
    message.attachments["b.png"] = {content: "PNG", content_id: "<l'atelier@example.com>"}
    html = %(<img src="cid:logo(1)@example.com"><img src="cid:l&#39;atelier@example.com">)
    message.html_part = Mail::Part.new(content_type: "text/html; charset=UTF-8", body: html)

    assert(convert(message)["attachments"].all? { |attachment| attachment["disposition"] == "inline" })
  end

  def test_refuses_a_line_break_in_a_name_or_a_filename
    with_name = build_message { body "Hi" }
    with_name.to = "=?UTF-8?B?#{["Alice\r\nBcc: victim@example.net"].pack("m0")}?= <alice@example.com>"
    with_filename = Mail.new(<<~EML.gsub("\n", "\r\n"))
      From: a@example.com
      To: b@example.com
      Content-Type: multipart/mixed; boundary=XX

      --XX
      Content-Type: text/plain

      Hi
      --XX
      Content-Type: application/pdf
      Content-Disposition: attachment; filename*=utf-8''a%0D%0AX-Evil%3A%201.pdf

      %PDF
      --XX--
    EML

    [with_name, with_filename].each do |message|
      assert_raises(Sweego::InvalidMessageError) { convert(message) }
    end
  end

  def test_a_blank_option_does_not_stand_for_its_smtp_header
    message = build_message { body "Hi" }
    message.header["X-Swg-Dry-Run"] = "1"
    message.sweego_options = {dry_run: nil}

    assert_raises(Sweego::InvalidMessageError) { convert(message) }
  end

  def test_refuses_sweego_options_given_as_a_header
    message = Mail.new(from: "a@example.com", to: "b@example.com", body: "Hi", sweego_options: {dry_run: true})

    assert_raises(Sweego::InvalidMessageError) { convert(message) }
  end

  def test_refuses_an_expires_header_without_the_option
    message = build_message { body "Hi" }
    message.header["Expires"] = "Thu, 6 Jun 2024 07:42:00 +0200"

    assert_raises(Sweego::InvalidMessageError) { convert(message) }
  end

  def test_refuses_list_unsubscribe_post_next_to_the_option
    message = build_message { body "Hi" }
    message.header["List-Unsubscribe-Post"] = "List-Unsubscribe=One-Click"
    message.sweego_options = {list_unsubscribe: {method: "one-click", value: "<https://example.com/u>"}}

    assert_raises(Sweego::InvalidMessageError) { convert(message) }
  end

  def test_keeps_parentheses_around_a_display_name
    message = build_message do
      from %("(Shop) Support (FR)" <shop@example.com>)
      body "Hi"
    end

    assert_equal "(Shop) Support (FR)", convert(message).dig("from", "name")
  end

  def test_sends_the_html_part_the_message_has_now
    message = build_message do
      text_part { body "Hi" }
      html_part {
        content_type "text/html; charset=UTF-8"
        body "<p>Before</p>"
      }
    end
    message.parts[1] = Mail::Part.new(content_type: "text/html; charset=UTF-8", body: "<p>After</p>")

    assert_equal "<p>After</p>", convert(message)["message-html"]
  end

  def test_an_encoded_copy_of_a_header_agrees_with_its_assigned_copy
    message = Mail.new("From: a@example.com\r\nTo: b@example.com\r\nX-Note: =?UTF-8?Q?Zo=C3=A9?=\r\n\r\nHi")
    message.header["X-Note"] = "Zoé"

    assert_equal({"Note" => "Zoé"}, convert(message)["headers"])
  end

  def test_expires_is_a_string_sweego_reads
    message = build_message { body "Hi" }

    assert_raises(ArgumentError) { message.sweego_options = {expires: Time.now} }
    assert_raises(ArgumentError) { message.sweego_options = {"expires" => 86_400} }
    message.sweego_options = {expires: "1 day"}
    assert_equal "1 day", convert(message)["expires"]
  end
end
