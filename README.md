# Sweego

Sends email through the [Sweego](https://www.sweego.io) API from Ruby: plain payloads, `Mail::Message` objects,
and the signed webhooks Sweego sends back. In a Rails app, use [sweego-rails](https://levups.github.io/sweego-rails/).

```ruby
gem "sweego"
```

Not an official Sweego library: it is written and maintained by Level UP Solutions.

The guide, from finding your API key to verifying webhooks, is on the website:
<https://levups.github.io/sweego-ruby/>.

## Install with a coding agent

Paste this prompt in Claude Code, Cursor, Codex or another coding agent, from your project:

```text
Add the sweego gem to this project to send email through the Sweego API.

Read https://levups.github.io/sweego-ruby/llms-full.txt first. If this is a Rails app, use sweego-rails instead and read https://levups.github.io/sweego-rails/llms-full.txt.

- Add gem "sweego" to the Gemfile and run bundle install.
- Read the API key from SWEEGO_API_KEY or the app's encrypted secrets. Never write it in the code.
- Send with Sweego::Client, or with Sweego::Mail::DeliveryMethod if the app builds Mail::Message objects.
- Retry Sweego::TransientError only; discard and report Sweego::FinalError. A send that timed out may have gone out: say where a retry could send an email twice.
- If the app receives Sweego webhooks, verify them with Sweego::Webhook.verify! on the raw request body and skip an event whose idempotency_key was already handled.
- In tests, stub https://api.sweego.io with WebMock. Never call the live API.

Then show me the diff and list what I must set up in the Sweego dashboard myself.
```

Coding agents can start from <https://levups.github.io/sweego-ruby/llms.txt>, or read this README and the website's
pages as one Markdown file: <https://levups.github.io/sweego-ruby/llms-full.txt>.

## Sending

```ruby
client = Sweego::Client.new(api_key: "...") # or SWEEGO_API_KEY in the environment

delivery = client.send_email(
  "from" => {email: "shop@example.com", name: "Example Shop"},
  "recipients" => [{email: "alice@example.com"}],
  "subject" => "Your order shipped",
  "message-txt" => "It is on its way.",
)
delivery.transaction_id # the call, as Sweego's logs and webhooks show it
delivery.swg_uids       # one id per message
```

The payload takes [Sweego's fields](https://learn.sweego.io/docs/sending/how_to_send_email_by_api) as they are;
`channel` and `provider` are filled in. `send_bulk_email` posts to `/send/bulk/email` (2 to 200 recipients, each
with their own `variables`).

## With the mail gem

```ruby
require "sweego/mail"

Mail.defaults { delivery_method Sweego::Mail::DeliveryMethod, api_key: "..." }

message = Mail.new(from: "shop@example.com", to: "alice@example.com", subject: "Hello", body: "Hi Alice")
message.sweego_options = {campaign_tags: ["welcome"], campaign_type: "transac"}
message.deliver
message.sweego_delivery.transaction_id
```

From, To, Cc, Bcc, Reply-To, the subject, the text and HTML parts and the attachments (inline ones with their
content id) become Sweego's fields. `sweego_options` takes:

| Option | Sweego field |
| --- | --- |
| `campaign_id`, `campaign_tags`, `campaign_type` | `campaign-id`, `campaign-tags` (5 at most), `campaign-type` |
| `template_id`, `variables` | `template-id`, `variables`: the template replaces the message's bodies (a blank id keeps them) |
| `list_unsubscribe` | `list-unsub` (`{method: "one-click", value: "<https://example.com/unsubscribe>"}`): replaces Sweego's own unsubscribe handling |
| `track_opens` | `tracking_open` |
| `expires` | `expires`, a String (`"1 day"` or `"2026-08-20 16:31:00"`) |
| `dry_run` | `dry-run`: Sweego checks the message without sending it |

An unknown option raises `ArgumentError` as soon as it is set, not at delivery: a typo fails in tests and in
development too, where the message rarely goes through Sweego. `sweego_options` returns a frozen hash: to change an
option, assign a new hash (`message.sweego_options = message.sweego_options.merge(dry_run: true)`).

Per Sweego's documentation, it accepts 5 custom headers and adds `X-` to each name itself: a message's `X-`
headers are sent without their prefix. `List-Unsubscribe` and `List-Unsubscribe-Post` go through as they are;
every other header is dropped. Since every header gets the prefix, `Message-ID`, `In-Reply-To` and `References`
cannot be set through the API as far as Sweego's documentation tells: threading replies needs SMTP.

What Sweego cannot send raises `Sweego::InvalidMessageError` before anything is sent:

- a message without a To recipient (Cc or Bcc alone), or with more than one From or Reply-To address;
- an address header Mail cannot parse, such as `Bob <bob@example.com`;
- an SMTP envelope (`smtp_envelope_to`) that differs from To, Cc and Bcc: Sweego sends to the headers;
- a part that is neither text, HTML nor an attachment, such as a `text/calendar` invitation, or a second text or
  HTML part;
- a sixth `X-` header, or the same `X-` header twice with different values;
- Sweego's SMTP headers (`X-Swg-Dry-Run`, `X-Swg-Dis-T-O`, `X-Campaign-Id`, `X-Campaign-Tags`,
  `X-Campaign-Type`, `Expires`) without their matching option, or next to a blank one: the API ignores them. Next to
  the option, they are left out;
- `X-List-Unsubscribe`, which would reach Sweego as `List-Unsubscribe`, two different `List-Unsubscribe`, or
  `List-Unsubscribe` or `List-Unsubscribe-Post` next to the `list_unsubscribe` option;
- a `sweego-options` header, as `Mail.new(sweego_options: ...)` or `mail(sweego_options: ...)` set: use the setter;
- a line break in the subject, a display name, an attachment's filename or a header value;
- text that is not UTF-8.

## Errors

| Error | When | Send again? |
| --- | --- | --- |
| `Sweego::ConnectionError` | timeout, refused or reset connection, TLS, a proxy refusing to connect, an error answer too garbled to read | yes |
| `Sweego::ServerError` | 5xx | yes |
| `Sweego::RateLimitError` | 429 | yes |
| `Sweego::AuthenticationError` | 401: wrong or revoked API key | after fixing the key |
| `Sweego::ForbiddenError` | 403: Sweego restricted the account | after Sweego lifts it |
| `Sweego::InvalidRequestError` | 400, 404, 409, 413, 422 | no |
| `Sweego::InvalidMessageError` | the message breaks a Sweego limit, caught before sending | no |
| `Sweego::UnreadableAnswerError` | Sweego accepted the send, but its answer cannot be read | no: the email went out |

The first three include `Sweego::TransientError`, the last three `Sweego::FinalError`: sending again cannot help, so
give up on them and report them. Every API error carries `status` and `body`. A send that
timed out may still have gone out, and Sweego takes no idempotency key: retrying it can send the email twice.

## Webhooks

```ruby
event = Sweego::Webhook.verify!(
  headers: request.headers, # or a Hash with "webhook-id", "webhook-timestamp" and "webhook-signature"
  body: request.raw_post,
  secrets: ["..."], # the base64 secret of each webhook that may post here
)
event.type            # "delivered", "hard_bounce", "complaint", "email_opened", ...
event.hard_bounce?    # also sent?, delivered?, soft_bounce?, complaint?, opened?, clicked?, inbound?
event.unsubscribed?   # through List-Unsubscribe; unsubscribe_link_clicked? may be a link scanner
event.swg_uid         # the message, as `swg_uids` returned it
event.idempotency_key # the same on every redelivery of this event: deduplicate on it
event["recipient"]    # any field of the payload
```

A wrong signature, or a timestamp more than five minutes away, raises `Sweego::Webhook::InvalidSignatureError`.
A signed body that is not a JSON object with an `event_type`, or whose `timestamp` is not a date string, raises
`Sweego::Webhook::InvalidPayloadError`. A missing secret, or one that is not base64 or decodes to fewer than 32 bytes
(Sweego's are 48), raises `ArgumentError`: a configuration error, not a bad request. Every secret of the list is
checked on each request, so a bad one fails even when another one matches.

A job handed an event's `payload` rebuilds the event with `Sweego::Webhook::Event.from_payload(payload)`.

In tests, `Sweego::Webhook.signed_headers(body:, secret:)` returns the three headers Sweego would send with that body,
to post a signed webhook to your app; `Sweego::Webhook.signature(id:, timestamp:, body:, secret:)` the signature alone.

## Development

```sh
bundle install
bundle exec rake test
bundle exec rubocop
bundle exec rake docs:highlight  # after editing a code block in docs/
bundle exec rake docs:llms       # after editing the README or docs/
```

[CONTRIBUTING.md](CONTRIBUTING.md) says what a pull request needs.

## License

MIT, by Level UP Solutions.
