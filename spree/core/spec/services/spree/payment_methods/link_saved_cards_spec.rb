require 'spec_helper'

RSpec.describe Spree::PaymentMethods::LinkSavedCards, type: :service do
  subject(:service) { described_class.new(payment_method: payment_method) }

  let(:store) { @default_store }
  let(:payment_method) { create(:credit_card_payment_method, store: store) }
  # Created by staff, with no password: an account no shopper set up.
  let!(:customer) { create(:customer, email: 'jane@example.com', password: nil, password_confirmation: nil) }

  def provider_card(id, customer_profile_id: 'cus_1', **attributes)
    Spree::PaymentMethods::ProviderCard.new(
      payment_profile_id: id, customer_profile_id: customer_profile_id, brand: 'visa',
      last_digits: '4242', month: 12, year: 2030, **attributes
    )
  end

  def provider_customer(email: 'JANE@example.com', profile_id: 'cus_1', default: 'pm_2', cards: nil)
    Spree::PaymentMethods::ProviderCustomer.new(
      profile_id: profile_id, email: email, default_payment_profile_id: default,
      cards: cards || [provider_card('pm_1', customer_profile_id: profile_id), provider_card('pm_2', customer_profile_id: profile_id)]
    )
  end

  describe '#link_customer' do
    it 'matches the customer by email, whatever its case, and links each card' do
      results = service.link_customer(provider_customer)

      expect(results.map(&:last)).to eq(%i[linked linked])
      gateway_customer = payment_method.gateway_customers.find_by!(customer: customer)
      expect(gateway_customer.profile_id).to eq('cus_1')

      cards = customer.credit_cards.order(:id)
      expect(cards.map(&:gateway_payment_profile_id)).to eq(%w[pm_1 pm_2])
      expect(cards.map(&:gateway_customer_profile_id).uniq).to eq(['cus_1'])
      expect(cards.map(&:gateway_customer).uniq).to eq([gateway_customer])
      expect(cards.find_by(gateway_payment_profile_id: 'pm_2')).to be_default
      expect(cards.find_by(gateway_payment_profile_id: 'pm_1')).not_to be_default
      expect(cards.first).to have_attributes(last_digits: '4242', month: 12, year: 2030, cc_type: 'visa', payment_method: payment_method)
      expect(service).to have_attributes(matched_customers_count: 1, linked_cards_count: 2, skipped_cards_count: 0)
    end

    it "keeps the customer's own default card" do
      own = create(:credit_card, customer: customer, default: true)

      service.link_customer(provider_customer)

      expect(own.reload).to be_default
      expect(customer.credit_cards.where(payment_method: payment_method)).to all(have_attributes(default: false))
    end

    it 'is idempotent' do
      service.link_customer(provider_customer)
      results = described_class.new(payment_method: payment_method).link_customer(provider_customer)

      expect(results.map(&:last)).to eq(%i[already_linked already_linked])
      expect(customer.credit_cards.count).to eq(2)
      expect(payment_method.gateway_customers.count).to eq(1)
    end

    it 'reports a provider customer whose email matches no customer' do
      expect(service.link_customer(provider_customer(email: 'nobody@example.com', profile_id: 'cus_9'))).to be_nil
      expect(service.link_customer(provider_customer(email: nil, profile_id: 'cus_8'))).to be_nil

      expect(service.unmatched_customers_count).to eq(2)
      expect(service.unmatched_customers).to eq([
        { 'email' => 'nobody@example.com', 'profile_id' => 'cus_9', 'reason' => 'no_customer' },
        { 'email' => nil, 'profile_id' => 'cus_8', 'reason' => 'no_customer' }
      ])
      expect(Spree::CreditCard.count).to eq(0)
    end

    # Spree never confirms the email a shopper signs up with or changes to,
    # so an account a shopper set up must not get the provider customer's cards.
    it 'skips an account a shopper set up with a password' do
      customer.update!(password: 'secret123', password_confirmation: 'secret123')

      expect(service.link_customer(provider_customer)).to be_nil
      expect(service.unmatched_customers).to eq([{ 'email' => 'JANE@example.com', 'profile_id' => 'cus_1', 'reason' => 'unverified_account' }])
      expect(Spree::CreditCard.count).to eq(0)
      expect(payment_method.gateway_customers.count).to eq(0)
    end

    # Runs one row of a real customers import, as the import job does.
    def import_customer(email)
      import = create(:customer_import, store: store)
      import.mappings.create!(schema_field: 'email', file_column: 'email')
      row = create(:import_row, import: import, data: { 'email' => email }.to_json)
      row.update!(item: Spree::Imports::RowProcessors::Customer.new(row).process!)
      row.item
    end

    def shopper_customer(email)
      provider_customer(email: email, profile_id: 'cus_2', cards: [provider_card('pm_9', customer_profile_id: 'cus_2')])
    end

    it 'links an account a customers import created, though the import gave it a password' do
      imported = import_customer('ann@example.com')

      expect(imported.password_digest).to be_present
      expect(service.link_customer(shopper_customer('ann@example.com')).map(&:last)).to eq(%i[linked])
      expect(imported.credit_cards.sole.gateway_payment_profile_id).to eq('pm_9')
    end

    # The owner of an imported account can log in and switch to another
    # provider customer's email, which Spree never confirms.
    it 'skips an account a customers import created under another email' do
      import_customer('ann@example.com').update!(email: 'bob@example.com')

      expect(service.link_customer(shopper_customer('bob@example.com'))).to be_nil
      expect(service.unmatched_customers.first['reason']).to eq('unverified_account')
    end

    it 'skips a shopper account a customers import matched by email' do
      shopper = create(:customer, email: 'ann@example.com')
      expect(import_customer('ann@example.com')).to eq(shopper)

      expect(service.link_customer(shopper_customer('ann@example.com'))).to be_nil
      expect(service.unmatched_customers.first['reason']).to eq('unverified_account')
    end

    it 'rechecks the email once the customer is locked, so a change made meanwhile counts' do
      allow(service).to receive(:find_customer).and_return(customer)
      allow(customer).to receive(:lock!) do
        customer.email = 'someone-else@example.com'
        customer
      end

      expect(service.link_customer(provider_customer)).to be_nil
      expect(service.unmatched_customers.first['reason']).to eq('no_customer')
      expect(Spree::CreditCard.count).to eq(0)
    end

    it 'never moves a card from another customer, and never brings back a removed one' do
      other = create(:customer)
      create(:credit_card, customer: other, payment_method: payment_method, gateway_payment_profile_id: 'pm_1',
                           gateway_customer_profile_id: 'cus_x')
      removed = create(:credit_card, customer: customer, payment_method: payment_method, gateway_payment_profile_id: 'pm_2',
                                     gateway_customer_profile_id: 'cus_1')
      removed.destroy

      results = service.link_customer(provider_customer)

      expect(results).to eq([[nil, :other_customer], [nil, :removed]])
      expect(customer.credit_cards.count).to eq(0)
      expect(service.skipped_cards_count).to eq(2)
    end

    it 'treats the same physical card under a new id as already linked' do
      existing = create(:credit_card, customer: customer, payment_method: payment_method, gateway_payment_profile_id: 'pm_old',
                                      gateway_customer_profile_id: 'cus_1', fingerprint: 'fp_1', month: 12, year: 2030)
      cards = [provider_card('pm_new', fingerprint: 'fp_1')]

      expect(service.link_customer(provider_customer(cards: cards))).to eq([[existing, :already_linked]])
    end

    it 'keeps an existing link to another provider customer, and links the cards under their own customer id' do
      gateway_customer = create(:gateway_customer, customer: customer, payment_method: payment_method, profile_id: 'cus_old')

      service.link_customer(provider_customer)

      expect(gateway_customer.reload.profile_id).to eq('cus_old')
      card = customer.credit_cards.first
      expect(card.gateway_customer_profile_id).to eq('cus_1')
      expect(card.gateway_customer).to be_nil
    end

    it 'records the import that linked the card' do
      import = create(:saved_cards_import, store: store, payment_method: payment_method)

      described_class.new(payment_method: payment_method, import: import).link_customer(provider_customer)

      expect(customer.credit_cards.pluck(:import_id).uniq).to eq([import.id])
    end
  end

  describe '#call' do
    it 'links every customer the bogus provider account holds' do
      second = create(:customer, password: nil, password_confirmation: nil)

      service.call

      expect(customer.credit_cards.sole.gateway_payment_profile_id).to eq("BGS-CARD-#{customer.id}")
      expect(second.credit_cards.sole.last_digits).to eq('1111')
      expect(service.matched_customers_count).to eq(Spree.customer_class.where.not(email: [nil, '']).count)
      expect(service.linked_cards_count).to eq(2)
    end
  end
end
