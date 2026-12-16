require 'spec_helper'

# A model carries the custom fields concern only when a merchant can define a
# field on it, with the exceptions named here.
RSpec.describe 'Models that take custom fields' do
  # Left the registry in 6.1. They keep the concern until 6.6, so values
  # stored before then stay attached.
  let(:kept_for_stored_values) { Spree::CustomFieldDefinition::DEPRECATED_RESOURCE_TYPES }
  # A cart holds the order's fields until checkout completes.
  let(:holds_another_types_fields) { %w[Spree::Cart] }

  def models_with_custom_fields
    Spree::Core::Engine.root.glob('app/models/spree/*.rb').filter_map do |file|
      klass = "Spree::#{file.basename('.rb').to_s.camelize}".safe_constantize
      next unless klass.is_a?(Class) && klass < ActiveRecord::Base && klass.include?(Spree::HasCustomFields)

      klass.base_class.name
    end.uniq
  end

  it 'are all registered, apart from the ones kept for stored values and the cart' do
    registered = Spree.custom_fields.enabled_resources.map(&:name)

    expect(models_with_custom_fields - registered).to match_array(kept_for_stored_values + holds_another_types_fields)
  end

  it 'include the concern whenever they are registered' do
    expect(Spree.custom_fields.enabled_resources.reject { |klass| klass.include?(Spree::HasCustomFields) }).to be_empty
  end
end
