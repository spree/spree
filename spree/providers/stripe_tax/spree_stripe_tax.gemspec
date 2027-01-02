# encoding: UTF-8

require_relative '../../core/lib/spree/core/version.rb'

Gem::Specification.new do |s|
  s.platform    = Gem::Platform::RUBY
  s.name        = 'spree_stripe_tax'
  s.version     = Spree.version
  s.authors     = ['Vendo Connect Inc.']
  s.email       = 'hello@spreecommerce.org'
  s.summary     = 'Stripe Tax calculation for Spree Commerce'
  s.description = 'Quotes sales tax, VAT and GST with Stripe Tax and writes ordinary tax lines. ' \
                  'It does not record the sale, so the merchant files and pays the tax.'
  s.homepage    = 'https://spreecommerce.org'
  s.license     = 'MIT'

  s.metadata = {
    'bug_tracker_uri' => 'https://github.com/spree/spree/issues',
    'changelog_uri' => "https://github.com/spree/spree/releases/tag/v#{s.version}",
    'documentation_uri' => 'https://spreecommerce.org/docs/integrations/tax/stripe-tax',
    'source_code_uri' => "https://github.com/spree/spree/tree/v#{s.version}"
  }

  s.required_ruby_version = '>= 3.2'

  s.files        = Dir['{app,config,db,lib,vendor}/**/*', 'Rakefile', 'LICENSE', 'README.md']
  s.require_path = 'lib'

  s.add_dependency 'spree_core', s.version
  # Client uses Stripe::StripeConfiguration.client_init, added in stripe 13.3.1.
  s.add_dependency 'stripe', '>= 13.3.1', '< 19'

  s.add_development_dependency 'vcr'
end
