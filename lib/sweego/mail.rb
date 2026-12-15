# frozen_string_literal: true

require "mail"
require_relative "../sweego"
require_relative "mail/message_extensions"
require_relative "mail/message_converter"
require_relative "mail/delivery_method"

Mail::Message.include(Sweego::Mail::MessageExtensions)
