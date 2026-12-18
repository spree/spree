# frozen_string_literal: true

ENV['RAILS_ENV'] ||= 'test'

begin
  require File.expand_path('../dummy/config/environment', __FILE__)
rescue LoadError
  puts 'Could not load dummy application. Please ensure you have run `bundle exec rake test_app`'
end

require 'rspec/rails'

require 'spree/testing_support/factories'
require 'spree/testing_support/jobs'
require 'spree/testing_support/store'
# Minting an admin JWT, so a spec can walk the consent flow a client performs.
require 'spree/api/testing_support/v3/base'

# Request specs reach the app as www.example.com, and an OAuth resource is
# accepted only on an origin the installation answers on.
Spree::Api::Config[:oauth_resource_origins] = ['http://www.example.com']

RSpec.configure do |config|
  config.color = true
  config.default_formatter = 'progress'
  config.infer_spec_type_from_file_location!
  config.mock_with :rspec
  config.raise_errors_for_deprecations!
  config.use_transactional_fixtures = true

  config.include FactoryBot::Syntax::Methods

  config.order = :random
  Kernel.srand config.seed
end
