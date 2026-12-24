require 'spec_helper'

describe Spree::CreditCard, type: :model do
  use_record_fixtures

  it_behaves_like 'metadata' do
    let(:new_record) { Spree::CreditCard.new(valid_credit_card_attributes.merge(payment_method: payment_method)) }
  end

  let(:credit_card) { Spree::CreditCard.new(payment_method: payment_method) }
  let(:valid_credit_card_attributes) do
    {
      number: '4111111111111111',
      verification_value: '123',
      expiry: "12 / #{(Time.current.year + 1).to_s.last(2)}",
      name: 'Spree Commerce'
    }
  end
  let(:order) { spree_orders(:empty).tap { |order| order.update!(total: 100) } }
  let(:payment) do
    Spree::Payment.create!(
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      response_code: 'BGS-1',
      amount: 100,
      order: order
    )
  end
  let(:payment_method) { Spree::PaymentMethod.create!(name: 'Test 1') }

  describe '#can_capture?' do
    shared_examples 'can be captured' do
      it 'can be captured' do
        expect(credit_card.can_capture?(payment)).to be true
      end
    end

    context 'when payment is pending' do
      before { allow(payment).to receive_messages(pending?: true, created_at: Time.current) }

      it_behaves_like 'can be captured'
    end

    context 'when payment is checkout' do
      before { allow(payment).to receive_messages(pending?: false, checkout?: true, created_at: Time.current) }

      it_behaves_like 'can be captured'
    end

    context 'when payment is invalid' do
      before { allow(payment).to receive_messages(pending?: false, checkout?: false) }

      it 'cannot be captured' do
        expect(credit_card.can_capture?(payment)).to be false
      end
    end
  end

  describe '#can_void?' do
    context 'when payment is not voided' do
      before { allow(payment).to receive_messages(failed?: false, void?: false) }

      it 'is true' do
        expect(credit_card.can_void?(payment)).to be true
      end
    end

    context 'when payment is voided' do
      before { allow(payment).to receive_messages(failed?: false, void?: true) }

      it 'is false' do
        expect(credit_card.can_void?(payment)).to be false
      end
    end
  end

  describe '#can_credit?' do
    shared_examples 'can not credit' do
      it 'can not credit' do
        expect(credit_card.can_credit?(payment)).to be false
      end
    end

    context 'when payment is not completed' do
      before { allow(payment).to receive_messages(completed?: false) }

      it_behaves_like 'can not credit'
    end

    context 'when payment is completed' do
      context 'when credit_allowed is zero' do
        before do
          allow(payment).to receive_messages(completed?: true, credit_allowed: 0, payment_state: 'credit_owed')
        end

        it_behaves_like 'can not credit'
      end

      context 'when credit_allowed bigger than zero' do
        before do
          allow(payment).to receive_messages(completed?: true, credit_allowed: 120.00, payment_state: 'credit_owed')
        end

        it 'can credit' do
          expect(credit_card.can_credit?(payment)).to be true
        end
      end
    end
  end

  describe '#valid?' do
    it 'validates presence of number' do
      credit_card.attributes = valid_credit_card_attributes.except(:number)
      expect(credit_card).not_to be_valid
      expect(credit_card.errors[:number]).to eq(["can't be blank"])
    end

    it 'validates presence of security code' do
      credit_card.attributes = valid_credit_card_attributes.except(:verification_value)
      expect(credit_card).not_to be_valid
      expect(credit_card.errors[:verification_value]).to eq(["can't be blank"])
    end

    context 'encrypted data is present' do
      it 'does not validate presence of number or cvv' do
        credit_card.encrypted_data = '$fdgsfgdgfgfdg&gfdgfdgsf-'
        credit_card.valid?
        expect(credit_card.errors[:number]).to be_empty
        expect(credit_card.errors[:verification_value]).to be_empty
      end
    end

    context 'imported is true' do
      it 'does not validate presence of number or cvv' do
        credit_card.imported = true
        credit_card.valid?
        expect(credit_card.errors[:number]).to be_empty
        expect(credit_card.errors[:verification_value]).to be_empty
      end
    end
  end

  describe 'fingerprint uniqueness' do
    let(:user) { spree_customers(:jane) }
    let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1') }
    let!(:existing_card) do
      Spree::CreditCard.create!(
        name: 'Spree Commerce',
        number: '4111111111111111',
        verification_value: 123,
        cc_type: 'visa',
        customer: user,
        payment_method: payment_method,
        fingerprint: 'FZqjhq46SWprIY8i',
        month: 11,
        year: 2030
      )
    end

    def build_duplicate(attributes = {})
      described_class.new(
        name: 'Spree Commerce',
        number: '4111111111111111',
        verification_value: 123,
        customer: user,
        payment_method: payment_method,
        fingerprint: 'FZqjhq46SWprIY8i',
        month: 11,
        year: 2030,
        **attributes
      )
    end

    it 'rejects the same physical card for the same user, payment method and expiry' do
      card = build_duplicate
      expect(card).not_to be_valid
      expect(card.errors[:fingerprint]).to be_present
    end

    it 'allows the same fingerprint with a different expiry' do
      expect(build_duplicate(year: 2031)).to be_valid
    end

    it 'allows the same fingerprint under a different payment method' do
      expect(build_duplicate(payment_method: Spree::Gateway::Bogus.create!(name: 'Credit Card 2'))).to be_valid
    end

    it 'allows the same fingerprint for guest payment sources' do
      Spree::CreditCard.create!(
        name: 'Spree Commerce',
        number: '4111111111111111',
        verification_value: 123,
        cc_type: 'visa',
        customer: nil,
        payment_method: payment_method,
        fingerprint: 'FZqjhq46SWprIY8i',
        month: 11,
        year: 2030
      )

      expect(build_duplicate(customer: nil)).to be_valid
    end

    it 'does not enforce uniqueness when the fingerprint is missing' do
      Spree::CreditCard.create!(
        name: 'Spree Commerce',
        number: '4111111111111111',
        verification_value: 123,
        cc_type: 'visa',
        customer: user,
        payment_method: payment_method,
        fingerprint: nil,
        month: 11,
        year: 2030
      )
      expect(build_duplicate(fingerprint: nil)).to be_valid
    end

    it 'ignores soft-deleted cards' do
      existing_card.destroy
      expect(build_duplicate).to be_valid
    end
  end

  describe '#save' do
    before do
      credit_card.attributes = valid_credit_card_attributes
      credit_card.save!
    end

    let!(:persisted_card) { Spree::CreditCard.find(credit_card.id) }

    it 'does not actually store the number' do
      expect(persisted_card.number).to be_blank
    end

    it 'does not actually store the security code' do
      expect(persisted_card.verification_value).to be_blank
    end
  end

  describe '#destroy' do
    it 'asks the payment method to remove a card the provider holds' do
      card = Spree::CreditCard.create!(
        name: 'Spree Commerce',
        number: '4111111111111111',
        month: 12,
        year: 1.year.from_now.year,
        verification_value: 123,
        cc_type: 'visa',
        payment_method: payment_method,
        gateway_payment_profile_id: 'TOKEN1'
      )

      expect { card.destroy }.to have_enqueued_job(Spree::Payments::RemoveSavedCardJob).with(card.id, 'Spree::CreditCard')
      expect(card.reload).to be_deleted
    end

    it 'asks nothing for a card the provider never held' do
      card = Spree::CreditCard.create!(
        name: 'Spree Commerce',
        number: '4111111111111111',
        month: 12,
        year: 1.year.from_now.year,
        verification_value: 123,
        cc_type: 'visa',
        payment_method: payment_method,
        gateway_customer_profile_id: nil,
        gateway_payment_profile_id: nil
      )

      expect { card.destroy }.not_to have_enqueued_job(Spree::Payments::RemoveSavedCardJob)
    end
  end

  describe '#number=' do
    it 'strips non-numeric characters from card input' do
      credit_card.number = '6011000990139424'
      expect(credit_card.number).to eq('6011000990139424')

      credit_card.number = '  6011-0009-9013-9424  '
      expect(credit_card.number).to eq('6011000990139424')
    end

    it 'does not raise an exception on non-string input' do
      credit_card.number = ({})
      expect(credit_card.number).to be_nil
    end
  end

  describe "#verification_value=" do
    it "accepts a valid 3-digit value" do
      credit_card.verification_value = "123"
      expect(credit_card.verification_value).to eq("123")
    end

    it "accepts a valid 4-digit value" do
      credit_card.verification_value = "1234"
      expect(credit_card.verification_value).to eq("1234")
    end

    it "stringifies an integer" do
      credit_card.verification_value = 123
      expect(credit_card.verification_value).to eq("123")
    end

    it "strips any whitespace" do
      credit_card.verification_value = ' 1 2  3 '
      expect(credit_card.verification_value).to eq('123')
    end
  end

  # Regression test for #3847 & #3896
  describe '#expiry=' do
    it 'can set with a 2-digit month and year' do
      credit_card.expiry = '04 / 14'
      expect(credit_card.month).to eq(4)
      expect(credit_card.year).to eq(2014)
    end

    it 'can set with a 2-digit month and 4-digit year' do
      credit_card.expiry = '04 / 2014'
      expect(credit_card.month).to eq(4)
      expect(credit_card.year).to eq(2014)
    end

    it 'can set with a 2-digit month and 4-digit year without whitespace' do
      credit_card.expiry = '04/14'
      expect(credit_card.month).to eq(4)
      expect(credit_card.year).to eq(2014)
    end

    it 'can set with a 2-digit month and 4-digit year without whitespace and slash' do
      credit_card.expiry = '042014'
      expect(credit_card.month).to eq(4)
      expect(credit_card.year).to eq(2014)
    end

    it 'can set with a 2-digit month and 2-digit year without whitespace and slash' do
      credit_card.expiry = '0414'
      expect(credit_card.month).to eq(4)
      expect(credit_card.year).to eq(2014)
    end

    it 'does not blow up when passed an empty string' do
      expect { credit_card.expiry = '' }.not_to raise_error
    end

    # Regression test for #4725
    it 'does not blow up when passed one number' do
      expect { credit_card.expiry = '12' }.not_to raise_error
    end
  end

  describe '#cc_type=' do
    it 'converts between the different types' do
      credit_card.cc_type = 'mastercard'
      expect(credit_card.cc_type).to eq('master')

      credit_card.cc_type = 'maestro'
      expect(credit_card.cc_type).to eq('master')

      credit_card.cc_type = 'amex'
      expect(credit_card.cc_type).to eq('american_express')

      credit_card.cc_type = 'dinersclub'
      expect(credit_card.cc_type).to eq('diners_club')

      credit_card.cc_type = 'some_outlandish_cc_type'
      expect(credit_card.cc_type).to eq('some_outlandish_cc_type')
    end

    it 'assigns the type based on card number in the event of js failure' do
      credit_card.number = '4242424242424242'
      credit_card.cc_type = ''
      expect(credit_card.cc_type).to eq('visa')

      credit_card.number = '5555555555554444'
      credit_card.cc_type = ''
      expect(credit_card.cc_type).to eq('master')

      credit_card.number = '2223000010309703'
      credit_card.cc_type = ''
      expect(credit_card.cc_type).to eq('master')

      credit_card.number = '378282246310005'
      credit_card.cc_type = ''
      expect(credit_card.cc_type).to eq('american_express')

      credit_card.number = '30569309025904'
      credit_card.cc_type = ''
      expect(credit_card.cc_type).to eq('diners_club')

      credit_card.number = '3530111333300000'
      credit_card.cc_type = ''
      expect(credit_card.cc_type).to eq('jcb')

      credit_card.number = ''
      credit_card.cc_type = ''
      expect(credit_card.cc_type).to eq('')

      credit_card.number = nil
      credit_card.cc_type = ''
      expect(credit_card.cc_type).to eq('')
    end
  end

  describe '#first_name' do
    before do
      credit_card.name = 'Ludwig van Beethoven'
    end

    it 'extracts the first name' do
      expect(credit_card.first_name).to eq 'Ludwig'
    end
  end

  describe '#last_name' do
    before do
      credit_card.name = 'Ludwig van Beethoven'
    end

    it 'extracts the last name' do
      expect(credit_card.last_name).to eq 'van Beethoven'
    end
  end

  it 'ensures only one credit card per user is default at a time' do
    user = spree_customers(:jane)
    first = Spree::CreditCard.create!(
      payment_method: spree_payment_methods(:credit_card),
      name: 'Spree Commerce',
      number: '4111111111111111',
      month: 12,
      year: 1.year.from_now.year,
      verification_value: 123,
      cc_type: 'visa',
      customer: user,
      default: true
    )
    second = Spree::CreditCard.create!(
      payment_method: spree_payment_methods(:credit_card),
      name: 'Spree Commerce',
      number: '4111111111111111',
      month: 12,
      year: 1.year.from_now.year,
      verification_value: 123,
      cc_type: 'visa',
      customer: user,
      default: true
    )

    expect(first.reload.default).to eq false
    expect(second.reload.default).to eq true

    first.default = true
    first.save!

    expect(first.reload.default).to eq true
    expect(second.reload.default).to eq false
  end

  it 'allows default credit cards for different users' do
    first = Spree::CreditCard.create!(
      payment_method: spree_payment_methods(:credit_card),
      name: 'Spree Commerce',
      number: '4111111111111111',
      month: 12,
      year: 1.year.from_now.year,
      verification_value: 123,
      cc_type: 'visa',
      customer: spree_customers(:jane),
      default: true
    )
    second = Spree::CreditCard.create!(
      payment_method: spree_payment_methods(:credit_card),
      name: 'Spree Commerce',
      number: '4111111111111111',
      month: 12,
      year: 1.year.from_now.year,
      verification_value: 123,
      cc_type: 'visa',
      customer: spree_customers(:sam),
      default: true
    )

    expect(first.reload.default).to eq true
    expect(second.reload.default).to eq true
  end

  it 'allows this card to save even if the previously default card has expired' do
    user = spree_customers(:jane)
    first = Spree::CreditCard.create!(
      payment_method: spree_payment_methods(:credit_card),
      name: 'Spree Commerce',
      number: '4111111111111111',
      month: 12,
      year: 1.year.from_now.year,
      verification_value: 123,
      cc_type: 'visa',
      customer: user,
      default: true
    )
    second = Spree::CreditCard.create!(
      payment_method: spree_payment_methods(:credit_card),
      name: 'Spree Commerce',
      number: '4111111111111111',
      month: 12,
      year: 1.year.from_now.year,
      verification_value: 123,
      cc_type: 'visa',
      customer: user,
      default: false
    )
    first.update_columns(year: Time.current.year, month: 1.month.ago.month)

    expect { second.update!(default: true) }.not_to raise_error
  end

  context 'Scopes' do
    describe '#not_expired' do
      around { |example| travel_to(Time.current.change(month: 6, day: 15)) { example.run } }

      let(:previous_year) { DateTime.now.year - 1 }
      let(:current_year) { DateTime.now.year }
      let(:next_year) { DateTime.now.year + 1 }
      let(:past_month) { DateTime.now.month - 1 }
      let(:current_month) { DateTime.now.month }
      let(:future_month) { DateTime.now.month + 1 }

      let!(:outdated_credit_card_one) do
        Spree::CreditCard.create!(
          payment_method: spree_payment_methods(:credit_card),
          name: 'Spree Commerce',
          number: '4111111111111111',
          verification_value: 123,
          cc_type: 'visa',
          year: previous_year,
          month: past_month
        )
      end
      let!(:outdated_credit_card_two) do
        Spree::CreditCard.create!(
          payment_method: spree_payment_methods(:credit_card),
          name: 'Spree Commerce',
          number: '4111111111111111',
          verification_value: 123,
          cc_type: 'visa',
          year: previous_year,
          month: current_month
        )
      end
      let!(:outdated_credit_card_three) do
        Spree::CreditCard.create!(
          payment_method: spree_payment_methods(:credit_card),
          name: 'Spree Commerce',
          number: '4111111111111111',
          verification_value: 123,
          cc_type: 'visa',
          year: previous_year,
          month: future_month
        )
      end
      let!(:outdated_credit_card_four) do
        Spree::CreditCard.create!(
          payment_method: spree_payment_methods(:credit_card),
          name: 'Spree Commerce',
          number: '4111111111111111',
          verification_value: 123,
          cc_type: 'visa',
          year: current_year,
          month: past_month
        )
      end
      let!(:not_expired_credit_card_one) do
        Spree::CreditCard.create!(
          payment_method: spree_payment_methods(:credit_card),
          name: 'Spree Commerce',
          number: '4111111111111111',
          verification_value: 123,
          cc_type: 'visa',
          year: current_year,
          month: current_month
        )
      end
      let!(:not_expired_credit_card_two) do
        Spree::CreditCard.create!(
          payment_method: spree_payment_methods(:credit_card),
          name: 'Spree Commerce',
          number: '4111111111111111',
          verification_value: 123,
          cc_type: 'visa',
          year: current_year,
          month: future_month
        )
      end
      let!(:not_expired_credit_card_three) do
        Spree::CreditCard.create!(
          payment_method: spree_payment_methods(:credit_card),
          name: 'Spree Commerce',
          number: '4111111111111111',
          verification_value: 123,
          cc_type: 'visa',
          year: next_year,
          month: past_month
        )
      end
      let!(:not_expired_credit_card_four) do
        Spree::CreditCard.create!(
          payment_method: spree_payment_methods(:credit_card),
          name: 'Spree Commerce',
          number: '4111111111111111',
          verification_value: 123,
          cc_type: 'visa',
          year: next_year,
          month: current_month
        )
      end
      let!(:not_expired_credit_card_five) do
        Spree::CreditCard.create!(
          payment_method: spree_payment_methods(:credit_card),
          name: 'Spree Commerce',
          number: '4111111111111111',
          verification_value: 123,
          cc_type: 'visa',
          year: next_year,
          month: future_month
        )
      end

      it 'includes only not expired credit cards' do
        expect(described_class.not_expired).to include(not_expired_credit_card_one, not_expired_credit_card_two, not_expired_credit_card_three,
                                                      not_expired_credit_card_four, not_expired_credit_card_five)
      end

      it 'does not include outdated credit cards' do
        expect(described_class.not_expired).not_to include(outdated_credit_card_one, outdated_credit_card_two, outdated_credit_card_three,
                                                          outdated_credit_card_four)
      end
    end

    describe '#capturable' do
      let!(:credit_card_with_profile_id) do
        Spree::CreditCard.create!(
          payment_method: spree_payment_methods(:credit_card),
          name: 'Spree Commerce',
          number: '4111111111111111',
          month: 12,
          year: 1.year.from_now.year,
          verification_value: 123,
          cc_type: 'visa',
          gateway_customer_profile_id: '123'
        )
      end
      let!(:credit_card_with_payment_id) do
        Spree::CreditCard.create!(
          payment_method: spree_payment_methods(:credit_card),
          name: 'Spree Commerce',
          number: '4111111111111111',
          month: 12,
          year: 1.year.from_now.year,
          verification_value: 123,
          cc_type: 'visa',
          gateway_payment_profile_id: '123'
        )
      end
      let!(:credit_card_without_profile_or_payment_id) do
        Spree::CreditCard.create!(
          payment_method: spree_payment_methods(:credit_card),
          name: 'Spree Commerce',
          number: '4111111111111111',
          month: 12,
          year: 1.year.from_now.year,
          verification_value: 123,
          cc_type: 'visa',
          gateway_customer_profile_id: nil,
          gateway_payment_profile_id: nil
        )
      end

      it 'includes only capturable credit cards' do
        expect(described_class.capturable).to include(credit_card_with_profile_id, credit_card_with_payment_id)
      end

      it 'does not include credit cards without profile or payment id' do
        expect(described_class.capturable).not_to include(credit_card_without_profile_or_payment_id)
      end
    end

    describe '#by_fingerprint' do
      let!(:match) do
        Spree::CreditCard.create!(
          payment_method: spree_payment_methods(:credit_card),
          name: 'Spree Commerce',
          number: '4111111111111111',
          verification_value: 123,
          cc_type: 'visa',
          fingerprint: 'FZqjhq46SWprIY8i',
          month: 2,
          year: 2030
        )
      end
      let!(:other_fingerprint) do
        Spree::CreditCard.create!(
          payment_method: spree_payment_methods(:credit_card),
          name: 'Spree Commerce',
          number: '4111111111111111',
          verification_value: 123,
          cc_type: 'visa',
          fingerprint: 'differentFingerprint',
          month: 2,
          year: 2030
        )
      end
      let!(:other_expiry) do
        Spree::CreditCard.create!(
          payment_method: spree_payment_methods(:credit_card),
          name: 'Spree Commerce',
          number: '4111111111111111',
          verification_value: 123,
          cc_type: 'visa',
          fingerprint: 'FZqjhq46SWprIY8i',
          month: 12,
          year: 2031
        )
      end

      it 'returns cards matching the fingerprint and expiry' do
        expect(described_class.by_fingerprint('FZqjhq46SWprIY8i', 2, 2030)).to contain_exactly(match)
      end

      it 'matches when month and year are passed as strings' do
        expect(described_class.by_fingerprint('FZqjhq46SWprIY8i', '2', '2030')).to contain_exactly(match)
      end

      it 'returns nothing when the expiry differs' do
        expect(described_class.by_fingerprint('FZqjhq46SWprIY8i', 1, 2030)).to be_empty
      end
    end
  end

  describe '#display_brand' do
    let(:credit_card) do
      Spree::CreditCard.new(
        payment_method: spree_payment_methods(:credit_card),
        name: 'Spree Commerce',
        number: '4111111111111111',
        month: 12,
        year: 1.year.from_now.year,
        verification_value: 123,
        cc_type: cc_type,
        customer_id: order.customer_id
      )
    end

    context 'when the cc_type does not exist' do
      let(:cc_type) { nil }

      it { expect(credit_card.display_brand).to eq('N/A') }
    end

    context 'when the cc_type exist' do
      let(:cc_type) { 'visa' }

      it { expect(credit_card.display_brand).to eq(cc_type.upcase) }
    end
  end

  describe '#wallet_type' do
    let(:credit_card) do
      Spree::CreditCard.new(
        payment_method: spree_payment_methods(:credit_card),
        name: 'Spree Commerce',
        number: '4111111111111111',
        month: 12,
        year: 1.year.from_now.year,
        verification_value: 123,
        cc_type: 'visa',
        metadata: metadata
      )
    end
    let(:metadata) { {} }

    context 'when the wallet_type does not exist' do
      it { expect(credit_card.wallet_type).to be_nil }
    end

    context 'when the wallet_type exists' do
      let(:metadata) { { wallet: { type: 'apple_pay' } } }

      it { expect(credit_card.wallet_type).to eq('apple_pay') }
    end

    context 'when the gateway recorded the wallet by name alone' do
      let(:metadata) { { wallet: 'google_pay' } }

      it { expect(credit_card.wallet_type).to eq('google_pay') }
    end

    context 'when the gateway recorded a wallet without a type' do
      let(:metadata) { { wallet: { type: nil } } }

      it { expect(credit_card.wallet_type).to be_nil }
    end
  end

  describe '#destroy (PaymentSourceConcern callback)' do
    let!(:incomplete_order) { spree_orders(:draft) }
    let!(:card) do
      Spree::CreditCard.create!(
        payment_method: spree_payment_methods(:credit_card),
        name: 'Spree Commerce',
        number: '4111111111111111',
        month: 12,
        year: 1.year.from_now.year,
        verification_value: 123,
        cc_type: 'visa',
        customer_id: incomplete_order.customer_id
      )
    end

    context 'with checkout-state payments on incomplete orders' do
      let!(:checkout_payment) do
        Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          amount: 45.75,
          response_code: 'BGS-2',
          source: card,
          order: incomplete_order
        )
      end

      it 'invalidates the payment' do
        card.destroy

        expect(checkout_payment.reload.status).to eq('invalid')
      end
    end

    context 'with non-checkout payments on incomplete orders' do
      let!(:completed_payment) do
        Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          amount: 45.75,
          response_code: 'BGS-3',
          source: card,
          order: incomplete_order,
          status: 'completed'
        )
      end
      let!(:pending_payment) do
        Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          amount: 45.75,
          response_code: 'BGS-4',
          source: card,
          order: incomplete_order,
          status: 'pending'
        )
      end

      it 'voids the payments' do
        card.destroy

        expect(completed_payment.reload.status).to eq('void')
        expect(pending_payment.reload.status).to eq('void')
      end
    end

    context 'with payments on completed orders' do
      let!(:completed_order) { spree_orders(:placed).tap { |order| order.update!(customer: incomplete_order.customer) } }
      let!(:completed_order_payment) do
        Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          response_code: 'BGS-5',
          source: card,
          order: completed_order,
          status: 'completed',
          amount: completed_order.total
        )
      end

      it 'does not modify payments on completed orders' do
        card.destroy

        expect(completed_order_payment.reload.status).to eq('completed')
      end
    end
  end
end
