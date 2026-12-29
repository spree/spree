if ENV['COVERAGE']
  require 'simplecov'
  require 'simplecov-cobertura'
  SimpleCov.root(ENV.fetch('GITHUB_WORKSPACE', File.expand_path('../../..', __dir__)))
  SimpleCov.formatter = SimpleCov::Formatter::CoberturaFormatter
  SimpleCov.start 'rails' do
    add_group 'Finders', 'app/finders'
    add_group 'Mailers', 'app/mailers'
    add_group 'Paginators', 'app/paginators'
    add_group 'Services', 'app/services'
    add_group 'Sorters', 'app/sorters'
    add_group 'Validators', 'app/validators'
    add_group 'Libraries', 'lib/spree'

    add_filter '/app/assets/'
    add_filter '/app/javascript/'
    add_filter '/app/views/'
    add_filter '/bin/'
    add_filter '/config/'
    add_filter '/db/'
    add_filter '/lib/generators/'
    add_filter '/lib/spree/testing_support/'
    add_filter '/lib/tasks/'
    add_filter '/script/'
    add_filter '/spec/'
    add_filter '/seller/'

    # CI_SHARD distinguishes runners; TEST_ENV_NUMBER distinguishes the parallel
    # rspec processes within a runner — both are needed so concurrent processes
    # don't clobber each other's coverage report.
    suffix = [ENV.fetch('CI_SHARD', '1'), ENV['TEST_ENV_NUMBER']].compact.reject(&:empty?).join('_')
    if ENV['COVERAGE_DIR']
      coverage_dir "#{ENV['COVERAGE_DIR']}/core_#{suffix}"
    end
    command_name "core_shard_#{suffix}"
  end
end

# This file is copied to ~/spec when you run 'ruby script/generate rspec'
# from the project root directory.
ENV['RAILS_ENV'] ||= 'test'

begin
  require File.expand_path('../dummy/config/environment', __FILE__)
rescue LoadError
  puts 'Could not load dummy application. Please ensure you have run `bundle exec rake test_app`'
end

require 'rspec/rails'
require 'ffaker'

Dir['./spec/support/**/*.rb'].sort.each { |f| require f }


require 'spree/testing_support/action_text'
require 'spree/testing_support/emails'
require 'spree/testing_support/editable_email_templates'
require 'spree/testing_support/country_pool'
require 'spree/testing_support/record_fixtures'
require 'spree/testing_support/jobs'
require 'spree/testing_support/store'
require 'spree/testing_support/metadata'
require 'spree/testing_support/purchase_order'
require 'spree/testing_support/lifecycle_events'
require 'spree/testing_support/preferences'
require 'spree/testing_support/company_activation_policy'
require 'spree/testing_support/tax_identifier_validators'
require 'spree/testing_support/url_helpers'
require 'spree/testing_support/kernel'
require 'spree/testing_support/imports'
require 'spree/testing_support/rspec_retry_config'
require 'spree/testing_support/next_instance_of'

RSpec.configure do |config|
  config.color = true
  config.default_formatter = 'progress'
  config.fail_fast = ENV['FAIL_FAST'] || false
  config.infer_spec_type_from_file_location!
  config.mock_with :rspec
  config.raise_errors_for_deprecations!

  # If you're not using ActiveRecord, or you'd prefer not to run each of your
  # examples within a transaction, comment the following line or assign false
  # instead of true.
  config.use_transactional_fixtures = true

  config.before(:suite) do
    Spree::Events.disable!
  end

  # Re-enable events for specs that need them
  # Also re-activate subscribers in case another spec called Events.reset!
  config.around(:each, events: true) do |example|
    Spree::Events.enable do
      Spree::Events.activate!
      example.run
    end
  end

  config.before(:each) do
    reset_spree_preferences
    Spree::Current.reset
  end

  # The locale and the request context are per-thread globals, and a
  # group's before(:all) runs after the previous example's hooks but before
  # its own before(:each). Reset them on the way out too, so no group set up
  # in before(:all) inherits what an earlier example left behind: a leaked
  # German locale made the sample-data seed fail to validate the store's
  # English name. A store's translation fallbacks stay set the same way, and
  # made an untranslated Polish permalink read as the English one.
  config.after(:each) do
    I18n.locale = I18n.default_locale
    Mobility.store_based_fallbacks = nil
    Spree::Current.reset
  end

  config.include Spree::TestingSupport::Preferences
  config.include Spree::TestingSupport::CompanyActivationPolicy
  config.include Spree::TestingSupport::Kernel
  config.include Spree::TestingSupport::Imports
  config.include ActiveSupport::Testing::TimeHelpers

  config.order = :random
  Kernel.srand config.seed
end
