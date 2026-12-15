# frozen_string_literal: true

require_relative "lib/sweego/version"

Gem::Specification.new do |spec|
  spec.name = "sweego"
  spec.version = Sweego::VERSION
  spec.authors = ["Level UP Solutions"]
  spec.summary = "Sends email through the Sweego API, from plain Ruby or the mail gem"
  spec.description = "A client for the Sweego transactional email API (https://www.sweego.io): sends single and " \
                     "bulk emails, turns a Mail::Message into an API call, and verifies and reads Sweego's " \
                     "webhooks. Rails apps use it through sweego-rails."
  spec.homepage = "https://github.com/levups/sweego-ruby"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.3"
  spec.metadata["source_code_uri"] = spec.homepage
  spec.metadata["changelog_uri"] = "#{spec.homepage}/blob/main/CHANGELOG.md"
  spec.metadata["documentation_uri"] = "https://levups.github.io/sweego-ruby/"
  spec.metadata["bug_tracker_uri"] = "#{spec.homepage}/issues"
  spec.metadata["rubygems_mfa_required"] = "true"
  spec.files = Dir["lib/**/*.rb", "LICENSE", "README.md", "CHANGELOG.md"]
  spec.require_paths = ["lib"]

  spec.add_dependency "base64"
  spec.add_dependency "json"
end
