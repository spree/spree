require 'spec_helper'

RSpec.describe Spree::SellerTransfers::Reverse do
  use_record_fixtures

  let(:store) { @default_store }
  let(:seller) { spree_sellers(:northwind) }
  let(:order) { spree_orders(:empty).tap { |order| order.update!(seller: seller, total: 100) } }

  def earn(amount = 80)
    create_seller_transfer(status: 'completed', seller: seller, order: order, amount: amount)
  end

  describe 'taking money back' do
    it 'writes a negative row rather than editing the earning' do
      earning = earn

      result = described_class.call(order: order, amount: 30)

      expect(result).to be_success
      expect(earning.reload.amount).to eq(80)
    end

    # A refund is the customer's gross figure; the seller only ever received
    # their net cut, so taking the gross back would charge them the
    # marketplace's commission on goods that came back.
    it 'takes back only the seller’s share of what was refunded' do
      earn

      # 30 refunded on a 100 order that earned the seller 80.
      expect(described_class.call(order: order, amount: 30).value.amount).to eq(-24)
    end

    it 'leaves the seller with what is left' do
      earn
      described_class.call(order: order, amount: 30)

      expect(seller.balance('USD')).to eq(56)
    end

    it 'links the reversal to what it reverses' do
      earning = earn

      expect(described_class.call(order: order, amount: 30).value.reversed_from).to eq(earning)
    end
  end

  # The blend above is only right when every part of the order earned the seller
  # the same proportion. It never does: commission excludes shipping, so goods
  # earn 90% and delivery 100%. A refund that names the units it paid for can be
  # answered exactly instead.
  describe 'when the refund names the lines it paid for' do
    let(:order) do
      spree_orders(:shipped).tap do |order|
        order.update!(seller: seller)
        order.line_items.sole.update!(price: 18)
        order.recalculate_totals!
      end
    end
    let(:line_item) { order.line_items.first }
    let(:return_record) do
      Spree::Return.create!(
        store: store,
        order: order,
        stock_location: spree_stock_locations(:warehouse),
        status: 'received',
        approved_at: 1.day.ago,
        received_at: Time.current,
        return_line_items: [Spree::ReturnLineItem.new(
          fulfillment_item: order.fulfillment_items.first,
          line_item: line_item,
          variant: line_item.variant,
          quantity: 1,
          received_quantity: 1
        )]
      )
    end
    let(:refund) do
      create_refund(
        payment: create_payment(order: spree_orders(:placed), response_code: 'BGS-1'),
        transaction_id: 'refund-1',
        amount: 18,
        originator: return_record
      )
    end

    before do
      Spree::CommissionLine.create!(order: order, seller: seller, line_item: line_item, kind: 'percentage', rate: 10,
                                    amount: 1.8, total: 1.8, currency: 'USD')
    end

    # 18.00 of goods less the 1.80 charged on them. The blend would have taken
    # 18.00 x (earning / order total), dipping into the delivery as well.
    it 'takes back what the returned units earned, not a slice of the whole order' do
      earn(order.total - 1.8)

      expect(described_class.call(order: order, amount: 18, refund: refund).value.amount).to eq(-16.2)
    end

    # Store credit writes no refund row, so the return it was issued for names
    # the lines.
    it 'takes back the same when the refund was given as store credit' do
      earn(order.total - 1.8)
      store_credit = create_store_credit(store: store, customer: order.customer, refunded_order: order,
                                         amount: 18, originator: return_record)

      expect(described_class.call(order: order, amount: 18, store_credit: store_credit).value.amount).to eq(-16.2)
    end

    it 'leaves the seller the delivery the customer was never refunded' do
      earn(order.total - 1.8)
      described_class.call(order: order, amount: 18, refund: refund)

      expect(seller.balance('USD')).to eq(order.delivery_total)
    end

    it 'ignores a line the customer announced but never sent back' do
      return_record.return_line_items.each { |line| line.update!(received_quantity: 0) }
      earn(order.total - 1.8)

      # Nothing came back, so nothing is attributable and the order's own ratio
      # answers instead — which is the figure that dips into the delivery.
      blended = (18 * ((order.total - 1.8) / order.total)).round(2)

      expect(described_class.call(order: order, amount: 18, refund: refund).value.amount).to eq(-blended)
    end

    context 'when only part of a line comes back' do
      before do
        line_item.update!(price: 24, quantity: 3)
        Spree::CommissionLine.for_line_items.update_all(amount: 7.2, total: 7.2)
      end

      # One of three units: 24.00 of goods less its third of the 7.20 charged
      # on the line.
      it 'takes back that unit’s share of the line' do
        earn(order.total - 7.2)

        expect(described_class.call(order: order, amount: 24, refund: refund).value.amount).to eq(-21.6)
      end
    end

    # One return is refunded once per payment it draws on, and every one of
    # those refunds names the same lines. Taken at face value they would each
    # claw back the whole thing.
    it 'splits one clawback across the refunds a single return produced' do
      earn(order.total - 1.8)
      first = create_refund(
        payment: create_payment(order: spree_orders(:other_placed), response_code: 'BGS-2'),
        transaction_id: 'refund-2',
        reason: Spree::RefundReason.create!(name: 'Goodwill 2'),
        amount: 10,
        originator: return_record
      )
      second = create_refund(
        payment: create_payment(order: spree_orders(:third_placed), response_code: 'BGS-3'),
        transaction_id: 'refund-3',
        reason: Spree::RefundReason.create!(name: 'Goodwill 3'),
        amount: 8,
        originator: return_record
      )

      described_class.call(order: order, amount: 10, refund: first)
      described_class.call(order: order, amount: 8, refund: second)

      expect(Spree::SellerTransfer.reversals_only.sum(:amount)).to eq(-16.2)
    end

    # 9.45 and 8.55 earn 8.505 and 7.695, each half a cent short of the next
    # cent. Rounded one by one they took 16.21 back for lines that earned 16.20.
    context 'when one return pays back to the card and as store credit' do
      let(:card) do
        create_refund(
          payment: create_payment(order: spree_orders(:other_placed), response_code: 'BGS-2'),
          transaction_id: 'refund-2',
          reason: Spree::RefundReason.create!(name: 'Goodwill 2'),
          amount: BigDecimal('9.45'),
          originator: return_record
        )
      end
      let(:credit) do
        create_store_credit(store: store, customer: order.customer, refunded_order: order,
                            amount: BigDecimal('8.55'), originator: return_record)
      end

      before { earn(order.total - BigDecimal('1.8')) }

      it 'takes the same to the cent as one refund would' do
        described_class.call(order: order, amount: BigDecimal('9.45'), refund: card)
        described_class.call(order: order, amount: BigDecimal('8.55'), store_credit: credit)

        expect(Spree::SellerTransfer.reversals_only.sum(:amount)).to eq(BigDecimal('-16.2'))
      end

      it 'still counts a credit withdrawn after its reversal was written' do
        described_class.call(order: order, amount: BigDecimal('8.55'), store_credit: credit)
        Spree::StoreCredit.find(credit.id).destroy!
        described_class.call(order: order, amount: BigDecimal('9.45'), refund: card)

        expect(Spree::SellerTransfer.reversals_only.sum(:amount)).to eq(BigDecimal('-16.2'))
      end

      # The card refund is charged within a cent of its own 9.45, whatever
      # became of the credit, rather than for the lines less what the credit
      # took.
      it 'charges the next row within a cent of its own share when a credit was changed after its reversal' do
        described_class.call(order: order, amount: BigDecimal('8.55'), store_credit: credit)
        credit.update_columns(amount: BigDecimal('0.55'))
        described_class.call(order: order, amount: BigDecimal('9.45'), refund: card)

        expect(Spree::SellerTransfer.reversals_only.sum(:amount)).to eq(BigDecimal('-16.2'))
      end

      # Two 0.05 parts reversed before the running total took 0.05 each, a cent
      # more between them than the 0.09 they earned. The next 0.10 takes what
      # all 0.20 earned less what they actually took.
      it 'counts what earlier parts actually took, however they were rounded' do
        2.times do
          earlier = create_store_credit(store: store, customer: order.customer, refunded_order: order,
                                        amount: BigDecimal('0.05'), originator: return_record)
          create_seller_transfer(status: 'completed', seller: seller, order: order, kind: 'refund_reversal',
                                 reversed_from: Spree::SellerTransfer.earnings.sole, store_credit: earlier,
                                 amount: BigDecimal('-0.05'))
        end
        latest = create_store_credit(store: store, customer: order.customer, refunded_order: order,
                                     amount: BigDecimal('0.10'), originator: return_record)

        expect(described_class.call(order: order, amount: BigDecimal('0.10'), store_credit: latest).value.amount).
          to eq(BigDecimal('-0.08'))
      end

      it 'takes nothing for lines whose commission was more than they were worth' do
        Spree::CommissionLine.for_line_items.update_all(amount: 20, total: 20)

        expect { described_class.call(order: order, amount: BigDecimal('9.45'), refund: card) }.
          not_to change(Spree::SellerTransfer.reversals_only, :count)
      end

      # The card refund completed, but its reversal has not been written yet.
      # The credit counts it, and the card takes the rest when it lands.
      it 'takes the same to the cent when the parts are reversed out of order' do
        card
        described_class.call(order: order, amount: BigDecimal('8.55'), store_credit: credit)
        described_class.call(order: order, amount: BigDecimal('9.45'), refund: card)

        expect(Spree::SellerTransfer.reversals_only.sum(:amount)).to eq(BigDecimal('-16.2'))
      end
    end

    it 'scales when the operator refunded something other than what the units are worth' do
      earn(order.total - 1.8)

      # Half of what came back is worth, so half of what it earned.
      expect(described_class.call(order: order, amount: 9, refund: refund).value.amount).to eq(-8.1)
    end

    context 'when the marketplace remits the consumer tax' do
      before do
        seller.update!(tax_remittance: 'platform')
        line_item.update!(additional_tax_total: 2)
      end

      # A return opened before returns carried tax cannot say what part of its
      # refund was tax, so the line is read as it always was.
      context 'on a return opened before returns carried tax' do
        before do
          Spree::TaxLine.create!(
            rate: 0.05,
            label: 'Tax 5%',
            provider_id: 'internal',
            line_item: line_item,
            order: order,
            amount: 2
          )
        end

        # The seller never received the tax, so it is not theirs to give back.
        it 'takes the tax off the attributed lines too' do
          earn(order.total - 1.8)

          expect(described_class.call(order: order, amount: 18, refund: refund).value.amount).to eq(-14.2)
        end
      end

      # The refund gave back the 2.00 of tax with the 18.00 of goods. Measured
      # against the list price the line read as more than wholly refunded.
      context 'on a return that refunded the tax' do
        let(:refund) do
          create_refund(
            payment: create_payment(order: spree_orders(:other_placed), response_code: 'BGS-4'),
            transaction_id: 'refund-4',
            reason: Spree::RefundReason.create!(name: 'Goodwill 4'),
            amount: 20,
            tax_amount: 2,
            originator: return_record
          )
        end

        before { return_record.return_line_items.first.update_columns(additional_tax_total: 2) }

        it 'takes back the goods less their commission, and none of the tax' do
          earn(order.total - 1.8 - 2)

          expect(described_class.call(order: order, amount: 20, refund: refund).value.amount).to eq(-16.2)
        end

        it 'takes the tax back too when the seller collected it' do
          seller.update!(tax_remittance: 'seller')
          earn(order.total - 1.8)

          expect(described_class.call(order: order, amount: 20, refund: refund).value.amount).to eq(-18.2)
        end
      end
    end
  end

  describe 'when the refund names nothing' do
    # A cancellation and a manual refund carry no originator, so there is
    # nothing to attribute and the order's own ratio is the best answer.
    it 'falls back to the order’s ratio' do
      earn(80)

      expect(described_class.call(order: order, amount: 30, refund: create_refund(
        payment: create_payment(order: spree_orders(:placed), response_code: 'BGS-5'),
        transaction_id: 'refund-5',
        reason: Spree::RefundReason.create!(name: 'Goodwill 5'),
        amount: 30
      )).value.amount).
        to eq(-24)
    end
  end

  # Payouts are swept by settlement currency. A clawback left in the sale's
  # currency would never join the batch paying the earning it cancels.
  describe 'when the earning settled in another currency' do
    it 'takes the money back where the earning landed' do
      create_seller_transfer(
        status: 'completed',
        seller: seller,
        order: order,
        amount: 80,
        settled_amount: 60,
        settled_currency: 'GBP'
      )

      reversal = described_class.call(order: order, amount: 30).value

      expect(reversal.settled_currency).to eq('GBP')
      expect(reversal.currency).to eq('USD')
    end

    # 30 refunded on a 100 order that earned 80 claws back 24, which at the rate
    # that earning actually settled at is 18 of the 60 that arrived.
    it 'claws back at the rate the money went out at' do
      create_seller_transfer(
        status: 'completed',
        seller: seller,
        order: order,
        amount: 80,
        settled_amount: 60,
        settled_currency: 'GBP'
      )

      expect(described_class.call(order: order, amount: 30).value.settled_amount).to eq(-18)
    end

    # Each 0.02 reversal settles 0.015. Rounded one by one they settled 0.04
    # where the 0.04 they took back between them settles 0.03.
    it 'settles reversals taken one by one to the cent one would settle' do
      create_seller_transfer(
        status: 'completed',
        seller: seller,
        order: order,
        amount: 80,
        settled_amount: 60,
        settled_currency: 'GBP'
      )

      2.times { described_class.call(order: order, amount: BigDecimal('0.03')) }

      expect(Spree::SellerTransfer.reversals_only.pluck(:amount)).to eq([BigDecimal('-0.02')] * 2)
      expect(Spree::SellerTransfer.reversals_only.sum(:settled_amount)).to eq(BigDecimal('-0.03'))
    end

    # Two reversals rounded one by one before the running total settled 0.04
    # for the 0.04 they took back, worth 0.03. The next one settles what all
    # three are worth, 0.05, less the 0.04 they recorded.
    it 'counts what earlier reversals recorded, however they were rounded' do
      earning = create_seller_transfer(
        status: 'completed',
        seller: seller,
        order: order,
        amount: 80,
        settled_amount: 60,
        settled_currency: 'GBP'
      )
      2.times do
        create_seller_transfer(status: 'completed', seller: seller, order: order, kind: 'refund_reversal',
                               reversed_from: earning, amount: BigDecimal('-0.02'),
                               settled_amount: BigDecimal('-0.02'), settled_currency: 'GBP')
      end

      reversal = described_class.call(order: order, amount: BigDecimal('0.03')).value

      expect(reversal.settled_amount).to eq(BigDecimal('-0.01'))
    end

    # Nothing converted, so the clawback settles as it was sold — the same
    # figure, in the same currency, which is what the built-in provider always
    # produces.
    it 'settles as it was sold when nothing was converted' do
      earn(80)

      reversal = described_class.call(order: order, amount: 30).value

      expect(reversal.settled_amount).to eq(-24)
      expect(reversal.settled_currency).to eq('USD')
      expect(reversal).not_to be_converted
    end
  end

  describe 'what it will not take back' do
    it 'refuses to claw back more than was credited' do
      earn(80)

      expect(described_class.call(order: order, amount: 200).value.amount).to eq(-80)
    end

    it 'takes nothing once the earning is fully reversed' do
      earn(80)
      # The whole order refunded takes the whole earning back.
      described_class.call(order: order, amount: 100)

      expect { described_class.call(order: order, amount: 20) }.
        not_to change { Spree::SellerTransfer.count }
    end

    # An order refunded before it shipped never credited anybody.
    it 'does nothing when there was no earning' do
      expect { described_class.call(order: order, amount: 30) }.
        not_to change { Spree::SellerTransfer.count }
    end
  end

  # A subscriber job retries on error, so the same refund can be handled more
  # than once. Without a key tying a reversal to its cause, each attempt would
  # take the money back again.
  describe 'when the same refund arrives twice' do
    let(:refund) do
      create_refund(
        payment: create_payment(order: spree_orders(:placed), response_code: 'BGS-6'),
        transaction_id: 'refund-6',
        reason: Spree::RefundReason.create!(name: 'Goodwill 6'),
        amount: 30
      )
    end

    it 'takes the money back once' do
      earn(80)
      described_class.call(order: order, amount: 30, refund: refund)

      expect { described_class.call(order: order, amount: 30, refund: refund) }.
        not_to change { Spree::SellerTransfer.count }

      expect(seller.balance('USD')).to eq(56)
    end

    it 'answers with the reversal that was already written' do
      earn(80)
      first = described_class.call(order: order, amount: 30, refund: refund).value

      expect(described_class.call(order: order, amount: 30, refund: refund).value).to eq(first)
    end

    # The read guard is not enough on its own — two deliveries can pass it
    # together — so the database has the last word.
    it 'refuses a second row even when the read guard is bypassed' do
      earning = earn(80)

      expect do
        create_seller_transfer(
          store: store,
          seller: seller,
          order: order,
          reversed_from: earning,
          refund: refund,
          amount: -30,
          kind: 'refund_reversal',
          provider: 'system',
          status: 'pending'
        )
        create_seller_transfer(
          store: store,
          seller: seller,
          order: order,
          reversed_from: earning,
          refund: refund,
          amount: -30,
          kind: 'refund_reversal',
          provider: 'system',
          status: 'pending'
        )
      end.to raise_error(ActiveRecord::RecordNotUnique)
    end

    context 'given as store credit' do
      let(:store_credit) do
        create_store_credit(store: store, customer: order.customer, refunded_order: order, amount: 30)
      end

      it 'takes the money back once' do
        earn(80)
        described_class.call(order: order, amount: 30, store_credit: store_credit)

        expect { described_class.call(order: order, amount: 30, store_credit: store_credit) }.
          not_to change { Spree::SellerTransfer.count }

        expect(seller.balance('USD')).to eq(56)
      end

      # The Admin API changed the credit after the event naming it was read.
      it 'takes back what the credit holds when the reversal is written' do
        earn(80)
        Spree::StoreCredit.find(store_credit.id).update!(amount: 10)

        described_class.call(order: order, amount: 30, store_credit: store_credit)

        expect(seller.balance('USD')).to eq(72)
      end

      it 'takes nothing back for a credit withdrawn before the reversal is written' do
        earn(80)
        Spree::StoreCredit.find(store_credit.id).destroy!

        expect { described_class.call(order: order, amount: 30, store_credit: store_credit) }.
          not_to change { Spree::SellerTransfer.count }
      end

      # Both deliveries read before either wrote, so the second write loses
      # to the unique index, inside whatever transaction the caller holds.
      it 'answers with the reversal that won when the same credit lands twice at once' do
        earn(80)
        won = described_class.call(order: order, amount: 30, store_credit: store_credit).value
        allow_any_instance_of(described_class).to receive(:replay_existing)

        expect(described_class.call(order: order, amount: 30, store_credit: store_credit).value).to eq(won)
        expect(seller.balance('USD')).to eq(56)
      end

      it 'answers with it as well when the one that won took all that was left' do
        earn(80)
        whole = create_store_credit(store: store, customer: order.customer, refunded_order: order, amount: 100)
        won = described_class.call(order: order, amount: 100, store_credit: whole).value
        allow_any_instance_of(described_class).to receive(:replay_existing)

        expect(described_class.call(order: order, amount: 100, store_credit: whole).value).to eq(won)
        expect(seller.balance('USD')).to eq(0)
      end

      it 'refuses a second row even when the read guard is bypassed' do
        earning = earn(80)
        reverse = lambda do
          create_seller_transfer(store: store, seller: seller, order: order, reversed_from: earning,
                                 store_credit: store_credit, amount: -30, kind: 'refund_reversal',
                                 provider: 'system', status: 'pending')
        end
        reverse.call

        expect { reverse.call }.to raise_error(ActiveRecord::RecordNotUnique)
      end
    end
  end

  describe 'when two different refunds land on one order' do
    it 'never takes back more than was credited between them' do
      earn(80)

      described_class.call(order: order, amount: 60, refund: create_refund(
        payment: create_payment(order: spree_orders(:placed), response_code: 'BGS-7'),
        transaction_id: 'refund-7',
        reason: Spree::RefundReason.create!(name: 'Goodwill 7'),
        amount: 30
      ))
      described_class.call(order: order, amount: 60, refund: create_refund(
        payment: create_payment(order: spree_orders(:other_placed), response_code: 'BGS-8'),
        transaction_id: 'refund-8',
        reason: Spree::RefundReason.create!(name: 'Goodwill 8'),
        amount: 30
      ))

      # Two 60 refunds on a 100 order: 48 each against an 80 earning, floored
      # at what was credited.
      expect(seller.balance('USD')).to eq(0)
      expect(Spree::SellerTransfer.reversals_only.sum(:amount)).to eq(-80)
    end
  end

  # Money sits with whoever moved it. A marketplace that changes provider
  # still has to reverse the old one's transfer through the old one — asking
  # the new provider to undo something it never did leaves the original
  # standing, and the seller keeps a refunded sale.
  describe 'when the store changed provider after the earning' do
    let(:previous) do
      Class.new(Spree::PayoutProvider::Base) do
        def self.name = 'TestPreviousPayoutProvider'

        def reverse!(seller_transfer)
          seller_transfer.update!(status: 'completed', reference: 'reversed-by-previous')
          seller_transfer
        end
      end
    end

    before do
      stub_const('TestPreviousPayoutProvider', previous)
      allow(Spree).to receive(:payout_providers).and_return([Spree::PayoutProvider::System, previous])
    end

    it 'reverses through the provider that made the earning' do
      create_seller_transfer(
        status: 'completed',
        seller: seller,
        order: order,
        amount: 80,
        provider: 'TestPreviousPayoutProvider'
      )

      reversal = described_class.call(order: order, amount: 30).value

      expect(reversal.reference).to eq('reversed-by-previous')
    end
  end

  # An earning nobody has sent is given to today's provider by the job that
  # sends it, and its reversals go with it. A reversal being written at that
  # moment is asked of the provider its row names by then.
  describe 'when the earning is given another provider while its reversal is written' do
    let(:sender) do
      Class.new(Spree::PayoutProvider::Base) do
        def self.name = 'TestSendingPayoutProvider'

        # Nothing was sent yet, so there is nothing to take back yet.
        def reverse!(seller_transfer) = seller_transfer
      end
    end

    before do
      stub_const('TestSendingPayoutProvider', sender)
      allow(Spree).to receive(:payout_providers).and_return([Spree::PayoutProvider::System, sender])
      create_seller_transfer(status: 'pending', seller: seller, order: order, amount: 80)
    end

    def give_to_sender
      Spree::SellerTransfer.where(order: order).update_all(provider: 'TestSendingPayoutProvider')
    end

    it 'leaves the reversal waiting for that provider' do
      allow_any_instance_of(described_class).to receive(:write_reversal).and_wrap_original do |original|
        original.call.tap { give_to_sender }
      end

      expect(described_class.call(order: order, amount: 30).value).to be_pending
    end

    it 'leaves it waiting when the change lands while the earlier provider answers' do
      allow_any_instance_of(Spree::PayoutProvider::System).to receive(:reverse!).and_wrap_original do |original, row|
        give_to_sender
        original.call(row)
      end

      expect(described_class.call(order: order, amount: 30).value).to be_pending
    end

    %w[completed unresolved].each do |recorded|
      it "keeps a reversal the new provider left #{recorded} before the earlier one answered" do
        allow_any_instance_of(Spree::PayoutProvider::System).to receive(:reverse!).and_wrap_original do |original, row|
          give_to_sender
          Spree::SellerTransfer.where(id: row.id).update_all(status: recorded)
          original.call(row)
        end

        expect(described_class.call(order: order, amount: 30).value.status).to eq(recorded)
      end
    end

    it 'keeps a reversal held for a person while the built-in provider was being asked' do
      allow_any_instance_of(Spree::PayoutProvider::System).to receive(:reverse!).and_wrap_original do |original, row|
        Spree::SellerTransfer.where(id: row.id).update_all(status: 'unresolved')
        original.call(row)
      end

      expect(described_class.call(order: order, amount: 30).value).to be_unresolved
    end

    it 'asks nobody about a reversal the sending job has already finished' do
      allow_any_instance_of(described_class).to receive(:write_reversal).and_wrap_original do |original|
        original.call.tap { |written| Spree::SellerTransfer.where(id: written.id).update_all(status: 'completed') }
      end
      expect_any_instance_of(Spree::PayoutProvider::System).not_to receive(:reverse!)

      described_class.call(order: order, amount: 30)
    end

    {
      'was failing' => StandardError,
      'could not say what happened' => Spree::Core::AmbiguousGatewayError
    }.each do |answer, error|
      it "keeps what the sending job recorded while the provider #{answer}" do
        allow_any_instance_of(Spree::PayoutProvider::System).to receive(:reverse!) do |_provider, row|
          Spree::SellerTransfer.where(id: row.id).update_all(status: 'completed')
          raise error, 'gateway down'
        end

        expect(described_class.call(order: order, amount: 30).value).to be_completed
      end
    end
  end

  # A provider that is no longer installed still holds the transfer. Handing
  # the reversal to whichever one the store uses now would mark the row
  # reversed while the money stayed where it was.
  describe 'when the provider that made the earning is gone' do
    it 'refuses rather than reversing through somebody else' do
      create_seller_transfer(
        status: 'completed',
        seller: seller,
        order: order,
        amount: 80,
        provider: 'SpreeGone::PayoutProvider'
      )

      result = described_class.call(order: order, amount: 30)

      expect(result).to be_failure
    end

    it 'leaves the row for an operator to see' do
      create_seller_transfer(
        status: 'completed',
        seller: seller,
        order: order,
        amount: 80,
        provider: 'SpreeGone::PayoutProvider'
      )

      described_class.call(order: order, amount: 30)

      expect(Spree::SellerTransfer.reversals_only.last).to be_processing
    end
  end

  # A settlement that has happened is never rewritten: the reversal is simply
  # unsettled, so the next sweep nets it off what comes after.
  describe 'when the earning was already settled' do
    it 'leaves the closed payout alone and waits for the next one' do
      payout = Spree::SellerPayout.create!(
        currency: 'USD',
        provider: 'Spree::PayoutProvider::System',
        status: 'completed',
        seller: seller,
        amount: 80
      )
      create_seller_transfer(status: 'completed', seller: seller, order: order, amount: 80, payout: payout)

      reversal = described_class.call(order: order, amount: 30).value

      expect(payout.reload.amount).to eq(80)
      expect(reversal.payout).to be_nil
    end
  end
end
