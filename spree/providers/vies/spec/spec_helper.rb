if ENV['COVERAGE']
  require 'simplecov'
  require 'simplecov-cobertura'
  SimpleCov.root(ENV.fetch('GITHUB_WORKSPACE', File.expand_path('../../..', __dir__)))
  SimpleCov.formatter = SimpleCov::Formatter::CoberturaFormatter
  SimpleCov.start 'rails' do
    add_group 'Models', 'app/models'
    add_group 'Jobs', 'app/jobs'
    add_filter '/spec/'

    suffix = [ENV.fetch('CI_SHARD', '1'), ENV.fetch('TEST_ENV_NUMBER', nil)].compact.reject(&:empty?).join('_')
    coverage_dir "#{ENV['COVERAGE_DIR']}/vies_#{suffix}" if ENV['COVERAGE_DIR']
    command_name "vies_shard_#{suffix}"
  end
end

ENV['RAILS_ENV'] ||= 'test'

begin
  require File.expand_path('dummy/config/environment', __dir__)
rescue LoadError
  puts 'Could not load dummy application. Please ensure you have run `bundle exec rake test_app`'
end

require 'rspec/rails'
require 'ffaker'
require 'webmock/rspec'

Dir['./spec/support/**/*.rb'].each { |f| require f }

require 'spree/testing_support/factories'
require 'spree/testing_support/jobs'
require 'spree/testing_support/store'
require 'spree/testing_support/tax_identifier_validators'
require 'spree/testing_support/rspec_retry_config'

RSpec.configure do |config|
  config.color = true
  config.default_formatter = 'progress'
  config.infer_spec_type_from_file_location!
  config.mock_with :rspec
  config.raise_errors_for_deprecations!
  config.use_transactional_fixtures = true

  config.include FactoryBot::Syntax::Methods
  config.include ActiveSupport::Testing::TimeHelpers

  config.before(:suite) do
    Spree::Events.disable!
  end

  # Same as core's spec_helper: Spree::Current must not leak between examples.
  #
  # @default_store is one shared instance created outside the per-example
  # transaction: an update! inside an example rolls back in the database but
  # stays mutated in memory, and the next example's save re-persists the stale
  # preferences. Reload drops the leak.
  config.around do |example|
    I18n.with_locale(:en) { example.run }
  end

  config.before do
    Spree::Current.reset
    @default_store.reload if defined?(@default_store) && @default_store&.persisted?
  end

  config.order = :random
  Kernel.srand config.seed
end
