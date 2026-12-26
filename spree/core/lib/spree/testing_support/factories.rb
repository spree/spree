# @deprecated Spree's factories will be removed in Spree 7.0. Spree's own specs use
#   the records in {Spree::TestingSupport::RecordFixtures} and plain `create!` calls.
require 'factory_bot'
require 'spree/testing_support/country_pool'

if defined?(Spree::Deprecation)
  Spree::Deprecation.warn(
    "Spree's factories (spree/testing_support/factories) are deprecated and will be removed in Spree 7.0. " \
    'Use the records of spree/testing_support/record_fixtures, or define the factories you need in your own project.'
  )
end

Dir["#{File.dirname(__FILE__)}/factories/**"].each do |f|
  load File.expand_path(f)
end

FactoryBot.define do
  sequence(:random_string) { FFaker::Lorem.sentence }
  sequence(:random_description) { FFaker::Lorem.paragraphs(Kernel.rand(1..5)).join("\n") }
  sequence(:random_email) { FFaker::Internet.email }

  sequence(:sku) { |n| "SKU-#{n}" }
end
