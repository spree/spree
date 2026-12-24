require 'spec_helper'

describe Spree.customer_class, type: :model do # rubocop:disable RSpec/MultipleDescribes
  use_record_fixtures

  let(:new_record) { Spree.customer_class.new(email: 'new-customer@example.com', password: 'secret123') }

  it_behaves_like 'lifecycle events', event_prefix: 'user'

  describe '#full_name' do
    context 'when names are present' do
      let(:user) do
        Spree.customer_class.new(
          email: 'customer1@example.com',
          password: 'secret123',
          first_name: 'John',
          last_name: 'Doe'
        )
      end

      it 'returns the full name of the user' do
        expect(user.full_name).to eq('John Doe')
      end
    end

    context 'when both first and last names are nil' do
      let(:user) do
        Spree.customer_class.new(
          email: 'customer2@example.com',
          password: 'secret123',
          first_name: nil,
          last_name: nil
        )
      end

      it 'does not raise error and returns nil' do
        expect { user.full_name }.not_to raise_error
        expect(user.full_name).to be_nil
      end
    end
  end

  describe '#last_incomplete_order' do
    let!(:user) { spree_customers(:jane) }
    let!(:order) { spree_orders(:empty).tap { |order| order.update!(bill_address: spree_addresses(:home), ship_address: spree_addresses(:office)) } }
    let(:store) { @default_store }

    context 'persists order address (deprecated, removed in 6.3)' do
      before { allow(Spree::Deprecation).to receive(:warn) }

      it 'warns that nothing needs to call it' do
        user.persist_order_address(order)

        expect(Spree::Deprecation).to have_received(:warn).with(/persist_order_address is deprecated/)
      end

      it 'copies over order addresses' do
        expect do
          user.persist_order_address(order)
        end.to change { Spree::Address.count }.by(2)

        expect(user.bill_address).to eq order.bill_address
        expect(user.ship_address).to eq order.ship_address
      end

      it 'doesnt create new addresses if user has already' do
        user.update_column(:bill_address_id, spree_addresses(:cabin).id)
        user.update_column(:ship_address_id, spree_addresses(:home).id)
        user.reload

        expect do
          user.persist_order_address(order)
        end.not_to change { Spree::Address.count }
      end
    end

    context 'payment source' do
      let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1') }
      let!(:cc) do
        Spree::CreditCard.create!(
          name: 'Spree Commerce',
          number: '4111111111111111',
          month: 12,
          year: 1.year.from_now.year,
          verification_value: 123,
          cc_type: 'visa',
          customer_id: user.id,
          payment_method: payment_method,
          gateway_customer_profile_id: '2342343'
        )
      end

      it 'drops payment source' do
        user.drop_payment_source cc
        expect(cc.gateway_customer_profile_id).to be_nil
      end
    end
  end
end

describe Spree.customer_class, type: :model do
  use_record_fixtures

  subject { spree_customers(:jane) }

  context 'reporting' do
    def create_orders(count, total, currency)
      Array.new(count) do
        Spree::Order.create!(
          customer: subject,
          email: subject.email,
          store: store,
          total: total,
          status: 'placed',
          completed_at: Time.zone.today,
          currency: currency
        )
      end
    end

    let!(:orders) { create_orders(order_count, order_value, currency) }
    let(:currency) { 'USD' }
    let(:store) { @default_store }
    let(:order_value) { BigDecimal('80.94') }
    let(:order_count) { 4 }

    describe '#lifetime_value' do
      context 'with orders' do
        it 'returns the total of completed orders for the user' do
          expect(subject.lifetime_value(store: store, currency: currency)).to eq(order_count * order_value)
        end
      end

      context 'without orders' do
        let(:orders) {}

        it 'returns 0.00' do
          expect(subject.lifetime_value(store: store, currency: currency)).to eq BigDecimal('0.00')
        end
      end
    end

    describe '#display_lifetime_value' do
      it 'returns a Spree::Money version of lifetime_value' do
        expect(subject.display_lifetime_value(store: store, currency: currency).money.fractional).to eq(order_count * order_value * 100)
      end
    end

    describe '#order_count' do
      it 'returns the count of completed orders for the user' do
        expect(subject.order_count(store)).to eq order_count
      end
    end

    describe '#average_order_value' do
      context 'with orders' do
        it 'returns the average completed order price for the user' do
          expect(subject.average_order_value(store: store, currency: currency)).to eq order_value
        end
      end

      context 'without orders' do
        let(:orders) {}

        it 'returns 0.00' do
          expect(subject.average_order_value(store: store, currency: currency)).to eq BigDecimal('0.00')
        end
      end
    end

    describe '#display_average_order_value' do
      it 'returns a Spree::Money version of average_order_value' do
        value = BigDecimal('500.05')
        allow(subject).to receive(:average_order_value).and_return(value)
        expect(subject.display_average_order_value(store: store, currency: currency).money.fractional).to eq(value * 100)
      end
    end

    describe '#report_values_for' do
      context 'when order purchases in other currencies exist' do
        let(:eur_currency) { 'EUR' }
        let(:eur_order_value) { BigDecimal('12.34') }
        let(:eur_order_count) { 2 }

        before do
          create_orders(eur_order_count, eur_order_value, eur_currency)
        end

        context 'lifetime_value' do
          it 'returns a list of store lifetime values' do
            expect(subject.report_values_for(:lifetime_value, store)).to eq([Spree::Money.new(order_count * order_value, currency: currency),
                                                                             Spree::Money.new(eur_order_count * eur_order_value, currency: eur_currency)])
          end
        end

        context 'average_order_value' do
          context 'with orders' do
            it 'returns a list of average completed order prices for the user' do
              expect(subject.report_values_for(:average_order_value, store)).to eq([Spree::Money.new(order_value, currency: currency),
                                                                                    Spree::Money.new(eur_order_value, currency: eur_currency)])
            end
          end
        end
      end
    end
  end

  # The dashboard's "erased / not erased" filter reaches this scope through
  # Ransack, which passes an `_in` predicate as an array — and casting an
  # array answers true for any non-empty value, so the "not erased" half
  # silently returned erased accounts instead.
  describe 'changing the email', events: true do
    let!(:user) do
      Spree.customer_class.create!(
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        email: 'before@example.com'
      )
    end
    let!(:refresh_token) do
      Spree::RefreshToken.create!(
        audience: 'store_api',
        expires_at: Spree::RefreshToken.default_expiry.from_now,
        user: user
      )
    end

    before { allow(Spree::Events).to receive(:publish).and_call_original }

    context 'when staff make the change' do
      before do
        user.changed_by_staff = true
        user.update!(email: 'after@example.com')
      end

      it 'signs the customer out everywhere' do
        expect(Spree::RefreshToken.where(user: user)).to be_empty
      end

      it 'publishes customer.email_changed with the previous address' do
        expect(Spree::Events).to have_received(:publish).
          with('customer.email_changed', hash_including(id: user.prefixed_id), hash_including(previous_email: 'before@example.com'))
      end
    end

    # Signing out is part of the change: if it fails, the email stays as it
    # was and the staff member can retry.
    context 'when signing the customer out fails' do
      it 'keeps the previous email' do
        allow(Spree::RefreshToken).to receive(:revoke_all_for).and_raise(ActiveRecord::StatementInvalid)
        user.changed_by_staff = true

        expect { user.update!(email: 'after@example.com') }.to raise_error(ActiveRecord::StatementInvalid)
        expect(user.reload.email).to eq('before@example.com')
      end
    end

    context 'when the customer makes the change' do
      before { user.update!(email: 'after@example.com') }

      it 'keeps their sessions and publishes nothing about it' do
        expect(Spree::RefreshToken.where(user: user)).to exist
        expect(Spree::Events).not_to have_received(:publish).with('customer.email_changed', anything, anything)
      end
    end

    context 'when staff change something else' do
      before do
        user.changed_by_staff = true
        user.update!(first_name: 'Jane')
      end

      it 'keeps their sessions' do
        expect(Spree::RefreshToken.where(user: user)).to exist
      end
    end
  end

  describe '.anonymized' do
    let!(:erased) { spree_customers(:sam).tap { |user| user.update_columns(anonymized_at: Time.current) } }
    let!(:intact) { spree_customers(:ana) }

    it 'answers the erased accounts when true' do
      expect(described_class.anonymized(true)).to include(erased)
      expect(described_class.anonymized(true)).not_to include(intact)
    end

    it 'answers the intact accounts when false' do
      expect(described_class.anonymized('false')).to include(intact)
      expect(described_class.anonymized('false')).not_to include(erased)
    end

    it 'unwraps an array argument rather than casting the array' do
      expect(described_class.anonymized(['false'])).to include(intact)
      expect(described_class.anonymized(['false'])).not_to include(erased)
    end

    # Ransack splats an array predicate, so selecting both sides in the filter
    # panel calls the scope with two arguments rather than one.
    it 'treats every side selected as no constraint rather than raising' do
      expect { described_class.ransack('anonymized' => %w[true false]).result.to_sql }.not_to raise_error
      expect(described_class.ransack('anonymized' => %w[true false]).result).to include(erased, intact)
    end

    it 'applies the chosen side through Ransack' do
      expect(described_class.ransack('anonymized' => 'false').result).to include(intact)
      expect(described_class.ransack('anonymized' => 'false').result).not_to include(erased)
    end

    # Ransack invokes a scope with NO arguments for a literal boolean `true`,
    # which is what a JSON client sends. Reading that as "no side chosen" hands
    # back the whole customer list to a caller asking only for erased accounts.
    it 'applies the affirmative side for a literal boolean predicate' do
      expect(described_class.ransack('anonymized' => true).result).to include(erased)
      expect(described_class.ransack('anonymized' => true).result).not_to include(intact)
    end
  end

  describe '#total_available_store_credit' do
    context 'user does not have any associated store credits' do
      subject { spree_customers(:sam) }

      it 'returns 0' do
        expect(subject.total_available_store_credit).to be_zero
      end
    end

    context 'user has several associated store credits' do
      subject { user }

      let!(:store) { @default_store }
      let!(:user) { spree_customers(:sam) }
      let(:amount) { 120.25 }
      let(:additional_amount) { 55.75 }
      let!(:store_credit) do
        Spree::StoreCredit.create!(
          currency: 'USD',
          created_by: spree_admin_users(:admin),
          customer: user,
          amount: amount,
          amount_used: 0.0,
          store: store
        )
      end
      let!(:additional_store_credit) do
        Spree::StoreCredit.create!(
          currency: 'USD',
          created_by: spree_admin_users(:admin),
          customer: user,
          amount: additional_amount,
          amount_used: 0.0,
          store: store
        )
      end

      context 'part of the store credit has been used' do
        let(:amount_used) { 35.00 }

        before { store_credit.update(amount_used: amount_used) }

        context 'part of the store credit has been authorized' do
          let(:authorized_amount) { 10 }

          before { additional_store_credit.update(amount_authorized: authorized_amount) }

          it 'returns sum of amounts minus used amount and authorized amount' do
            available_store_credit = amount + additional_amount - amount_used - authorized_amount
            expect(subject.total_available_store_credit.to_f).to eq available_store_credit
          end
        end

        context 'there are no authorized amounts on any of the store credits' do
          it 'returns sum of amounts minus used amount' do
            expect(subject.total_available_store_credit.to_f).to eq (amount + additional_amount - amount_used)
          end
        end
      end

      context 'store credits have never been used' do
        context 'part of the store credit has been authorized' do
          let(:authorized_amount) { 10 }

          before { additional_store_credit.update(amount_authorized: authorized_amount) }

          it 'returns sum of amounts minus authorized amount' do
            expect(subject.total_available_store_credit.to_f).to eq (amount + additional_amount - authorized_amount)
          end
        end

        context 'there are no authorized amounts on any of the store credits' do
          it 'returns sum of amounts' do
            expect(subject.total_available_store_credit.to_f).to eq (amount + additional_amount)
          end
        end
      end

      # Regression: the admin API preloads `store_credits` to avoid an N+1, so
      # the in-memory branch must match the query branch — filtered by store
      # and currency, gift cards excluded.
      context 'when the store_credits association is preloaded' do
        let!(:eur_credit) do
          Spree::StoreCredit.create!(
            created_by: spree_admin_users(:admin),
            customer: user,
            amount: 40,
            amount_used: 0.0,
            currency: 'EUR',
            store: store
          )
        end
        let(:other_store) { spree_stores(:other) }
        let!(:other_store_credit) do
          Spree::StoreCredit.new(
            currency: 'USD',
            created_by: spree_admin_users(:admin),
            customer: user,
            amount: 99,
            amount_used: 0.0,
            store: other_store
          ).tap { |legacy| legacy.save!(validate: false) }
        end

        before { user.store_credits.load }

        it 'sums only the requested currency for the requested store' do
          expect(user.store_credits).to be_loaded
          expect(subject.total_available_store_credit('USD', store).to_f).to eq(amount + additional_amount)
          expect(subject.total_available_store_credit('EUR', store).to_f).to eq(40)
        end
      end
    end
  end

  describe '#available_store_credits' do
    let(:store) { @default_store }

    context 'user does not have any associated store credits' do
      subject { spree_customers(:sam) }

      it 'returns empty array' do
        expect(subject.available_store_credits(store)).to be_empty
      end
    end

    context 'user has several associated store credits' do
      subject { store_credit.customer }

      let(:user) { spree_customers(:sam) }
      let(:usd_amount) { 120.25 }
      let(:additional_amount) { 55.75 }
      let(:store_credit) do
        Spree::StoreCredit.create!(
          currency: 'USD',
          created_by: spree_admin_users(:admin),
          customer: user,
          amount: usd_amount,
          amount_used: 0.0,
          store: store
        )
      end

      context 'store credits have never been used' do
        it 'returns store credit amount' do
          expect(subject.available_store_credits(store)).to eq([Spree::Money.new(usd_amount, currency: 'USD')])
        end
      end

      context 'store credits in different currencies exits' do
        let(:gbp_amount) { '123.12' }
        let(:eur_amount) { '321.31' }

        before do
          Spree::StoreCredit.create!(
            created_by: spree_admin_users(:admin),
            customer: user,
            amount: gbp_amount,
            amount_used: 0.0,
            store: store,
            currency: 'GBP'
          )
          Spree::StoreCredit.create!(
            created_by: spree_admin_users(:admin),
            customer: user,
            amount: eur_amount,
            amount_used: 0.0,
            store: store,
            currency: 'EUR'
          )
        end

        it 'returns sum of amounts' do
          expect(subject.available_store_credits(store)).to contain_exactly(Spree::Money.new(usd_amount, currency: 'USD'), Spree::Money.new(gbp_amount, currency: 'GBP'), Spree::Money.new(eur_amount, currency: 'EUR'))
        end
      end
    end
  end

  describe 'validations' do
    let(:user_with_addresses) do
      spree_customers(:jane).tap do |customer|
        spree_addresses(:home, :office).each { |address| address.update!(owner: customer) }
        customer.update!(ship_address: spree_addresses(:home), bill_address: spree_addresses(:office))
      end
    end

    shared_examples 'valid' do
      it 'is valid' do
        expect(subject.valid?).to be true
      end
    end

    describe '#address_not_associated_with_other_user' do
      subject { user }

      let!(:user) { user_with_addresses }
      let!(:other_user) { spree_customers(:sam) }
      let(:bill_address) do
        Spree::Address.create!(
          first_name: 'John',
          last_name: 'Doe',
          address1: '1 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          owner: assigned_user
        )
      end
      let(:ship_address) do
        Spree::Address.create!(
          first_name: 'John',
          last_name: 'Doe',
          address1: '2 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          owner: assigned_user
        )
      end

      shared_examples 'invalid' do
        it 'is invalid' do
          expect(subject.valid?).to be false
          expect(subject.errors.messages.values.flatten).to include('belongs to other user')
        end
      end

      context 'bill_address' do
        before { subject.update(bill_address: bill_address) }

        context 'when default bill address does not belong to any user' do
          let(:assigned_user) { nil }

          it_behaves_like 'valid'
        end

        context 'when default bill address belongs to user' do
          let(:assigned_user) { user }

          it_behaves_like 'valid'
        end

        context 'when associated bill address belongs to other user' do
          let(:assigned_user) { other_user }

          it_behaves_like 'invalid'

          it 'assigns error to bill address' do
            expect(subject.errors.messages.keys).to include(:bill_address_id)
          end
        end
      end

      context 'ship_address' do
        before { subject.update(ship_address: ship_address) }

        context 'when default ship address does not belong to any user' do
          let(:assigned_user) { nil }

          it_behaves_like 'valid'
        end

        context 'when default ship address belongs to user' do
          let(:assigned_user) { user }

          it_behaves_like 'valid'
        end

        context 'when associated ship address belongs to other user' do
          let(:assigned_user) { other_user }

          it_behaves_like 'invalid'

          it 'assigns error to ship address' do
            expect(subject.errors.messages.keys).to include(:ship_address_id)
          end
        end
      end
    end

    describe '#address_not_deprecated_in_completed_order' do
      subject { user }

      let!(:user) { user_with_addresses }
      let(:address) do
        Spree::Address.create!(
          first_name: 'John',
          last_name: 'Doe',
          address1: '3 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          owner: user
        )
      end

      shared_examples 'invalid' do
        it 'is invalid' do
          expect(subject.valid?).to be false
          expect(subject.errors.messages.values.flatten).to include('deprecated in completed order')
        end
      end

      context 'bill_address' do
        before { subject.update(bill_address: address) }

        context 'when default bill address is not associated to completed order' do
          let!(:completed_order) { spree_orders(:placed).tap { |order| order.update!(customer: user) } }

          it_behaves_like 'valid'
        end

        context 'when default bill address is associated to uncompleted order' do
          let!(:uncompleted_order) do
            spree_orders(:empty).tap do |order|
              order.update!(customer: user, bill_address: address, ship_address: address)
            end
          end

          it_behaves_like 'valid'
        end

        context 'when default bill address is associated to completed order' do
          let!(:completed_order) { spree_orders(:placed).tap { |order| order.update!(customer: user, bill_address: address, ship_address: address) } }

          context 'when default bill address is the same as associated to order' do
            it_behaves_like 'valid'
          end

          context 'when user changed bill address which was used in completed order so the old one is deprecated' do
            before { address.update(deleted_at: Time.now) }

            it_behaves_like 'invalid'

            it 'assigns error to bill address' do
              expect(subject.valid?).to be false
              expect(subject.errors.messages.keys).to include(:bill_address_id)
            end
          end
        end
      end

      context 'ship_address' do
        before { subject.update(ship_address: address) }

        context 'when default ship address is not associated to completed order' do
          let!(:completed_order) { spree_orders(:placed).tap { |order| order.update!(customer: user) } }

          it_behaves_like 'valid'
        end

        context 'when default ship address is associated to uncompleted order' do
          let!(:uncompleted_order) { spree_orders(:empty).tap { |order| order.update!(customer: user, ship_address: address) } }

          it_behaves_like 'valid'
        end

        context 'when default ship address is associated to completed order' do
          let!(:completed_order) { spree_orders(:placed).tap { |order| order.update!(customer: user, bill_address: address, ship_address: address) } }

          context 'when default ship address is the same as associated to order' do
            it_behaves_like 'valid'
          end

          context 'when user changed ship address which was used in completed order so the old one is deprecated' do
            before { address.update(deleted_at: Time.now) }

            it_behaves_like 'invalid'

            it 'assigns error to ship address' do
              expect(subject.valid?).to be false
              expect(subject.errors.messages.keys).to include(:ship_address_id)
            end
          end
        end
      end
    end
  end
end
