require 'spec_helper'
require 'rake'

describe 'spree:custom_fields:move_choices_to_records' do
  subject(:task) { Rake::Task['spree:custom_fields:move_choices_to_records'] }

  before(:all) do
    Rake::Task.define_task(:environment)
    load Spree::Core::Engine.root.join('lib', 'tasks', 'custom_field_choices.rake')
  end

  before { task.reenable }

  let(:definition) do
    Spree::CustomFieldDefinition.create!(
      namespace: 'custom',
      key: 'zone',
      label: 'Zone',
      field_type: 'Spree::CustomFields::Choice',
      resource_type: 'Spree::Product',
      validations: { choices: %w[a b c].map { |value| { value: value, label: "Zone #{value.upcase}" } }, multiple: true }
    )
  end

  it 'moves choices kept in the rules into rows, in order, and keeps the other rules' do
    definition.choices.destroy_all
    definition.update_column(:validations, { 'multiple' => true, 'choices' => [{ 'value' => 'x', 'label' => 'Ex' }, { 'value' => 'y' }] })

    expect { task.invoke }.to output(/Moved the choices of 1 custom field definition/).to_stdout

    expect(definition.reload.validation_rules).to eq(
      'multiple' => true, 'choices' => [{ 'value' => 'x', 'label' => 'Ex' }, { 'value' => 'y', 'label' => 'y' }]
    )
    expect(definition[:validations]).to eq('multiple' => true)
  end

  # The rules took a choice of any length before choices were rows.
  it 'stops at a choice a row cannot hold, naming it, and leaves the rules as they were' do
    definition.choices.destroy_all
    rules = { 'multiple' => true, 'choices' => [{ 'value' => 'x', 'label' => 'Ex' }, { 'value' => 'y' * 256, 'label' => 'Why' }] }
    definition.update_column(:validations, rules)

    expect { task.invoke }.to raise_error(ArgumentError, /custom\.zone .* cannot be stored as records/)

    expect(definition.reload[:validations]).to eq(rules)
    expect(definition.choices).to be_empty
  end

  it 'leaves a definition whose choices are rows already alone' do
    definition

    expect { task.invoke }.to output(/Moved the choices of 0/).to_stdout
    expect(definition.reload.choice_values).to eq(%w[a b c])
  end
end
