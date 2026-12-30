require 'rails/engine'

module SpreeStripeTax
  class Engine < Rails::Engine
    engine_name 'spree_stripe_tax'

    config.after_initialize do
      Spree.integrations << 'SpreeStripeTax::Integration' unless Spree.integrations.include?('SpreeStripeTax::Integration')
      Spree.tax_providers << SpreeStripeTax::TaxProvider unless Spree.tax_providers.include?(SpreeStripeTax::TaxProvider)
    end
  end
end
