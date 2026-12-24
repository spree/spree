require 'spec_helper'
require 'rake'

Rake::Task.define_task(:environment)
load Spree::Core::Engine.root.join('lib', 'tasks', 'migrate_promotion_option_value_rules.rake')

describe 'spree:upgrade:migrate_promotion_option_value_rules' do
  use_record_fixtures

  subject { Rake::Task[task_name] }

  let(:task_name) { 'spree:upgrade:migrate_promotion_option_value_rules' }

  before { subject.reenable }

  it 'rewrites join-row ids to option value ids' do
    Array.new(3) { Spree::OptionValue.create!(option_type: Spree::OptionType.create!(name: "option-type-#{SecureRandom.hex(3)}", label: "Option Type #{SecureRandom.hex(3)}"), name: "option-value-#{SecureRandom.hex(3)}", label: "Option Value #{SecureRandom.hex(3)}") }
    option_value = Spree::OptionValue.create!(
      option_type: Spree::OptionType.create!(name: 'option-type-2', label: 'Option Type 2'),
      name: 'Medium',
      label: 'Medium'
    )
    variant = Spree::Variant.create!(
      product: spree_products(:shirt),
      sku: 'SKU-1',
      prices: [{ currency: 'USD', amount: 19.99 }],
      option_values: [option_value]
    )
    join_row = Spree::OptionValueVariant.find_by!(variant: variant, option_value: option_value)

    rule = Spree::Promotion::Rules::OptionValue.create!(
      promotion: Spree::Promotion.create!(name: 'Promo', code: 'CODE-1', starts_at: 1.hour.ago)
    )
    rule.update_columns(
      preferences: rule.preferences.merge(eligible_values: [join_row.id.to_s])
    )

    allow(Spree::OptionValue).to receive(:exists?).and_call_original
    allow(Spree::OptionValue).to receive(:exists?).with(join_row.id.to_s).and_return(false)

    subject.invoke

    expect(rule.reload.preferred_eligible_values).to eq([option_value.id.to_s])
  end

  it 'leaves rules that already store option value ids untouched' do
    option_value = Spree::OptionValue.create!(
      option_type: Spree::OptionType.create!(name: 'option-type-3', label: 'Option Type 3'),
      name: 'option-value-3',
      label: 'Option Value 3'
    )
    rule = Spree::Promotion::Rules::OptionValue.create!(
      promotion: Spree::Promotion.create!(name: 'Promo', code: 'CODE-2', starts_at: 1.hour.ago),
      preferred_eligible_values: [option_value.id.to_s]
    )

    subject.invoke

    expect(rule.reload.preferred_eligible_values).to eq([option_value.id.to_s])
  end

  it 'aborts when an eligible value id cannot be resolved' do
    rule = Spree::Promotion::Rules::OptionValue.create!(
      promotion: Spree::Promotion.create!(name: 'Promo', code: 'CODE-3', starts_at: 1.hour.ago)
    )
    rule.update_columns(
      preferences: rule.preferences.merge(eligible_values: ['999999999'])
    )

    expect { subject.invoke }.to raise_error(SystemExit)
    expect(rule.reload.preferred_eligible_values).to eq(['999999999'])
  end

  it 'aborts when an id matches both a join row and an option value' do
    option_value = Spree::OptionValue.create!(
      option_type: Spree::OptionType.create!(name: 'option-type-4', label: 'Option Type 4'),
      name: 'Small',
      label: 'Small'
    )
    variant = Spree::Variant.create!(
      product: spree_products(:shirt),
      sku: 'SKU-2',
      prices: [{ currency: 'USD', amount: 19.99 }],
      option_values: [option_value]
    )
    join_row = Spree::OptionValueVariant.find_by!(variant: variant, option_value: option_value)

    rule = Spree::Promotion::Rules::OptionValue.create!(
      promotion: Spree::Promotion.create!(name: 'Promo', code: 'CODE-4', starts_at: 1.hour.ago)
    )
    rule.update_columns(
      preferences: rule.preferences.merge(eligible_values: [join_row.id.to_s])
    )

    allow(Spree::OptionValue).to receive(:exists?).and_call_original
    allow(Spree::OptionValue).to receive(:exists?).with(join_row.id.to_s).and_return(true)
    allow(Spree::OptionValue).to receive(:exists?).with(join_row.id).and_return(true)

    expect { subject.invoke }.to raise_error(SystemExit)
    expect(rule.reload.preferred_eligible_values).to eq([join_row.id.to_s])
  end

  it 'continues without aborting when SKIP_FAILED_ROWS is set' do
    option_value = Spree::OptionValue.create!(
      option_type: Spree::OptionType.create!(name: 'option-type-5', label: 'Option Type 5'),
      name: 'Large',
      label: 'Large'
    )
    variant = Spree::Variant.create!(
      product: spree_products(:shirt),
      sku: 'SKU-3',
      prices: [{ currency: 'USD', amount: 19.99 }],
      option_values: [option_value]
    )
    join_row = Spree::OptionValueVariant.find_by!(variant: variant, option_value: option_value)

    convertible_rule = Spree::Promotion::Rules::OptionValue.create!(
      promotion: Spree::Promotion.create!(name: 'Promo', code: 'CODE-5', starts_at: 1.hour.ago)
    )
    convertible_rule.update_columns(
      preferences: convertible_rule.preferences.merge(eligible_values: [join_row.id.to_s])
    )

    allow(Spree::OptionValue).to receive(:exists?).and_call_original
    allow(Spree::OptionValue).to receive(:exists?).with(join_row.id.to_s).and_return(false)

    bad_rule = Spree::Promotion::Rules::OptionValue.create!(
      promotion: Spree::Promotion.create!(name: 'Promo', code: 'CODE-6', starts_at: 1.hour.ago)
    )
    bad_rule.update_columns(
      preferences: bad_rule.preferences.merge(eligible_values: ['999999999'])
    )

    old = ENV['SKIP_FAILED_ROWS']
    ENV['SKIP_FAILED_ROWS'] = 'true'
    begin
      expect { subject.invoke }.not_to raise_error

      expect(convertible_rule.reload.preferred_eligible_values).to eq([option_value.id.to_s])
      expect(bad_rule.reload.preferred_eligible_values).to eq(['999999999'])
    ensure
      if old.nil?
        ENV.delete('SKIP_FAILED_ROWS')
      else
        ENV['SKIP_FAILED_ROWS'] = old
      end
    end
  end
end

describe Spree::PromotionOptionValueRulesMigrator do
  use_record_fixtures

  subject(:migrator) { described_class.new(skip_failed: skip_failed) }

  let(:skip_failed) { false }

  describe '#call' do
    it 'returns the number of converted rules via #converted' do
      option_value = Spree::OptionValue.create!(
        option_type: Spree::OptionType.create!(name: 'option-type-6', label: 'Option Type 6'),
        name: 'option-value-6',
        label: 'Option Value 6'
      )
      variant = Spree::Variant.create!(
        product: spree_products(:shirt),
        sku: 'SKU-4',
        prices: [{ currency: 'USD', amount: 19.99 }],
        option_values: [option_value]
      )
      join_row = Spree::OptionValueVariant.find_by!(variant: variant, option_value: option_value)

      rule = Spree::Promotion::Rules::OptionValue.create!(
        promotion: Spree::Promotion.create!(name: 'Promo', code: 'CODE-7', starts_at: 1.hour.ago)
      )
      rule.update_columns(
        preferences: rule.preferences.merge(eligible_values: [join_row.id.to_s])
      )

      allow(Spree::OptionValue).to receive(:exists?).and_call_original
      allow(Spree::OptionValue).to receive(:exists?).with(join_row.id.to_s).and_return(false)

      migrator.call

      expect(migrator.issues).to be_empty
      expect(rule.reload.preferred_eligible_values).to eq([option_value.id.to_s])
      if join_row.id.to_s == option_value.id.to_s
        expect(migrator.converted).to eq(0)
      else
        expect(migrator.converted).to eq(1)
      end
    end
  end
end
