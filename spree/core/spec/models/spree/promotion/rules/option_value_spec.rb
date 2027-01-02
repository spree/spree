require 'spec_helper'

describe Spree::Promotion::Rules::OptionValue do
  use_record_fixtures

  let(:rule) do
    described_class.new(promotion: Spree::Promotion.create!(
      name: 'Promo',
      code: 'CODE-1',
      starts_at: 1.hour.ago,
      store: @default_store
    ))
  end

  describe 'setting eligible values' do
    let(:option_value) do
      Spree::OptionValue.create!(
        option_type: Spree::OptionType.create!(name: 'option-type-1', label: 'Option Type 1'),
        name: 'option-value-1',
        label: 'Option Value 1'
      )
    end

    it 'accepts prefixed option value ids' do
      rule.preferred_eligible_values = [option_value.prefixed_id]
      expect(rule.preferred_eligible_values).to eq([option_value.id.to_s])
    end

    it 'rejects unknown ids' do
      expect {
        rule.preferred_eligible_values = ['optval_missing']
      }.to raise_error(ActiveRecord::RecordNotFound)
    end

    it "rejects an option value of another store's option type" do
      foreign_value = Spree::OptionValue.create!(
        name: 'option-value-2',
        label: 'Option Value 2',
        option_type: Spree::OptionType.create!(name: 'option-type-2', label: 'Option Type 2', store: spree_stores(:other))
      )

      expect {
        rule.preferred_eligible_values = [foreign_value.id]
      }.to raise_error(ActiveRecord::RecordNotFound)
    end
  end

  describe '#applicable?' do
    subject { rule.applicable?(promotable) }

    context 'when promotable is an order' do
      let(:promotable) { Spree::Order.new }

      it { is_expected.to be true }
    end

    context 'when promotable is not an order' do
      let(:promotable) { Spree::LineItem.new }

      it { is_expected.to be false }
    end
  end

  describe '#eligible?' do
    subject { rule.eligible?(promotable) }

    let(:variant) { spree_variants(:large_mug) }
    let(:line_item) { Spree::LineItem.create!(order: spree_orders(:empty), quantity: 1, price: 10, variant: variant) }
    let(:promotable) { line_item.order }

    context 'when there are any applicable line items' do
      before do
        rule.preferred_eligible_values = [variant.option_values.first.id]
      end

      it { is_expected.to be true }
    end

    context "when a stored id names another store's option value" do
      before do
        foreign_value = Spree::OptionValue.create!(
          name: 'option-value-3',
          label: 'Option Value 3',
          option_type: Spree::OptionType.create!(name: 'option-type-3', label: 'Option Type 3', store: spree_stores(:other))
        )
        variant.option_values << foreign_value
        # Written around the preference writer, as a row saved before it checked the store.
        rule.preferences = { 'eligible_values' => [foreign_value.id.to_s] }
      end

      it { is_expected.to be false }
    end

    context 'when there are no applicable line items' do
      let(:other_option_value) do
        Spree::OptionValue.create!(
          option_type: Spree::OptionType.create!(name: 'option-type-4', label: 'Option Type 4'),
          name: 'option-value-4',
          label: 'Option Value 4'
        )
      end

      before do
        rule.preferred_eligible_values = [other_option_value.id]
      end

      it { is_expected.to be false }
    end
  end

  describe '#actionable?' do
    subject { rule.actionable?(line_item) }

    let(:line_item) { spree_line_items(:unpacked) }
    let(:option_value_blue) do
      Spree::OptionValue.create!(
        name: 'Blue',
        label: 'Blue',
        option_type: Spree::OptionType.create!(name: 'foo-colour', label: 'Colour')
      )
    end

    before do
      line_item.variant.option_values << option_value_blue
      rule.preferred_eligible_values = eligible_option_value_ids
    end

    context 'when the line item variant carries a matching option value' do
      let(:eligible_option_value_ids) { [option_value_blue.id] }

      it { is_expected.to be true }
    end

    context 'when the line item variant does not carry a matching option value' do
      let(:eligible_option_value_ids) do
        [Spree::OptionValue.create!(
          option_type: Spree::OptionType.create!(name: 'option-type-6', label: 'Option Type 6'),
          name: 'option-value-6',
          label: 'Option Value 6'
        ).id]
      end

      it { is_expected.to be false }
    end
  end

  describe '#option_values' do
    let(:option_value) do
      Spree::OptionValue.create!(
        option_type: Spree::OptionType.create!(name: 'option-type-7', label: 'Option Type 7'),
        name: 'option-value-7',
        label: 'Option Value 7'
      )
    end

    before { rule.preferred_eligible_values = [option_value.id] }

    it 'returns the configured option values' do
      expect(rule.option_values).to contain_exactly(option_value)
    end
  end
end
