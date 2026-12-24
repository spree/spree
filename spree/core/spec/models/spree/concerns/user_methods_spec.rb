require 'spec_helper'

describe Spree::CustomerMethods do
  use_record_fixtures

  let(:test_user) { spree_customers(:jane) }
  let!(:another_user) { spree_customers(:sam) }
  let(:current_store) { @default_store }

  describe '#carts' do
    let!(:open_cart) { Spree::Cart.create!(currency: 'USD', customer: test_user, store: current_store) }

    before do
      Spree::Cart.create!(currency: 'USD', customer: another_user, store: current_store)
      Spree::Cart.create!(currency: 'USD', customer: test_user, store: current_store, completed_at: Time.current)
      # A backoffice draft order is incomplete but it is not a cart.
      Spree::Order.create!(email: 'buyer@example.com', customer: test_user, store: current_store)
    end

    it 'returns only the customer\'s open Spree::Cart records' do
      expect(test_user.carts).to contain_exactly(open_cart)
      expect(test_user.carts.first).to be_a(Spree::Cart)
    end

    it 'leaves carts in place when the customer is destroyed' do
      expect { test_user.destroy }.not_to change(Spree::Cart, :count)
    end
  end

  describe '#last_incomplete_spree_order' do
    subject { test_user.last_incomplete_spree_order(current_store) }

    before { allow(Spree::Deprecation).to receive(:warn) }

    it 'is deprecated' do
      subject
      expect(Spree::Deprecation).to have_received(:warn).with(/last_incomplete_spree_order is deprecated/)
    end

    context 'with an incomplete order' do
      let(:last_incomplete_order) { Spree::Order.create!(email: 'buyer@example.com', customer: test_user, store: current_store) }

      before do
        Spree::Order.create!(email: 'buyer@example.com', customer: test_user, created_at: 1.day.ago, store: current_store)
        Spree::Order.create!(email: 'buyer@example.com', customer: spree_customers(:ana), store: current_store)
        last_incomplete_order
      end

      it { is_expected.to eq last_incomplete_order }
    end

    context 'with incomplete canceled order' do
      let!(:canceled_order) do
        Spree::Order.create!(
          email: 'buyer@example.com',
          customer: test_user,
          created_at: 1.day.ago,
          store: current_store,
          status: 'canceled',
          canceled_at: Time.current
        )
      end

      it { is_expected.to be_nil }
    end

    context 'without an incomplete order' do
      it { is_expected.to be_nil }
    end
  end

  context '#check_completed_orders' do
    let(:possible_promotion) { Spree::Promotion.create!(name: 'Promo', code: 'CODE-1', advertise: true, starts_at: 1.day.ago) }

    context 'rstrict t delete dependent destroyed' do
      before do
        test_user.promotion_rules.create!(promotion: possible_promotion)
        spree_orders(:empty).tap { |order| order.update!(customer: test_user, completed_at: Time.current) }
      end

      it 'does not destroy dependent destroy items' do
        expect { test_user.destroy }.to raise_error(Spree::Core::DestroyWithOrdersError)
        expect(test_user.promotion_rule_users.any?).to be(true)
      end
    end

    context 'allow to destroy dependent destroy' do
      before do
        test_user.promotion_rules.create!(promotion: possible_promotion)
        spree_orders(:empty).tap { |order| order.update!(customer: test_user, created_at: 1.day.ago) }
        test_user.destroy
      end

      it 'does not destroy dependent destroy items' do
        expect(test_user.promotion_rule_users.any?).to be(false)
      end
    end
  end
  describe '#payment_sources' do
    subject { test_user.payment_sources }

    let(:next_year) { DateTime.now.year + 1 }
    let(:previous_year) { DateTime.now.year - 1 }
    let(:gateway_customer_profile_id) { 'SDS-4231' }
    let(:other_user) { spree_customers(:ana) }
    let(:active_payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1', active: true) }
    let(:inactive_payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 2', active: false) }

    let!(:valid_credit_card) do
      Spree::CreditCard.create!(
        name: 'Spree Commerce',
        number: '4111111111111111',
        month: 12,
        verification_value: 123,
        cc_type: 'visa',
        customer: test_user,
        gateway_customer_profile_id: gateway_customer_profile_id,
        year: next_year,
        payment_method: active_payment_method
      )
    end
    let!(:other_user_credit_card) do
      Spree::CreditCard.create!(
        payment_method: spree_payment_methods(:credit_card),
        name: 'Spree Commerce',
        number: '4111111111111111',
        month: 12,
        verification_value: 123,
        cc_type: 'visa',
        customer: other_user,
        gateway_customer_profile_id: gateway_customer_profile_id,
        year: next_year
      )
    end
    let!(:blank_payment_profile_credit_card) do
      Spree::CreditCard.create!(
        payment_method: spree_payment_methods(:credit_card),
        name: 'Spree Commerce',
        number: '4111111111111111',
        month: 12,
        verification_value: 123,
        cc_type: 'visa',
        customer: test_user,
        gateway_customer_profile_id: nil,
        year: next_year
      )
    end
    let!(:outdated_credit_card) do
      Spree::CreditCard.create!(
        payment_method: spree_payment_methods(:credit_card),
        name: 'Spree Commerce',
        number: '4111111111111111',
        month: 12,
        verification_value: 123,
        cc_type: 'visa',
        customer: test_user,
        gateway_customer_profile_id: gateway_customer_profile_id,
        year: previous_year
      )
    end
    let!(:credit_card_with_inactive_payment_method) do
      Spree::CreditCard.create!(
        name: 'Spree Commerce',
        number: '4111111111111111',
        month: 12,
        verification_value: 123,
        cc_type: 'visa',
        customer: test_user,
        gateway_customer_profile_id: gateway_customer_profile_id,
        year: next_year,
        payment_method: inactive_payment_method
      )
    end

    it 'includes only not expired credit cards with payment profile that belong to subject user' do
      expect(subject).to include(valid_credit_card)
    end

    it 'does not include credit cards that belong to other user' do
      expect(subject).not_to include(other_user_credit_card)
    end

    it 'does not include credit cards without payment profile' do
      expect(subject).not_to include(blank_payment_profile_credit_card)
    end

    it 'does not include outdated credit cards' do
      expect(subject).not_to include(outdated_credit_card)
    end

    it 'does not include credit cards with inactive payment method' do
      expect(subject).not_to include(credit_card_with_inactive_payment_method)
    end
  end

  describe '#scramble_email_and_names' do
    before { allow(Spree::Deprecation).to receive(:warn) }

    # Superseded by Spree::Customers::Anonymize, which this now delegates to.
    # The tombstone names changed with it — the anonymizer's coverage is in
    # spec/workflows/spree/customers/anonymize_spec.rb.
    it 'warns and erases the email and names' do
      expect { test_user.scramble_email_and_names }.
        to change(test_user, :email).and change(test_user, :first_name).and change(test_user, :last_name)

      expect(Spree::Deprecation).to have_received(:warn).at_least(:once)
      expect(test_user.first_name).to eq(Spree::Customers::Anonymize::REDACTED_NAME)
      expect(test_user.last_name).to eq(Spree::Customers::Anonymize::REDACTED_NAME)
    end
  end

  describe '.search' do
    # Fixed, because a random email or name can contain a search term
    # (seth@smithhauck.ca matches 'SMITH').
    let!(:another_user) do
      Spree.customer_class.create!(
        password: 'secret123',
        email: 'pat.quill@example.com',
        first_name: 'Pat',
        last_name: 'Quill'
      )
    end
    let!(:user_1) do
      Spree.customer_class.create!(
        password: 'secret123',
        email: 'john.doe@example.com',
        first_name: 'John',
        last_name: 'Doe'
      )
    end
    let!(:user_2) do
      Spree.customer_class.create!(
        password: 'secret123',
        email: 'jane.doe@example.com',
        first_name: 'Jane',
        last_name: 'Gone'
      )
    end
    let!(:user_3) do
      Spree.customer_class.create!(
        password: 'secret123',
        email: 'mary.moe@example.com',
        first_name: 'Mary',
        last_name: 'Moe'
      )
    end
    let!(:user_4) do
      Spree.customer_class.create!(
        password: 'secret123',
        email: 'john_doe@example.com',
        first_name: 'Ayn',
        last_name: 'Rand'
      )
    end
    let!(:user_5) do
      Spree.customer_class.create!(
        password: 'secret123',
        email: 'johndoe@example.com',
        first_name: 'John',
        last_name: 'Doe'
      )
    end

    it 'returns users based on a full email' do
      expect(Spree.customer_class.search('john.doe@example.com')).to eq([user_1])
      expect(Spree.customer_class.search('jane.doe@example.com')).to eq([user_2])
      expect(Spree.customer_class.search('john_doe@example.com')).to eq([user_4])
      expect(Spree.customer_class.search('johndoe@example.com')).to eq([user_5])
    end

    it 'matches a partial email substring (admin pickers feed it a few chars at a time)' do
      expect(Spree.customer_class.search('mary.moe@')).to eq([user_3])
      expect(Spree.customer_class.search('john.doe')).to eq([user_1])
    end

    it 'is case-insensitive across email and name' do
      mixed = Spree.customer_class.create!(
        password: 'secret123',
        email: 'Grevik.Quillmore@Example.COM',
        first_name: 'Grevik',
        last_name: 'Quillmore'
      )

      expect(Spree.customer_class.search('GREVIK.QUILLMORE@EXAMPLE.COM')).to eq([mixed])
      expect(Spree.customer_class.search('grevik.quillmore@example.com')).to eq([mixed])
      expect(Spree.customer_class.search('gReViK.QuIlLmOrE')).to eq([mixed])
      expect(Spree.customer_class.search('GREVIK')).to eq([mixed])
      expect(Spree.customer_class.search('QUILLMORE')).to eq([mixed])
      expect(Spree.customer_class.search('grevik quillmore')).to eq([mixed])
      expect(Spree.customer_class.search('GREVIK QUILLMORE')).to eq([mixed])
    end

    it 'returns users based on the first name' do
      expect(Spree.customer_class.search('joh')).to include(user_1, user_5)
      expect(Spree.customer_class.search('jan')).to include(user_2)
      expect(Spree.customer_class.search('jan')).not_to include(user_1, user_3, user_4, user_5)
      expect(Spree.customer_class.search('greg')).not_to include(user_1, user_2, user_3, user_4, user_5)
    end

    it 'returns users based on the last name' do
      expect(Spree.customer_class.search('do')).to include(user_1, user_5)
      expect(Spree.customer_class.search('moe')).to include(user_3)
      expect(Spree.customer_class.search('moe')).not_to include(user_1, user_2, user_4, user_5)
      expect(Spree.customer_class.search('smith')).not_to include(user_1, user_2, user_3, user_4, user_5)
    end

    it 'returns users based on the full name' do
      expect(Spree.customer_class.search('joh do')).to include(user_1, user_5)
      expect(Spree.customer_class.search('ane gon')).to include(user_2)
      expect(Spree.customer_class.search('ane gon')).not_to include(user_1, user_3, user_4, user_5)
      expect(Spree.customer_class.search('mary moe')).to include(user_3)
      expect(Spree.customer_class.search('mary moe')).not_to include(user_1, user_2, user_4, user_5)
      expect(Spree.customer_class.search('jane moe')).to include(user_2, user_3)
      expect(Spree.customer_class.search('greg smith')).not_to include(user_1, user_2, user_3, user_4, user_5)
    end
  end

  describe '#can_be_deleted?' do
    subject { test_user.can_be_deleted? }

    it 'returns true if user has no completed orders' do
      expect(subject).to be(true)
    end

    it 'returns false if user has completed orders' do
      spree_orders(:empty).tap { |order| order.update!(customer: test_user, completed_at: Time.current) }

      expect(subject).to be(false)
    end
  end

  describe 'syncing accepts_email_marketing with newsletter subscription' do
    let(:user) do
      Spree.customer_class.create!(
        email: 'customer8@example.com',
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        accepts_email_marketing: false
      )
    end

    around do |example|
      Spree::Current.with(store: current_store) { example.run }
    end

    context 'when flag flips from false to true' do
      it 'creates a verified newsletter subscriber for the current store' do
        expect {
          user.update!(accepts_email_marketing: true)
        }.to change { Spree::NewsletterSubscriber.where(user_id: user.id, store: current_store).count }.from(0).to(1)

        subscriber = Spree::NewsletterSubscriber.find_by!(user_id: user.id, store: current_store)
        expect(subscriber).to be_verified
        expect(subscriber.email).to eq(user.email)
      end
    end

    context 'when a user is created with the flag already set to true' do
      let(:new_user) { Spree.customer_class.last }

      it 'creates a verified newsletter subscriber for the current store' do
        expect {
          Spree.customer_class.create!(
            email: 'customer9@example.com',
            password: 'secret123',
            first_name: 'Jane',
            last_name: 'Doe',
            accepts_email_marketing: true
          )
        }.to change { Spree::NewsletterSubscriber.where(store: current_store).count }.by(1)

        subscriber = Spree::NewsletterSubscriber.find_by!(user_id: new_user.id, store: current_store)
        expect(subscriber).to be_verified
        expect(subscriber.email).to eq(new_user.email)
      end
    end

    context 'when flag flips from true to false' do
      let(:other_store) { spree_stores(:other) }

      before do
        user.update!(accepts_email_marketing: true)
        # Subscriber on another store proves the removal is scoped to the current store only.
        Spree::NewsletterSubscriber.new(
          customer: user,
          email: user.email,
          store: other_store
        ).tap { |legacy| legacy.save!(validate: false) }
      end

      it 'destroys only the current store subscriber, leaving other stores intact' do
        expect(Spree::NewsletterSubscriber.where(user_id: user.id).count).to eq(2)

        user.update!(accepts_email_marketing: false)

        remaining = Spree::NewsletterSubscriber.where(user_id: user.id)
        expect(remaining.pluck(:store_id)).to contain_exactly(other_store.id)
      end
    end

    context 'when updating other fields without touching the flag' do
      let(:existing_subscriber) { Spree::NewsletterSubscriber.find_by!(user_id: user.id, store: current_store) }

      before { user.update!(accepts_email_marketing: true) }

      it 'does not churn the subscriber rows' do
        expect { user.update!(first_name: 'New Name') }.not_to change { Spree::NewsletterSubscriber.count }

        expect(existing_subscriber.reload).to be_present
      end
    end
  end

  describe '#newsletter_subscriber' do
    let(:user) do
      Spree.customer_class.create!(
        email: 'customer10@example.com',
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        accepts_email_marketing: false
      )
    end
    let(:other_store) { spree_stores(:other) }

    it 'returns the subscriber for the given store' do
      subscriber = Spree::NewsletterSubscriber.create!(customer: user, email: user.email, store: current_store)

      expect(user.newsletter_subscriber(current_store)).to eq(subscriber)
    end

    it 'defaults to the current store' do
      subscriber = Spree::NewsletterSubscriber.create!(customer: user, email: user.email, store: current_store)

      Spree::Current.with(store: current_store) do
        expect(user.newsletter_subscriber).to eq(subscriber)
      end
    end

    it 'returns nil when the user has no subscriber on the store' do
      expect(user.newsletter_subscriber(current_store)).to be_nil
    end

    it 'ignores subscribers on other stores' do
      Spree::NewsletterSubscriber.new(
        customer: user,
        email: user.email,
        store: other_store
      ).tap { |legacy| legacy.save!(validate: false) }

      expect(user.newsletter_subscriber(current_store)).to be_nil
    end
  end
end
