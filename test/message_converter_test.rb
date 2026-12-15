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

    assert_equal({"filename" => "invoice.pdf", "content" => Base64.strict_encode64("%PDF-1.7")}, invoice)
    assert_equal "inline", logo["disposition"]
    assert_equal message.attachments["logo.png"].cid, logo["content_id"]
    assert_equal "<p>Hello</p>", convert(message)["message-html"]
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

  def test_refuses_an_unknown_option
    message = build_message { body "Hello" }
    message.sweego_options = {tag: "welcome"}

    assert_raises(ArgumentError) { convert(message) }
  end
end
