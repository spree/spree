require 'spec_helper'
require Spree::Api::Engine.root.join('lib/spree/api/preference_types').to_s

RSpec.describe Spree::Api::PreferenceTypes do
  subject(:generator) { described_class.new }

  it 'matches the committed JSON (run `bundle exec rake typelizer:generate` to refresh it)' do
    expect(Spree::Api::Engine.root.join('../..', described_class::PATH).read).to eq(generator.render)
  end

  it 'marks only the families a seller writes as theirs' do
    expect(generator.data.select { |family| family[:seller] }.pluck(:name)).to eq(%w[DeliveryCalculator DeliveryMethodRule])
  end
end
