require 'spec_helper'

describe Spree::Price, type: :model do
  use_record_fixtures

  let(:new_record) { Spree::Price.new(variant: spree_variants(:shirt), amount: 9.99, currency: 'EUR') }

  it_behaves_like 'lifecycle events'

  describe 'Callbacks' do
    context 'when compare_at_amount is equal to amount' do
      let(:variant) { spree_variants(:large_mug) }

      let(:price) do
        Spree::Price.new(amount: 10, compare_at_amount: 10, currency: 'GBP', variant: variant)
      end

      it 'sets compare_at_amount to nil' do
        price.save
        expect(price.compare_at_amount).to be_nil
      end
    end

    describe 'touching the variant' do
      let(:variant) { spree_variants(:large_mug) }
      let(:price_list) { Spree::PriceList.create!(name: 'Price List 1') }

      before { variant.update_columns(updated_at: 1.day.ago) }

      it 'touches the variant when a priced row is saved' do
        expect {
          Spree::Price.create!(variant: variant, currency: 'GBP', amount: 10)
        }.to change { variant.reload.updated_at }
      end

      it 'touches the variant when an amount is cleared' do
        price = Spree::Price.create!(variant: variant, price_list: price_list, currency: 'GBP', amount: 10)
        variant.update_columns(updated_at: 1.day.ago)

        expect { price.update!(amount: nil) }.to change { variant.reload.updated_at }
      end

      it 'touches the variant when a priced row is destroyed' do
        price = Spree::Price.create!(variant: variant, currency: 'GBP', amount: 10)
        variant.update_columns(updated_at: 1.day.ago)

        expect { price.destroy }.to change { variant.reload.updated_at }
      end
    end

    describe 'after_commit :auto_match_collections' do
      context 'when price is discounted' do
        context 'on create' do
          let(:price) { Spree::Price.new(variant: spree_variants(:shirt), amount: 10, compare_at_amount: 20, currency: 'GBP') }

          it 'auto matches collections' do
            expect_any_instance_of(Spree::Product).to receive(:auto_match_collections).at_least(:once)
            price.save
          end
        end

        context 'on update' do
          let!(:price) do
            Spree::Price.create!(
              variant: spree_variants(:shirt),
              amount: 10,
              compare_at_amount: 20,
              currency: 'GBP'
            )
          end

          context 'and changed to not be discounted' do
            it 'auto matches collections' do
              expect_any_instance_of(Spree::Product).to receive(:auto_match_collections)
              price.reload.update(compare_at_amount: nil)
            end
          end

          context 'and is still discounted' do
            it 're-matches the collections whose rules read prices' do
              expect_any_instance_of(Spree::Product).to receive(:auto_match_collections).with(changed: [:prices])
              price.reload.update(amount: 15)
            end
          end
        end
      end

      context 'when price is not discounted' do
        let(:price) { Spree::Price.new(variant: spree_variants(:shirt), amount: 10, compare_at_amount: nil, currency: 'GBP') }

        context 'on create' do
          it 'auto matches collections' do
            expect_any_instance_of(Spree::Product).to receive(:auto_match_collections)
            price.save
          end
        end

        context 'on update' do
          let!(:price) do
            Spree::Price.create!(
              variant: spree_variants(:cap),
              amount: 10,
              compare_at_amount: nil,
              currency: 'GBP'
            )
          end

          context 'and changed to be discounted' do
            it 'auto matches collections' do
              expect_any_instance_of(Spree::Product).to receive(:auto_match_collections)
              price.reload.update(compare_at_amount: 20)
            end
          end

          context 'and is still not discounted' do
            it 're-matches the collections whose rules read prices' do
              expect_any_instance_of(Spree::Product).to receive(:auto_match_collections).with(changed: [:prices])
              price.reload.update(amount: 15)
            end

            it 're-matches when only the currency changes' do
              expect_any_instance_of(Spree::Product).to receive(:auto_match_collections).with(changed: [:prices])
              price.reload.update(currency: 'EUR')
            end
          end
        end
      end
    end
  end

  describe '#amount=' do
    let(:price) { Spree::Price.new(variant: spree_variants(:shirt), amount: 19.99, currency: 'USD') }

    it 'stores a canonical decimal exactly under a comma-decimal locale' do
      I18n.with_locale(:nl) { price.amount = '49.50' }
      expect(price.amount).to eq(BigDecimal('49.50'))
    end

    it 'refuses text it would otherwise misread, naming the attribute' do
      expect { price.amount = '1,599.99' }.to raise_error(Spree::Money::InvalidFormat) { |error| expect(error.field).to eq(:amount) }
    end

    it 'does not grow when what it read back is saved again' do
      I18n.with_locale(:nl) { price.amount = '99.0' }
      expect(price.amount).to eq(BigDecimal('99'))
    end

    it 'keeps a unit price to four decimals and refuses a fifth' do
      price.amount = '0.0125'
      expect(price).to be_valid

      price.amount = '0.01255'
      expect(price).not_to be_valid
      expect(price.errors.details[:amount]).to include(error: :too_many_decimals, count: 4)
    end
  end

  describe '#compare_at_amount=' do
    let(:price) { Spree::Price.new(variant: spree_variants(:shirt), amount: 19.99, currency: 'USD') }
    let(:compare_at_amount) { '169.99' }

    before do
      price.compare_at_amount = compare_at_amount
    end

    it 'stores a canonical decimal exactly' do
      expect(price.compare_at_amount).to eq(BigDecimal('169.99'))
    end

    context 'with empty string being passed as value' do
      let(:compare_at_amount) { '' }

      it 'casts value to nil' do
        expect(price.compare_at_amount).to be_nil
      end
    end
  end

  describe 'validations' do
    subject { Spree::Price.new(currency: 'USD', variant: variant, amount: amount) }

    let(:variant) { spree_variants(:large_mug) }

    context 'when the amount is nil' do
      let(:amount) { nil }

      context 'legacy behavior' do
        before do
          allow(Spree::Config).to receive(:allow_empty_price_amount).and_return(true)
        end

        it { is_expected.to be_valid }
      end

      context 'new behavior' do
        it { is_expected.not_to be_valid }
      end
    end

    context 'when the amount is less than 0' do
      let(:amount) { -1 }
      before { subject.valid? }

      it 'populates errors' do
        expect(subject.errors.messages[:amount]).to eq ['must be greater than or equal to 0']
      end
    end

    context 'when the amount is greater than maximum amount' do
      let(:amount) { Spree::Price::MAXIMUM_AMOUNT + 1 }
      before { subject.valid? }

      it 'populates errors' do
        expect(subject.errors.messages[:amount]).to eq ["must be less than or equal to #{Spree::Price::MAXIMUM_AMOUNT}"]
      end
    end

    context 'when the amount is between 0 and the maximum amount' do
      let(:amount) { Spree::Price::MAXIMUM_AMOUNT }

      it { is_expected.to be_valid }
    end

    # Quantity breaks (docs/plans/6.0-volume-pricing.md).
    describe 'min_quantity' do
      let(:amount) { 10 }
      let(:price_list) { Spree::PriceList.create!(name: 'Price List 2') }

      it 'refuses a quantity below one' do
        subject.min_quantity = 0

        expect(subject).not_to be_valid
        expect(subject.errors.messages[:min_quantity]).to be_present
      end

      # A quantity-dependent shop price would make every product page
      # quantity-dependent, which v1 deliberately does not open.
      it 'refuses a break with no price list' do
        subject.min_quantity = 24

        expect(subject).not_to be_valid
        expect(subject.errors.messages[:min_quantity]).to include('quantity breaks can only be set on a price list')
      end

      it 'accepts a break on a price list' do
        subject.assign_attributes(min_quantity: 24, price_list: price_list)

        expect(subject).to be_valid
      end

      # The cap counts breaks, not rows: a variant priced at one figure plus
      # ten breaks is exactly at the limit.
      it 'refuses a ladder past the cap' do
        Spree::Price.create!(variant: variant, currency: 'USD', amount: 10, price_list: price_list, min_quantity: 1)
        (2..(Spree::Price::MAXIMUM_BREAKS_PER_VARIANT + 1)).each do |rung|
          Spree::Price.create!(variant: variant, currency: 'USD', amount: 10, price_list: price_list, min_quantity: rung)
        end

        eleventh = Spree::Price.new(variant: variant, currency: 'USD', amount: 9, price_list: price_list, min_quantity: 99)

        expect(eleventh).not_to be_valid
        expect(eleventh.errors.messages[:min_quantity].first).to include('at most 10')
      end

      # A placeholder charges nothing, so it does not fill the ladder — the
      # bulk path counts the same rows.
      it 'does not count placeholder rows against the cap' do
        (2..(Spree::Price::MAXIMUM_BREAKS_PER_VARIANT + 1)).each do |rung|
          Spree::Price.create!(variant: variant, currency: 'USD', amount: nil, price_list: price_list, min_quantity: rung)
        end

        expect(Spree::Price.new(
                 variant: variant,
                 currency: 'USD',
                 amount: 9,
                 price_list: price_list,
                 min_quantity: 99
               )).to be_valid
      end

      # The cap counts a variant's rungs on one list in one currency, so a
      # second currency is a ladder of its own.
      it 'counts the cap per currency' do
        (2..(Spree::Price::MAXIMUM_BREAKS_PER_VARIANT + 1)).each do |rung|
          Spree::Price.create!(variant: variant, currency: 'USD', amount: 10, price_list: price_list, min_quantity: rung)
        end

        expect(Spree::Price.new(
                 variant: variant,
                 currency: 'EUR',
                 amount: 9,
                 price_list: price_list,
                 min_quantity: 24
               )).to be_valid
      end
    end

    describe '#quantity_break?' do
      let(:amount) { 10 }

      it 'is false for the bottom rung and true above it' do
        expect(Spree::Price.new(
                 variant: spree_variants(:shirt),
                 amount: 19.99,
                 currency: 'USD',
                 min_quantity: 1
               )).not_to be_quantity_break
        expect(Spree::Price.new(
                 variant: spree_variants(:cap),
                 amount: 19.99,
                 currency: 'USD',
                 min_quantity: 24
               )).to be_quantity_break
      end
    end
  end

  describe '#price_including_vat_for' do
    let(:price) { Spree::Price.new(variant: spree_variants(:shirt), currency: 'USD', amount: 10, compare_at_amount: 100) }

    it 'returns the price as entered for a buyer abroad' do
      allow(Spree::Deprecation).to receive(:warn)
      france = Spree::Country.by_iso('FR')

      expect(price.price_including_vat_for(country: france)).to eq(10)
      expect(price.compare_at_price_including_vat_for(country: france)).to eq(100)
      expect(Spree::Deprecation).to have_received(:warn).twice
    end
  end

  describe '#display_compare_at_amount' do
    let(:price) do
      Spree::Price.new(
        variant: spree_variants(:shirt),
        amount: 10,
        compare_at_amount: compare_at_amount,
        currency: 'USD'
      )
    end

    context 'when compare_at_amount is set' do
      let(:compare_at_amount) { 19.99 }

      it 'returns a Spree::Money object' do
        expect(price.display_compare_at_amount).to be_a(Spree::Money)
        expect(price.display_compare_at_amount.to_s).to eq('$19.99')
      end
    end

    context 'when compare_at_amount is nil' do
      let(:compare_at_amount) { nil }

      it 'returns nil' do
        expect(price.display_compare_at_amount).to be_nil
      end
    end
  end

  describe '#compare_at_amount_in_cents' do
    let(:price) do
      Spree::Price.new(
        variant: spree_variants(:shirt),
        amount: 10,
        compare_at_amount: compare_at_amount,
        currency: 'USD'
      )
    end

    context 'when compare_at_amount is set' do
      let(:compare_at_amount) { 19.99 }

      it 'returns the amount in cents' do
        expect(price.compare_at_amount_in_cents).to eq(1999)
      end
    end

    context 'when compare_at_amount is nil' do
      let(:compare_at_amount) { nil }

      it 'returns nil' do
        expect(price.compare_at_amount_in_cents).to be_nil
      end
    end
  end

  describe '#discounted?' do
    subject { price.discounted? }

    let(:price) do
      Spree::Price.new(
        variant: spree_variants(:shirt),
        amount: 10,
        compare_at_amount: compare_at_amount,
        currency: 'USD'
      )
    end

    context 'when compare at amount is higher' do
      let(:compare_at_amount) { 15 }
      it { is_expected.to be(true) }
    end

    context 'when compare at amount is lower' do
      let(:compare_at_amount) { 9 }
      it { is_expected.to be(false) }
    end

    context 'when compare at amount is the same' do
      let(:compare_at_amount) { 10 }
      it { is_expected.to be(false) }
    end

    context 'when there is no compare at amount' do
      let(:compare_at_amount) { nil }
      it { is_expected.to be(false) }
    end
  end

  describe '#record_price_history' do
    let(:store) { spree_stores(:other) }
    let(:variant) { spree_variants(:large_mug) }
    let(:price) { variant.price_in(variant.cost_currency) }

    before do
      # Materialize lets and clear history from setup
      price
      Spree::PriceHistory.delete_all
    end

    context 'when amount changes on a base price' do
      it 'creates a price history record' do
        expect {
          price.update!(amount: 29.99)
        }.to change { price.price_histories.count }.by(1)

        history = price.price_histories.last
        expect(history.variant).to eq(variant)
        expect(history.amount).to eq(29.99)
        expect(history.currency).to eq(price.currency)
        expect(history.recorded_at).to be_present
      end
    end

    context 'when only compare_at_amount changes' do
      it 'does not create a price history record' do
        expect {
          price.update!(compare_at_amount: 39.99)
        }.not_to change { price.price_histories.count }
      end
    end

    context 'when price belongs to a price list' do
      let(:price_list) { Spree::PriceList.create!(name: 'Price List 3', store: store) }

      it 'does not create a price history record' do
        list_price = Spree::Price.create!(variant: variant, price_list: price_list, amount: 10.0, currency: 'USD')

        expect {
          list_price.update!(amount: 15.0)
        }.not_to change { list_price.price_histories.count }
      end
    end

    context 'when track_price_history is disabled' do
      before do
        stub_store_preferences(price.preference_store, track_price_history: false)
      end

      it 'does not create a price history record' do
        expect {
          price.update!(amount: 29.99)
        }.not_to change { price.price_histories.count }
      end
    end

    context 'when creating a new base price' do
      it 'creates a price history record' do
        new_price = Spree::Price.create!(variant: variant, amount: 25.0, currency: 'EUR')

        expect(new_price.price_histories.count).to eq(1)
        expect(new_price.price_histories.first.amount).to eq(25.0)
      end
    end
  end

  describe '#prior_price' do
    let(:variant) { spree_variants(:large_mug) }
    let(:price) { variant.price_in(variant.cost_currency) }

    before do
      price
      price.price_histories.delete_all
    end

    context 'with price history' do
      before do
        Spree::PriceHistory.create!(
          price: price,
          variant: variant,
          amount: 15.0,
          currency: price.currency,
          recorded_at: 5.days.ago
        )
        Spree::PriceHistory.create!(
          price: price,
          variant: variant,
          amount: 10.0,
          currency: price.currency,
          recorded_at: 20.days.ago
        )
        Spree::PriceHistory.create!(
          price: price,
          variant: variant,
          amount: 5.0,
          currency: price.currency,
          recorded_at: 45.days.ago
        )
      end

      it 'returns the price history record with the lowest amount within 30 days' do
        result = price.prior_price
        expect(result).to be_a(Spree::PriceHistory)
        expect(result.amount).to eq(10.0)
        expect(result.currency).to eq(price.currency)
      end
    end

    context 'without price history' do
      it 'returns nil' do
        expect(price.prior_price).to be_nil
      end
    end
  end

  # The single-row writers reach the same rule the bulk path enforces over a
  # whole batch — the admin price endpoints write through the model
  # (docs/plans/6.0-volume-pricing.md).
  describe 'a ladder that charges more for a bigger order' do
    let(:price_list) { Spree::PriceList.create!(name: 'Price List 4', store: @default_store) }
    let(:variant) { spree_variants(:large_poster) }

    def rung(quantity, amount)
      Spree::Price.create!(variant: variant, currency: 'USD', price_list: price_list,
                           min_quantity: quantity, amount: amount)
    end

    it 'refuses a break above the rung below it' do
      rung(10, 9.00)
      price = Spree::Price.new(variant: variant, currency: 'USD', price_list: price_list,
                               min_quantity: 20, amount: 9.50)

      expect(price).not_to be_valid
      expect(price.errors[:amount].first).to include('20')
    end

    it 'refuses a break above the base price when the list prices nothing below' do
      price = Spree::Price.new(variant: variant, currency: 'USD', price_list: price_list,
                               min_quantity: 100, amount: 12.00)

      expect(price).not_to be_valid
    end

    # Lowering a rung strands every rung above it, which the row being saved
    # cannot see by looking downward alone.
    it 'refuses lowering a rung below one that sits above it' do
      low = rung(10, 9.00)
      rung(20, 8.00)
      low.amount = 7.00

      expect(low).not_to be_valid
      expect(low.errors[:amount].first).to include('20')
    end

    # A base price is the floor every one of the variant's ladders reads.
    it 'refuses dropping the base price below a break' do
      rung(100, 9.00)
      base = variant.prices.find_by(price_list_id: nil, currency: 'USD')
      base.amount = 2.00

      expect(base).not_to be_valid
    end

    it 'accepts a descending ladder and a flat one' do
      rung(10, 9.00)

      expect(Spree::Price.new(variant: variant, currency: 'USD', price_list: price_list,
                              min_quantity: 20, amount: 8.00)).to be_valid
      expect(Spree::Price.new(variant: variant, currency: 'USD', price_list: price_list,
                              min_quantity: 20, amount: 9.00)).to be_valid
    end

    # An agreement may be dearer than the shop; only breaks promise less.
    it 'accepts a bottom rung above the base price' do
      expect(Spree::Price.new(variant: variant, currency: 'USD', price_list: price_list,
                              min_quantity: 1, amount: 25.00)).to be_valid
    end
  end
end
