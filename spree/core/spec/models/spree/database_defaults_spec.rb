require 'spec_helper'

# A row written by SQL or TypeScript has to start as one that Ruby writes
# (docs/plans/6.2-database-constraints.md).
RSpec.describe 'Database defaults' do
  # Statuses that say something happened, and a flag that only its writer knows.
  # A write that leaves one of these out fails, or is listed as empty by the upgrade.
  without_default = %w[
    spree_companies.status spree_email_templates.status spree_fulfillment_items.status
    spree_gift_cards.status spree_payment_capture_events.status spree_refunds.status
    spree_shipping_labels.status spree_tax_lines.included
  ]

  # Other specs define models of their own, which stay loaded.
  def core_models
    Rails.application.eager_load!
    root = Spree::Core::Engine.root.join('app').to_s
    ActiveRecord::Base.descendants.select do |model|
      !model.abstract_class? && model.base_class? && model.table_exists? &&
        Object.const_source_location(model.name.to_s)&.first.to_s.start_with?(root)
    end
  end

  # @yield [model, column] the columns to compare
  # @return [Hash] what the database and Ruby start a column as, where they differ
  def differences
    core_models.each_with_object({}) do |model, found|
      model.columns.each do |column|
        next unless yield(model, column)

        database = model.type_for_attribute(column.name).deserialize(column.default)
        ruby = model._default_attributes[column.name].value
        found["#{model.table_name}.#{column.name}"] = { database: database, ruby: ruby } unless database == ruby
      end
    end
  end

  it 'are the ones Ruby gives a new record' do
    expect(differences { |_model, column| !column.default.nil? }).to be_empty
  end

  it 'exist for every boolean and status that has one in Ruby, except those a writer must state' do
    found = differences { |model, column| column.type == :boolean || (column.name == 'status' && model.respond_to?(:default_status)) }

    expect(found.keys).to match_array(without_default)
  end
end
