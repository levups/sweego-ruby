# frozen_string_literal: true

module Sweego
  class Error < StandardError; end

  # Sending again may succeed: a network failure, a 5xx or a 429. `retry_on Sweego::TransientError`.
  module TransientError; end

  # Sending again cannot help: it fails again, or, after an UnreadableAnswerError, sends the email twice.
  # `discard_on Sweego::FinalError`, reported, since the email may be lost.
  module FinalError; end

  # The message cannot be sent as it is: fix it before sending again.
  class InvalidMessageError < Error
    include FinalError
  end

  # A 2xx Sweego answered without a readable body: the email went out, so sending again would send it twice.
  class UnreadableAnswerError < Error
    include FinalError
  end

  class ConnectionError < Error
    include TransientError
  end

  class ApiError < Error
    attr_reader :status, :body

    def initialize(status, body)
      @status = status
      @body = body
      super("Sweego answered #{status}: #{body}")
    end
  end

  # 400, 404, 409, 413 and 422: the request itself is wrong, sending it again fails again.
  class InvalidRequestError < ApiError
    include FinalError
  end

  # 401: the API key is missing, wrong or revoked.
  class AuthenticationError < ApiError; end

  # 403: Sweego restricted the account.
  class ForbiddenError < ApiError; end

  class RateLimitError < ApiError
    include TransientError
  end

  # 5xx, and 408: Sweego gave up waiting for the request.
  class ServerError < ApiError
    include TransientError
  end
end
