# Changelog

## [Unreleased]

## [0.1.0] — 2026-12-15

The first version: send email through the Sweego API from plain Ruby or the mail gem, and trust the webhooks Sweego
posts back.

**New**

- `Sweego::Client` sends one email (`send_email`) or a batch (`send_bulk_email`) and returns the transaction id, the
  message ids and the credit left. Its errors say whether sending again can help: `Sweego::TransientError` for a
  timeout, a 429 or a 5xx, the others for a request Sweego will refuse again.
- A delivery method for the mail gem turns a `Mail::Message` into Sweego's payload: addresses, text and HTML,
  attachments and inline images, X- headers and List-Unsubscribe. `message.sweego_options` adds campaigns, tags,
  templates and their variables, open tracking, expiry and dry runs.
- A message Sweego could not send as it is (no To, two Reply-To, a calendar part, six X- headers) is refused before
  the request, with a message that says why.
- `Sweego::Webhook.verify!` checks a webhook's signature against one or several secrets, refuses a replayed one, and
  returns the event with predicates such as `hard_bounce?`, `complaint?` and `unsubscribed?`.

[Unreleased]: https://github.com/levups/sweego-ruby/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/levups/sweego-ruby/releases/tag/v0.1.0
