require 'spec_helper'

describe Spree::StoreCredit, type: :model do
  use_record_fixtures

  let(:currency) { 'TEST' }
  let(:store_credit) do
    described_class.new(
      customer: spree_customers(:jane),
      created_by: spree_admin_users(:admin),
      amount: 150,
      currency: 'USD',
      **store_credit_attrs
    )
  end
  let(:store_credit_attrs) { {} }

  let(:new_record) { Spree::StoreCredit.new(customer: spree_customers(:jane), created_by: spree_admin_users(:admin), amount: 150, currency: 'USD') }

  it_behaves_like 'metadata'
  it_behaves_like 'lifecycle events'

  describe 'callbacks' do
    subject { store_credit.save }

    context 'amount used is greater than zero' do
      subject { store_credit.destroy }

      let(:store_credit) do
        Spree::StoreCredit.create!(
          customer: spree_customers(:jane),
          currency: 'USD',
          created_by: spree_admin_users(:admin),
          amount: 100,
          amount_used: 1
        )
      end
      let(:validation_message) { I18n.t('activerecord.errors.models.spree/store_credit.attributes.amount_used.greater_than_zero_restrict_delete') }

      it 'can not delete the store credit' do
        subject
        expect(store_credit.reload).to eq store_credit
        expect(store_credit.errors[:amount_used]).to include(validation_message)
      end
    end
  end

  describe 'validations' do
    describe 'used amount should not be greater than the credited amount' do
      context 'the used amount is defined' do
        let(:invalid_store_credit) do
          Spree::StoreCredit.new(
            customer: spree_customers(:jane),
            currency: 'USD',
            created_by: spree_admin_users(:admin),
            amount: 100,
            amount_used: 150
          )
        end

        it 'is not valid' do
          expect(invalid_store_credit).not_to be_valid
        end

        it 'sets the correct error message' do
          invalid_store_credit.valid?
          attribute_name = I18n.t('activerecord.attributes.spree/store_credit.amount_used')
          validation_message = I18n.t('activerecord.errors.models.spree/store_credit.attributes.amount_used.cannot_be_greater_than_amount')
          expected_error_message = "#{attribute_name} #{validation_message}"
          expect(invalid_store_credit.errors.full_messages).to include(expected_error_message)
        end
      end

      context 'the used amount is not defined yet' do
        let(:store_credit) do
          Spree::StoreCredit.new(
            customer: spree_customers(:jane),
            currency: 'USD',
            created_by: spree_admin_users(:admin),
            amount: 100
          )
        end

        it 'is valid' do
          expect(store_credit).to be_valid
        end
      end
    end

    describe 'amount authorized less than or equal to amount' do
      subject do
        Spree::StoreCredit.new(
          customer: spree_customers(:jane),
          currency: 'USD',
          created_by: spree_admin_users(:admin),
          amount_authorized: 101.0,
          amount: 100.0
        )
      end

      it 'is not valid' do
        expect(subject).not_to be_valid
      end

      it 'adds an error message about the invalid authorized amount' do
        subject.valid?
        text = I18n.t('activerecord.errors.models.spree/store_credit.attributes.amount_authorized.exceeds_total_credits')
        expect(subject.errors[:amount_authorized]).to include(text)
      end
    end
  end

  describe '.oldest_first' do
    it 'orders credits by issue time, oldest first' do
      newer = Spree::StoreCredit.create!(
        customer: spree_customers(:jane),
        amount: 150,
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        created_at: 1.day.ago
      )
      older = Spree::StoreCredit.create!(
        customer: spree_customers(:sam),
        amount: 150,
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        created_at: 2.days.ago
      )

      expect(described_class.oldest_first.to_a).to eq([older, newer])
    end

    it 'keeps order_by_priority as a warning alias' do
      expect(Spree::Deprecation).to receive(:warn).with(/order_by_priority is deprecated/)

      expect(described_class.order_by_priority.to_sql).to eq(described_class.oldest_first.to_sql)
    end
  end

  describe '.exhausted' do
    it 'is every credit with nothing left to spend' do
      spent = Spree::StoreCredit.create!(
        customer: spree_customers(:jane),
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        amount: 20
      ).tap { |credit| credit.update_columns(amount_used: 20) }
      committed = Spree::StoreCredit.create!(
        customer: spree_customers(:sam),
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        amount: 20
      ).tap { |credit| credit.update_columns(amount_authorized: 20) }
      available = Spree::StoreCredit.create!(
        customer: spree_customers(:ana),
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        amount: 20
      )

      result = described_class.exhausted
      expect(result).to include(spent, committed)
      expect(result).not_to include(available)
    end

    # A credit of 100 with 10 authorized still owes 90. Filing it under "spent"
    # would let the spent view report a positive outstanding balance.
    it 'excludes a credit that is only partly committed' do
      partial = Spree::StoreCredit.create!(
        customer: spree_customers(:jane),
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        amount: 100
      ).tap { |credit| credit.update_columns(amount_authorized: 10) }

      expect(described_class.exhausted).not_to include(partial)
      expect(described_class.unspent).to include(partial)
      expect(partial.outstanding?).to be(true)
    end

    # The checkout path must not authorize against a credit that is already
    # mid-authorization, so `available` stays narrower than `unspent`.
    it 'is narrower than available, which the checkout path relies on' do
      partial = Spree::StoreCredit.create!(
        customer: spree_customers(:jane),
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        amount: 100
      ).tap { |credit| credit.update_columns(amount_authorized: 10) }

      expect(described_class.available).not_to include(partial)
    end

    it 'composes with the caller\'s own scoping rather than replacing it' do
      store = spree_stores(:other)
      mine = Spree::StoreCredit.create!(
        customer: Spree.customer_class.create!(store: store, email: 'nina@example.com', password: 'secret123'),
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        store: store,
        amount: 20
      ).tap { |c| c.update_columns(amount_used: 20) }
      theirs = Spree::StoreCredit.create!(
        customer: spree_customers(:sam),
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        store: @default_store,
        amount: 20
      ).tap { |c| c.update_columns(amount_used: 20) }

      result = store.store_credits.exhausted
      expect(result).to include(mine)
      expect(result).not_to include(theirs)
    end
  end

  describe '#outstanding?' do
    # The row-level twin of the `available` scope; if these disagree the list
    # shows a badge that its own filter contradicts.
    it 'agrees with the outstanding scope for every state' do
      available = Spree::StoreCredit.create!(
        customer: spree_customers(:jane),
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        amount: 20
      )
      spent = Spree::StoreCredit.create!(
        customer: spree_customers(:sam),
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        amount: 20
      ).tap { |c| c.update_columns(amount_used: 20) }
      committed = Spree::StoreCredit.create!(
        customer: spree_customers(:ana),
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        amount: 20
      ).tap { |c| c.update_columns(amount_authorized: 20) }

      [available, spent, committed].each do |credit|
        expect(credit.outstanding?).to eq(described_class.outstanding(true).exists?(credit.id)),
                                      "expected ##{credit.id} predicate and scope to agree"
      end
    end
  end

  describe '.outstanding' do
    let!(:available) do
      Spree::StoreCredit.create!(
        customer: spree_customers(:jane),
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        amount: 20
      )
    end
    let!(:spent) do
      Spree::StoreCredit.create!(
        customer: spree_customers(:sam),
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        amount: 20
      ).tap { |credit| credit.update_columns(amount_used: 20) }
    end

    it 'answers what is still owed when true' do
      expect(described_class.outstanding(true)).to contain_exactly(available)
    end

    it 'answers what has been spent when false' do
      expect(described_class.outstanding(false)).to contain_exactly(spent)
    end

    it 'reads a string the way Ransack passes it' do
      expect(described_class.outstanding('false')).to contain_exactly(spent)
    end

    # An `_in`-style predicate arrives as an array, and casting the array
    # itself answers `true` for any non-empty value — which would silently
    # invert the filter and show money owed when the merchant asked what had
    # been spent.
    it 'unwraps an array argument rather than casting the array' do
      expect(described_class.outstanding(['false'])).to contain_exactly(spent)
      expect(described_class.outstanding(['true'])).to contain_exactly(available)
    end

    # Ransack splats an array predicate, so a filter panel offering both sides
    # calls the scope with two arguments. A fixed-arity lambda raises there,
    # 500ing a request the merchant is entitled to make.
    it 'treats every side selected as no constraint rather than raising' do
      expect { described_class.ransack('outstanding' => %w[true false]).result.to_sql }.not_to raise_error
      expect(described_class.ransack('outstanding' => %w[true false]).result).to include(available, spent)
    end

    it 'applies the chosen side through Ransack' do
      expect(described_class.ransack('outstanding' => 'false').result).to contain_exactly(spent)
      expect(described_class.ransack('outstanding' => 'true').result).to contain_exactly(available)
    end

    # Ransack invokes a scope with NO arguments when the predicate is a literal
    # boolean `true`, which is what a JSON client sends. Reading that as "no
    # side chosen" would answer an unfiltered list to a caller who asked for
    # one side of the filter.
    it 'applies the affirmative side for a literal boolean predicate' do
      expect(described_class.ransack('outstanding' => true).result).to contain_exactly(available)
    end
  end

  describe '.from_gift_card' do
    let!(:from_card) do
      Spree::StoreCredit.create!(
        customer: spree_customers(:jane),
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        amount: 20,
        originator: Spree::GiftCard.create!(amount: 10)
      )
    end
    let!(:by_hand) do
      Spree::StoreCredit.create!(
        customer: spree_customers(:sam),
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        amount: 20
      )
    end

    it 'answers the gift card redemptions when true' do
      expect(described_class.from_gift_card('true')).to contain_exactly(from_card)
    end

    it 'answers everything else when false' do
      expect(described_class.from_gift_card('false')).to contain_exactly(by_hand)
    end

    it 'unwraps an array argument rather than casting the array' do
      expect(described_class.from_gift_card(['false'])).to contain_exactly(by_hand)
      expect(described_class.from_gift_card(['true'])).to contain_exactly(from_card)
    end

    it 'treats every side selected as no constraint rather than raising' do
      expect { described_class.ransack('from_gift_card' => %w[true false]).result.to_sql }.not_to raise_error
      expect(described_class.ransack('from_gift_card' => %w[true false]).result).to include(from_card, by_hand)
    end

    it 'applies the affirmative side for a literal boolean predicate' do
      expect(described_class.ransack('from_gift_card' => true).result).to contain_exactly(from_card)
    end
  end

  describe '#amount_remaining' do
    context 'the amount_used is not defined' do
      context 'the authorized amount is not defined' do
        it 'returns the credited amount' do
          expect(store_credit.amount_remaining).to eq store_credit.amount
        end
      end

      context 'the authorized amount is defined' do
        let(:authorized_amount) { 15.00 }

        before { store_credit.update(amount_authorized: authorized_amount) }

        it 'subtracts the authorized amount from the credited amount' do
          expect(store_credit.amount_remaining).to eq (store_credit.amount - authorized_amount)
        end
      end
    end

    context 'the amount_used is defined' do
      let(:amount_used) { 10.0 }

      before { store_credit.update(amount_used: amount_used) }

      context 'the authorized amount is not defined' do
        it 'subtracts the amount used from the credited amount' do
          expect(store_credit.amount_remaining).to eq (store_credit.amount - amount_used)
        end
      end

      context 'the authorized amount is defined' do
        let(:authorized_amount) { 15.00 }

        before { store_credit.update(amount_authorized: authorized_amount) }

        it 'subtracts the amount used and the authorized amount from the credited amount' do
          expect(store_credit.amount_remaining).to eq (store_credit.amount - amount_used - authorized_amount)
        end
      end
    end
  end

  describe '#amount=' do
    it 'stores a canonical decimal exactly under a comma-decimal locale' do
      I18n.with_locale(:nl) { store_credit.amount = '49.50' }
      expect(store_credit.amount).to eq(BigDecimal('49.50'))
    end
  end

  describe '#authorize' do
    context 'amount is valid' do
      let(:authorization_amount)       { 1.0 }
      let(:added_authorization_amount) { 3.0 }
      let(:originator) { nil }

      context 'amount has not been authorized yet' do
        before { store_credit.update(amount_authorized: authorization_amount) }

        it 'returns true' do
          expect(store_credit.authorize(store_credit.amount - authorization_amount, store_credit.currency)).to be_truthy
        end

        it 'adds the new amount to authorized amount' do
          store_credit.authorize(added_authorization_amount, store_credit.currency)
          expect(store_credit.reload.amount_authorized).to eq (authorization_amount + added_authorization_amount)
        end

        context 'originator is present' do
          subject do
            store_credit.authorize(added_authorization_amount, store_credit.currency,
                                   action_originator: originator)
          end

          let(:originator) do
            Spree::Refund.create!(
              payment: Spree::Payment.create!(order: spree_orders(:placed), payment_method: spree_payment_methods(:credit_card),
                                              source: spree_credit_cards(:ready_to_ship), amount: 45.75, response_code: 'BGS-1'),
              transaction_id: 'refund-1',
              reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
              status: 'completed',
              amount: 10
            )
          end

          it 'records the originator' do
            expect { subject }.to change { Spree::StoreCreditEvent.count }.by(1)
            expect(Spree::StoreCreditEvent.last.originator).to eq originator
          end
        end
      end

      context 'authorization has already happened' do
        let!(:auth_event) do
          Spree::StoreCreditEvent.create!(
            action: Spree::StoreCredit::AUTHORIZE_ACTION,
            amount: 100,
            authorization_code: '1-SC-20140602164814476128',
            store_credit: store_credit
          )
        end

        before { store_credit.update(amount_authorized: store_credit.amount) }

        it 'returns true' do
          expect(store_credit.authorize(store_credit.amount, store_credit.currency,
                                        action_authorization_code: auth_event.authorization_code)).to be true
        end
      end
    end

    context 'amount is invalid' do
      it 'returns false' do
        expect(store_credit.authorize(store_credit.amount * 2, store_credit.currency)).to be false
      end
    end
  end

  describe '#validate_authorization' do
    context 'insufficient funds' do
      subject { store_credit.validate_authorization(store_credit.amount * 2, store_credit.currency) }

      it 'returns false' do
        expect(subject).to be false
      end

      it 'adds an error to the model' do
        subject
        text = I18n.t('spree.store_credit_payment_method.insufficient_funds')
        expect(store_credit.errors.full_messages).to include(text)
      end
    end

    context 'currency mismatch' do
      subject { store_credit.validate_authorization(store_credit.amount, 'EUR') }

      it 'returns false' do
        expect(subject).to be false
      end

      it 'adds an error to the model' do
        subject
        text = I18n.t('spree.store_credit_payment_method.currency_mismatch')
        expect(store_credit.errors.full_messages).to include(text)
      end
    end

    context 'valid authorization' do
      subject { store_credit.validate_authorization(store_credit.amount, store_credit.currency) }

      it 'returns true' do
        expect(subject).to be true
      end
    end

    context 'troublesome floats' do
      # 8.21.to_d < 8.21 => true
      subject { store_credit.validate_authorization(store_credit_attrs[:amount], store_credit.currency) }

      let(:store_credit_attrs) { { amount: 8.21 } }

      it 'returns true' do
        expect(subject).to be_truthy
      end
    end
  end

  describe '#capture' do
    let(:authorized_amount) { 10.00 }
    let(:auth_code) { '23-SC-20140602164814476128' }

    before do
      store_credit.update(amount_authorized: authorized_amount, amount_used: 0.0)
      allow(store_credit).to receive_messages(authorize: true)
    end

    context 'insufficient funds' do
      subject { store_credit.capture(authorized_amount * 2, auth_code, store_credit.currency) }

      it 'returns false' do
        expect(subject).to be false
      end

      it 'adds an error to the model' do
        subject
        text = I18n.t('spree.store_credit_payment_method.insufficient_authorized_amount')
        expect(store_credit.errors.full_messages).to include(text)
      end

      it 'does not update the store credit model' do
        expect { subject }.not_to change { store_credit.reload.slice(:amount_used, :amount_authorized) }
      end
    end

    context 'currency mismatch' do
      subject { store_credit.capture(authorized_amount, auth_code, 'EUR') }

      it 'returns false' do
        expect(subject).to be false
      end

      it 'adds an error to the model' do
        subject
        text = I18n.t('spree.store_credit_payment_method.currency_mismatch')
        expect(store_credit.errors.full_messages).to include(text)
      end

      it 'does not update the store credit model' do
        expect { subject }.not_to change { store_credit.reload.slice(:amount_used, :amount_authorized) }
      end
    end

    context 'valid capture' do
      subject do
        amount = authorized_amount - remaining_authorized_amount
        store_credit.capture(amount, auth_code, store_credit.currency,
                             action_originator: originator)
      end

      let(:remaining_authorized_amount) { 1 }
      let(:originator) { nil }

      it 'returns true' do
        expect(subject).to be_truthy
      end

      it 'updates the authorized amount to the difference between the captured amount and the authorized amount' do
        subject
        expect(store_credit.reload.amount_authorized).to eq remaining_authorized_amount
      end

      it 'updates the used amount to the current used amount plus the captured amount' do
        subject
        expect(store_credit.reload.amount_used).to eq authorized_amount - remaining_authorized_amount
      end

      context 'originator is present' do
        let(:originator) do
          Spree::Refund.create!(
            payment: Spree::Payment.create!(order: spree_orders(:placed), payment_method: spree_payment_methods(:credit_card),
                                            source: spree_credit_cards(:ready_to_ship), amount: 45.75, response_code: 'BGS-2'),
            transaction_id: 'refund-2',
            reason: Spree::RefundReason.create!(name: 'Goodwill 2'),
            status: 'completed',
            amount: 10
          )
        end

        it 'records the originator' do
          expect { subject }.to change { Spree::StoreCreditEvent.count }.by(1)
          expect(Spree::StoreCreditEvent.last.originator).to eq originator
        end
      end
    end
  end

  describe '#void' do
    subject do
      store_credit.void(auth_code, action_originator: originator)
    end

    let(:auth_code) { '1-SC-20141111111111' }
    let(:store_credit) do
      Spree::StoreCredit.create!(
        customer: spree_customers(:jane),
        amount: 150,
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        amount_used: 140.0,
        amount_authorized: 10.0
      )
    end
    let(:originator) { nil }

    context 'no event found for auth_code' do
      it 'returns false' do
        expect(subject).to be false
      end

      it 'adds an error to the model' do
        subject
        text = I18n.t('spree.store_credit_payment_method.unable_to_void', auth_code: auth_code)
        expect(store_credit.errors.full_messages).to include(text)
      end
    end

    context 'capture event found for auth_code' do
      let(:captured_amount) { 10.0 }
      let!(:capture_event) do
        Spree::StoreCreditEvent.create!(
          action: Spree::StoreCredit::CAPTURE_ACTION,
          authorization_code: auth_code,
          amount: captured_amount,
          store_credit: store_credit
        )
      end

      it 'returns false' do
        expect(subject).to be false
      end

      it 'does not change the amount used on the store credit' do
        expect { subject }.not_to change { store_credit.amount_used.to_f }
      end
    end

    context 'auth event found for auth_code' do
      let(:authorized_amount) { 10.0 }
      let!(:auth_event) do
        Spree::StoreCreditEvent.create!(
          action: Spree::StoreCredit::AUTHORIZE_ACTION,
          authorization_code: auth_code,
          amount: authorized_amount,
          store_credit: store_credit
        )
      end

      it 'returns true' do
        expect(subject).to be true
      end

      it 'returns the capture amount to the store credit' do
        expect { subject }.to change { store_credit.amount_authorized.to_f }.by(-authorized_amount)
      end

      context 'originator is present' do
        let(:originator) do
          Spree::Refund.create!(
            payment: Spree::Payment.create!(order: spree_orders(:placed), payment_method: spree_payment_methods(:credit_card),
                                            source: spree_credit_cards(:ready_to_ship), amount: 45.75, response_code: 'BGS-3'),
            transaction_id: 'refund-3',
            reason: Spree::RefundReason.create!(name: 'Goodwill 3'),
            status: 'completed',
            amount: 10
          )
        end

        it 'records the originator' do
          expect { subject }.to change { Spree::StoreCreditEvent.count }.by(1)
          expect(Spree::StoreCreditEvent.last.originator).to eq originator
        end
      end

      context 'when the store credit was drawn from a gift card' do
        let(:gift_card) { Spree::GiftCard.create!(amount: 50, amount_used: authorized_amount, status: :partially_redeemed) }
        let(:store_credit) do
          Spree::StoreCredit.create!(
            currency: 'USD',
            created_by: spree_admin_users(:admin),
            customer: nil,
            amount: authorized_amount,
            amount_authorized: authorized_amount,
            originator: gift_card
          )
        end

        it 'returns the released amount to the card' do
          subject

          expect(gift_card.reload.amount_used).to eq(0)
          expect(gift_card.status).to eq('active')
        end

        it 'returns the money to the card only once when voided again' do
          store_credit.void(auth_code)

          expect(subject).to be true
          expect(store_credit.reload.amount_authorized).to eq(0)
          expect(gift_card.reload.amount_used).to eq(0)
        end
      end
    end
  end

  describe '#credit' do
    subject do
      store_credit.credit(credit_amount, auth_code, currency, action_originator: originator)
    end

    let(:event_auth_code) { '1-SC-20141111111111' }
    let(:amount_used) { 10.0 }
    let(:store_credit) do
      Spree::StoreCredit.create!(
        customer: spree_customers(:jane),
        amount: 150,
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        amount_used: amount_used
      )
    end
    let!(:capture_event) do
      Spree::StoreCreditEvent.create!(
        action: Spree::StoreCredit::CAPTURE_ACTION,
        authorization_code: event_auth_code,
        amount: captured_amount,
        store_credit: store_credit
      )
    end
    let(:originator) { nil }

    context 'currency does not match' do
      let(:currency) { 'AUD' }
      let(:credit_amount) { 5.0 }
      let(:captured_amount) { 100.0 }
      let(:auth_code) { event_auth_code }

      it 'returns false' do
        expect(subject).to be false
      end

      it 'adds an error message about the currency mismatch' do
        subject
        text = I18n.t('spree.store_credit_payment_method.currency_mismatch')
        expect(store_credit.errors.full_messages).to include(text)
      end
    end

    context 'unable to find capture event' do
      let(:currency) { 'USD' }
      let(:credit_amount) { 5.0 }
      let(:captured_amount) { 100.0 }
      let(:auth_code) { 'UNKNOWN_CODE' }

      it 'returns false' do
        expect(subject).to be false
      end

      it 'adds an error message about the currency mismatch' do
        subject
        text = I18n.t('spree.store_credit_payment_method.unable_to_credit', auth_code: auth_code)
        expect(store_credit.errors.full_messages).to include(text)
      end
    end

    context 'amount is more than what is captured' do
      let(:currency) { 'USD' }
      let(:credit_amount) { 100.0 }
      let(:captured_amount) { 5.0 }
      let(:auth_code) { event_auth_code }

      it 'returns false' do
        expect(subject).to be false
      end

      it 'adds an error message about the currency mismatch' do
        subject
        text = I18n.t('spree.store_credit_payment_method.unable_to_credit', auth_code: auth_code)
        expect(store_credit.errors.full_messages).to include(text)
      end
    end

    context 'amount is successfully credited' do
      let(:currency) { 'USD' }
      let(:credit_amount) { 5.0 }
      let(:captured_amount) { 100.0 }
      let(:auth_code) { event_auth_code }

      context 'credit_to_new_allocation is set' do
        before { Spree::Config[:credit_to_new_allocation] = true }

        it 'returns true' do
          expect(subject).to be true
        end

        it 'creates a new store credit record' do
          expect { subject }.to change { Spree::StoreCredit.count }.by(1)
        end

        it 'does not create a new store credit event on the parent store credit' do
          expect { subject }.not_to change { store_credit.store_credit_events.count }
        end

        context 'credits the passed amount to a new store credit record' do
          before do
            subject
            @new_store_credit = Spree::StoreCredit.last
          end

          it 'does not set the amount used on the originating store credit' do
            expect(store_credit.reload.amount_used).to eq amount_used
          end

          it 'sets the correct amount on the new store credit' do
            expect(@new_store_credit.amount).to eq credit_amount
          end

          [:user_id, :created_by_id, :currency].each do |attr|
            it "sets attribute #{attr} inherited from the originating store credit" do
              expect(@new_store_credit.send(attr)).to eq store_credit.send(attr)
            end
          end

          it 'sets a memo' do
            expect(@new_store_credit.memo).to eq "This is a credit from store credit ID #{store_credit.id}"
          end
        end

        context 'originator is present' do
          let(:originator) do
            Spree::Refund.create!(
              payment: Spree::Payment.create!(order: spree_orders(:placed), payment_method: spree_payment_methods(:credit_card),
                                              source: spree_credit_cards(:ready_to_ship), amount: 45.75, response_code: 'BGS-4'),
              transaction_id: 'refund-4',
              reason: Spree::RefundReason.create!(name: 'Goodwill 4'),
              status: 'completed',
              amount: 10
            )
          end

          it 'records the originator' do
            expect { subject }.to change { Spree::StoreCreditEvent.count }.by(1)
            expect(Spree::StoreCreditEvent.last.originator).to eq originator
          end
        end
      end

      context 'when part of the capture was credited already' do
        let(:captured_amount) { 10.0 }
        let(:credit_amount) { 6.0 }

        before { store_credit.credit(5.0, auth_code, currency) }

        it 'refuses to credit more than what is left' do
          expect(subject).to be false
          expect(store_credit.reload.amount_used).to eq(amount_used - 5.0)
        end
      end

      context 'when the store credit was drawn from a gift card' do
        let(:gift_card) { Spree::GiftCard.create!(amount: 150, amount_used: 100, status: :redeemed) }
        let(:store_credit) do
          Spree::StoreCredit.create!(
            currency: 'USD',
            created_by: spree_admin_users(:admin),
            customer: nil,
            amount: 100,
            amount_used: amount_used,
            originator: gift_card
          )
        end

        it 'returns the credited amount to the card' do
          subject

          expect(gift_card.reload.amount_used).to eq(100 - credit_amount)
          expect(gift_card.status).to eq('partially_redeemed')
          expect(gift_card.redeemed_at).to be_nil
        end

        context 'with credit_to_new_allocation set' do
          before { Spree::Config[:credit_to_new_allocation] = true }

          it 'returns the money to the card rather than to a new store credit' do
            expect { subject }.not_to change { Spree::StoreCredit.count }

            expect(store_credit.reload.amount_used).to eq(amount_used - credit_amount)
            expect(gift_card.reload.amount_used).to eq(100 - credit_amount)
          end
        end
      end

      context 'credit_to_new_allocation is not set' do
        it 'returns true' do
          expect(subject).to be true
        end

        it 'credits the passed amount to the store credit amount used' do
          subject
          expect(store_credit.reload.amount_used).to eq (amount_used - credit_amount)
        end

        it 'creates a new store credit event' do
          expect { subject }.to change { store_credit.store_credit_events.count }.by(1)
        end
      end
    end
  end

  describe '#can_capture?' do
    subject { store_credit.can_capture?(payment) }

    let(:store_credit) do
      Spree::StoreCredit.create!(
        customer: spree_customers(:jane),
        amount: 150,
        currency: 'USD',
        created_by: spree_admin_users(:admin)
      )
    end
    let(:payment) do
      Spree::Payment.create!(
        order: spree_orders(:placed),
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-5',
        status: payment_state
      )
    end

    context 'pending payment' do
      let(:payment_state) { 'pending' }

      it 'returns true' do
        expect(subject).to be true
      end
    end

    context 'checkout payment' do
      let(:payment_state) { 'checkout' }

      it 'returns true' do
        expect(subject).to be true
      end
    end

    context 'void payment' do
      let(:payment_state) { Spree::StoreCredit::VOID_ACTION }

      it 'returns false' do
        expect(subject).to be false
      end
    end

    context 'invalid payment' do
      let(:payment_state) { 'invalid' }

      it 'returns false' do
        expect(subject).to be false
      end
    end

    context 'complete payment' do
      let(:payment_state) { 'completed' }

      it 'returns false' do
        expect(subject).to be false
      end
    end
  end

  describe '#can_void?' do
    subject { store_credit.can_void?(payment) }

    let(:store_credit) do
      Spree::StoreCredit.create!(
        customer: spree_customers(:jane),
        amount: 150,
        currency: 'USD',
        created_by: spree_admin_users(:admin)
      )
    end
    let(:payment) do
      Spree::Payment.create!(
        order: spree_orders(:draft),
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-6',
        status: payment_state
      )
    end

    context 'pending payment' do
      let(:payment_state) { 'pending' }

      it 'returns true' do
        expect(subject).to be true
      end
    end

    context 'remove store credits' do
      let(:payment_state) { :checkout }

      context 'when payment is in checkout and order is not completed' do
        it { is_expected.to be true }
      end

      context 'when order is completed' do
        before { payment.order.update_column(:completed_at, Time.current) }

        it { is_expected.to be false }
      end

      context 'when payment is completed' do
        before { payment.update_column(:status, :completed) }

        it { is_expected.to be false }
      end
    end

    context 'void payment' do
      let(:payment_state) { Spree::StoreCredit::VOID_ACTION }

      it 'returns false' do
        expect(subject).to be false
      end
    end

    context 'invalid payment' do
      let(:payment_state) { 'invalid' }

      it 'returns false' do
        expect(subject).to be false
      end
    end

    context 'complete payment' do
      let(:payment_state) { 'completed' }

      it 'returns false' do
        expect(subject).to be false
      end
    end
  end

  describe '#can_credit?' do
    subject { store_credit.can_credit?(payment) }

    let(:store_credit) do
      Spree::StoreCredit.create!(
        customer: spree_customers(:jane),
        amount: 150,
        currency: 'USD',
        created_by: spree_admin_users(:admin)
      )
    end
    let(:payment) do
      Spree::Payment.create!(
        order: spree_orders(:placed),
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        amount: 45.75,
        response_code: 'BGS-7',
        status: payment_state
      )
    end

    context 'payment is not completed' do
      let(:payment_state) { 'pending' }

      it 'returns false' do
        expect(subject).to be false
      end
    end

    context 'payment is completed' do
      let(:payment_state) { 'completed' }

      context 'credit is owed on the order' do
        before { allow(payment.order).to receive_messages(payment_state: 'credit_owed') }

        context "payment doesn't have allowed credit" do
          before { allow(payment).to receive_messages(credit_allowed: 0.0) }

          it 'returns false' do
            expect(subject).to be false
          end
        end

        context 'payment has allowed credit' do
          before { allow(payment).to receive_messages(credit_allowed: 5.0) }

          it 'returns true' do
            expect(subject).to be true
          end
        end
      end
    end

    describe '#store_events' do
      let(:store) { @default_store }

      context 'create' do
        context 'user has one store credit' do
          subject do
            Spree::StoreCredit.create!(
              customer: spree_customers(:sam),
              currency: 'USD',
              created_by: spree_admin_users(:admin),
              amount: store_credit_amount,
              store: store
            )
          end

          let(:store_credit_amount) { 100.0 }

          it 'creates a store credit event' do
            expect { subject }.to change { Spree::StoreCreditEvent.count }.by(1)
          end

          it 'makes the store credit event an allocation event' do
            expect(subject.store_credit_events.first.action).to eq Spree::StoreCredit::ALLOCATION_ACTION
          end

          it "saves the user's total store credit in the event" do
            expect(subject.store_credit_events.first.user_total_amount).to eq store_credit_amount
          end
        end

        context 'user has multiple store credits' do
          subject do
            Spree::StoreCredit.create!(
              currency: 'USD',
              created_by: spree_admin_users(:admin),
              customer: user,
              amount: additional_store_credit_amount,
              store: store
            )
          end

          let(:store_credit_amount) { 100.0 }
          let(:additional_store_credit_amount) { 200.0 }

          let(:user) { spree_customers(:sam) }
          let!(:store_credit) do
            Spree::StoreCredit.create!(
              currency: 'USD',
              created_by: spree_admin_users(:admin),
              customer: user,
              amount: store_credit_amount,
              store: store
            )
          end

          it "saves the user's total store credit in the event" do
            amount = store_credit_amount + additional_store_credit_amount
            expect(subject.store_credit_events.first.user_total_amount).to eq amount
          end
        end

        context 'an action is specified' do
          it 'creates an event with the set action' do
            store_credit = Spree::StoreCredit.new(
              customer: spree_customers(:sam),
              amount: 150,
              currency: 'USD',
              created_by: spree_admin_users(:admin)
            )
            store_credit.action = Spree::StoreCredit::VOID_ACTION
            store_credit.action_authorization_code = '1-SC-TEST'

            expect { store_credit.save! }.to change {
              Spree::StoreCreditEvent.where(action: Spree::StoreCredit::VOID_ACTION).count
            }.by(1)
          end
        end
      end
    end
  end
end
