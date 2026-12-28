# frozen_string_literal: true

ENV['RAILS_ENV'] ||= 'test'

begin
  require File.expand_path('../dummy/config/environment', __FILE__)
rescue LoadError
  puts 'Could not load dummy application. Please ensure you have run `bundle exec rake test_app`'
end

require 'rspec/rails'

require 'spree/testing_support/record_fixtures'
require 'spree/testing_support/jobs'
require 'spree/testing_support/store'
# Minting an admin JWT, so a spec can walk the consent flow a client performs.
require 'spree/api/testing_support/v3/base'

RSpec.configure do |config|
  config.color = true
  config.default_formatter = 'progress'
  config.infer_spec_type_from_file_location!
  config.mock_with :rspec
  config.raise_errors_for_deprecations!
  config.use_transactional_fixtures = true

  # A controller's rate limits keep the cache they find when the class loads,
  # so load it before a spec swaps `Rails.cache` for its own examples.
  config.before(:suite) { Spree::Api::V3::Admin::McpController }

  config.order = :random
  Kernel.srand config.seed
end
