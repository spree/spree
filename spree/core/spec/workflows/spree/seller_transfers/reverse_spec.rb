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

    # The line amounts are typed by whoever settles the claim. Money beyond
    # them cannot be pinned on the line they chose, so the order's ratio
    # answers for that part.
    describe 'when more went back than the lines name' do
      let(:ratio) { (order.total - 1.8) / order.total }

      before { earn(order.total - 1.8) }

      def sibling(number, amount, status: 'completed')
        create_refund(
          payment: create_payment(order: spree_orders(%i[other_placed third_placed][number - 2]),
                                  response_code: "BGS-#{number}"),
          transaction_id: ("refund-#{number}" if status == 'completed'),
          reason: Spree::RefundReason.create!(name: "Goodwill #{number}"),
          amount: amount,
          status: status,
          originator: return_record
        )
      end

      it 'charges the lines at their own rate and the rest at the order’s ratio' do
        expected = 16.2 + (22 * ratio).round(2)

        expect(described_class.call(order: order, amount: 40, refund: refund).value.amount).to eq(-expected)
      end

      # Paid over two payments, one settlement must cost the seller what it
      # would have as one refund, in whichever order the rows are heard.
      it 'takes the same whether it was paid as one refund or several' do
        first = sibling(2, 20)
        second = sibling(3, 20)

        described_class.call(order: order, amount: 20, refund: second)
        described_class.call(order: order, amount: 20, refund: first)

        expect(Spree::SellerTransfer.reversals_only.sum(:amount)).to eq(-(16.2 + (22 * ratio).round(2)))
      end

      # Each row is charged the change in the rounded running total, so cents
      # rounded row by row cannot add up to more than one refund would take.
      (1..9).each do |cents|
        it "takes the same to the cent when the first row carries #{cents} cents past the lines" do
          whole = 16.2 + (22 * ratio).round(2)
          first = sibling(2, 18 + (cents.to_d / 100))
          second = sibling(3, 22 - (cents.to_d / 100))

          described_class.call(order: order, amount: first.amount, refund: first)
          described_class.call(order: order, amount: second.amount, refund: second)

          expect(Spree::SellerTransfer.reversals_only.sum(:amount)).to eq(-whole)
        end
      end

      # A settlement can be paid partly to the card and partly as credit; the
      # two together use the named lines once.
      it 'counts a card refund and store credit from one settlement together' do
        card = sibling(2, 20)
        credit = create_store_credit(store: store, customer: order.customer, refunded_order: order, amount: 20,
                                     originator: return_record)

        described_class.call(order: order, amount: 20, refund: card)
        described_class.call(order: order, amount: 20, store_credit: credit)

        expect(Spree::SellerTransfer.reversals_only.sum(:amount)).to eq(-(16.2 + (22 * ratio).round(2)))
      end

      # A sibling still waiting on the provider, or one that then failed,
      # gave nothing back, so it must not use up the named lines.
      it 'ignores a sibling refund that has not been clawed back' do
        sibling(2, 20, status: 'requested')
        completed = sibling(3, 18)

        expect(described_class.call(order: order, amount: 18, refund: completed).value.amount).to eq(-16.2)
      end

      # A line whose commission takes its whole value earns the seller
      # nothing, so its refund takes nothing back — but it still used the
      # line, and money past it is charged at the order's ratio.
      it 'counts a sibling that took nothing back against the lines' do
        Spree::CommissionLine.for_line_items.where(line_item: line_item).update_all(total: 18)
        first = sibling(2, 18)
        second = sibling(3, 22)

        described_class.call(order: order, amount: 18, refund: first)
        described_class.call(order: order, amount: 22, refund: second)

        expect(Spree::SellerTransfer.reversals_only.sum(:amount)).to eq(-(22 * ratio).round(2))
      end

      # A fixed commission can exceed the line it is charged on, so the line
      # earned less than nothing. A row whose running total is still below
      # zero takes nothing, and the rows after it take what one refund would.
      it 'takes the same when the lines earned less than nothing' do
        Spree::CommissionLine.for_line_items.where(line_item: line_item).update_all(total: 27)
        first = sibling(2, 20)
        second = sibling(3, 20)

        described_class.call(order: order, amount: 20, refund: first)
        described_class.call(order: order, amount: 20, refund: second)

        expect(Spree::SellerTransfer.reversals_only.sum(:amount)).to eq(-(-9 + (22 * ratio).round(2)))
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
  end

  # A return, claim or exchange can give the money back as store credit,
  # which writes no refund. The seller must give their share back all the same.
  describe 'when the money went back as store credit' do
    let(:credit) { create_store_credit(store: store, customer: order.customer, refunded_order: order, amount: 30) }

    it 'takes back the seller’s share, keyed on the credit' do
      earn(80)

      reversal = described_class.call(order: order, amount: 30, store_credit: credit).value

      expect(reversal.amount).to eq(-24)
      expect(reversal.store_credit).to eq(credit)
      expect(seller.balance('USD')).to eq(56)
    end

    it 'takes it back once however often it is heard' do
      earn(80)
      first = described_class.call(order: order, amount: 30, store_credit: credit).value

      expect { described_class.call(order: order, amount: 30, store_credit: credit) }.
        not_to change { Spree::SellerTransfer.count }
      expect(described_class.call(order: order, amount: 30, store_credit: credit).value).to eq(first)
    end

    it 'refuses a second row for one credit even when the read guard is bypassed' do
      earning = earn(80)
      attributes = { store: store, seller: seller, order: order, reversed_from: earning, store_credit: credit,
                     amount: -24, currency: 'USD', kind: 'refund_reversal', provider: 'system', status: 'pending' }

      expect do
        2.times { Spree::SellerTransfer.create!(attributes) }
      end.to raise_error(ActiveRecord::RecordNotUnique)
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
