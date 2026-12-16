# Changelog

## [Unreleased]

## [0.2.0] — 2026-12-16

Three helpers that spare apps a hand-written list of errors and a JSON round trip.

**New**

- `Sweego::FinalError`, included by `InvalidRequestError`, `InvalidMessageError` and `UnreadableAnswerError`: the errors sending again cannot help, so `discard_on Sweego::FinalError` replaces the list, as `retry_on Sweego::TransientError` does for retries.
- `Sweego::Webhook::Event.from_payload(hash)` rebuilds an event from its `payload`, for a job handed it; it raises `InvalidPayloadError` like `parse`.
- `Sweego::Webhook.signed_headers(body:, secret:)` returns the three headers Sweego sends with a body, signed, for tests that post webhooks.

## [0.1.1] — 2026-12-16

Four rounds of review: nothing Sweego accepted is sent twice, and a message the API would lose, misdirect or mangle is refused before the request instead of going out wrong.

**Fixed**

- An answer Sweego accepted but cut short or garbled raises `UnreadableAnswerError` instead of the retryable `ConnectionError`, so a retry no longer sends the email twice.
- Every failure is a `Sweego::Error`: a proxy refusing to connect, a payload JSON cannot hold, a malformed `base_url`, an accented error body, an unparsable address, a webhook with an accented header next to a binary body.
- `base_url` takes only `http` or `https` with a host, so a typo such as `htps://` no longer sends the API key in clear text; an IPv6 host connects, and an API key on two lines is refused without being quoted.
- Attachments: an image the HTML shows through `cid:` goes inline, an attached email travels as one `.eml`, and the bodies come from the parts the message holds now.
- Headers: names compare without case, a header parsed from text agrees with its assigned copy, `List-Unsubscribe` keeps its spelling, display names keep their parentheses and the comment form `john@example.com (John)`.
- `sweego_options` takes any `to_h`, a `HashWithIndifferentAccess` or `nil`; delivery settings take String keys, `return_response` included; `sweego_delivery` is `nil` after a failed send and `swg_uids` always a Hash.
- Webhooks: a bad secret fails even on a stale request, an inbound email's `recipient` comes from its `to`, and a timestamp without an offset gives `occurred_at` nil instead of the server's zone.
- A 408 is retried like a 5xx.

**Changed**

- More messages raise `InvalidMessageError` before anything is sent: an SMTP envelope apart from To, Cc and Bcc; a second text or HTML part; a line break in the subject, a name, a filename or a header value; Sweego's SMTP headers (`X-Swg-Dry-Run`, `X-Campaign-Id`, `Expires`…) without their option, while next to it they are left out; `X-List-Unsubscribe`, two different `List-Unsubscribe`, or one next to the `list_unsubscribe` option; a `sweego-options` header; text that is not UTF-8.
- `expires` must be a String, as Sweego reads it.

## [0.1.0] — 2026-12-15

The first version: send email through the Sweego API from plain Ruby or the mail gem, and trust the webhooks Sweego posts back.

**New**

- `Sweego::Client` sends one email (`send_email`) or a batch (`send_bulk_email`) and returns the transaction id, the message ids and the credit left. Its errors say what to do next: send again after a `Sweego::TransientError` (a timeout, a 429, a 5xx), fix the request after an `InvalidRequestError` or an `InvalidMessageError`, fix the key or the account after an `AuthenticationError` or a `ForbiddenError`, and never resend after an `UnreadableAnswerError`: Sweego accepted the email.
- A delivery method for the mail gem turns a `Mail::Message` into Sweego's payload: addresses, text and HTML, attachments and inline images, X- headers and List-Unsubscribe. `message.sweego_options` adds campaigns, tags, templates and their variables, open tracking, expiry and dry runs.
- A message Sweego could not send as it is (no To, two Reply-To, a calendar part, six X- headers) is refused before the request, with a message that says why.
- `Sweego::Webhook.verify!` checks a webhook's signature against one or several secrets, refuses a replayed one, and returns the event with predicates such as `hard_bounce?`, `complaint?` and `unsubscribed?`.

[Unreleased]: https://github.com/levups/sweego-ruby/compare/v0.2.0...HEAD
[0.2.0]: https://github.com/levups/sweego-ruby/compare/v0.1.1...v0.2.0
[0.1.1]: https://github.com/levups/sweego-ruby/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/levups/sweego-ruby/releases/tag/v0.1.0
