require 'spec_helper'

describe Spree::DigitalLink, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:digital_asset) do
    Spree::DigitalAsset.create!(
      attachment: attachable_fixture('thinking-cat.jpg'),
      variant: spree_variants(:shirt)
    )
  end
  let(:variant) { digital_asset.variant }

  let(:new_record) do
    digital_asset = Spree::DigitalAsset.create!(variant: spree_variants(:draft_goods), attachment: attachable_fixture('thinking-cat.jpg'))
    Spree::DigitalLink.new(digital_asset: digital_asset, line_item: spree_line_items(:draft))
  end

  it_behaves_like 'lifecycle events'

  describe '#store' do
    let(:order) { spree_orders(:empty) }
    let(:line_item) { Spree::LineItem.create!(quantity: 1, price: 10, order: order, variant: variant) }
    let(:digital_link) { Spree::DigitalLink.create!(digital_asset: digital_asset, line_item: line_item) }

    # The keyless download endpoint derives store context from the link, so
    # this must be callable from outside the model — a private method would
    # raise NoMethodError there.
    it 'is public' do
      expect(digital_link.public_methods).to include(:store)
    end

    it 'returns the owning order store' do
      expect(digital_link.store).to eq(order.store)
    end
  end

  describe '#reset!' do
    let!(:digital_link) do
      Spree::DigitalLink.create!(
        digital_asset: Spree::DigitalAsset.create!(variant: spree_variants(:shirt), attachment: attachable_fixture('thinking-cat.jpg')),
        access_counter: 5,
        line_item: spree_line_items(:unpacked)
      )
    end

    it 'resets access_counter' do
      expect { digital_link.reset! }.to change(digital_link, :access_counter).from(5).to(0)
    end

    it 'resets created_at timestamp' do
      travel 1.day do
        expect do
          digital_link.reset!
          digital_link.reload
        end.to change { digital_link.created_at.to_s }
      end
    end
  end

  describe '#expired?' do
    context 'out of date' do
      let(:digital_link) do
        Spree::DigitalLink.create!(
          digital_asset: Spree::DigitalAsset.create!(variant: spree_variants(:shirt), attachment: attachable_fixture('thinking-cat.jpg')),
          line_item: spree_line_items(:unpacked)
        )
      end

      before do
        digital_link.update(created_at: 3.years.ago)
        digital_link.save!
        digital_link.reload
      end

      it { expect(digital_link.expired?).to be true }
    end

    context 'out of date but the store does not track date of expire' do
      let(:digital_link) do
        Spree::DigitalLink.create!(
          digital_asset: Spree::DigitalAsset.create!(variant: spree_variants(:shirt), attachment: attachable_fixture('thinking-cat.jpg')),
          line_item: spree_line_items(:unpacked)
        )
      end

      before do
        digital_link.line_item.order.store.preferred_limit_digital_download_days = false
        digital_link.line_item.order.store.save!
        digital_link.line_item.order.store.reload
      end

      it { expect(digital_link.expired?).to be false }
    end

    context 'still in date' do
      let(:digital_link) do
        Spree::DigitalLink.create!(
          digital_asset: Spree::DigitalAsset.create!(variant: spree_variants(:shirt), attachment: attachable_fixture('thinking-cat.jpg')),
          line_item: spree_line_items(:unpacked)
        )
      end

      it { expect(digital_link.expired?).to be false }
    end
  end

  describe '#access_limit_exceeded?' do
    context 'count exceeded' do
      let(:digital_link) do
        Spree::DigitalLink.create!(
          digital_asset: Spree::DigitalAsset.create!(variant: spree_variants(:shirt), attachment: attachable_fixture('thinking-cat.jpg')),
          line_item: spree_line_items(:unpacked)
        )
      end

      before do
        digital_link.update(access_counter: 1000)
        digital_link.save!
        digital_link.reload
      end

      it { expect(digital_link.access_limit_exceeded?).to be true }
    end

    context 'count exceeded but the store does not limit digital download count' do
      let(:digital_link) do
        Spree::DigitalLink.create!(
          digital_asset: Spree::DigitalAsset.create!(variant: spree_variants(:shirt), attachment: attachable_fixture('thinking-cat.jpg')),
          line_item: spree_line_items(:unpacked)
        )
      end

      before do
        digital_link.line_item.order.store.preferred_limit_digital_download_count = false
        digital_link.line_item.order.store.save!
        digital_link.line_item.order.store.reload
      end

      it { expect(digital_link.access_limit_exceeded?).to be false }
    end

    context 'still in count range' do
      let(:digital_link) do
        Spree::DigitalLink.create!(
          digital_asset: Spree::DigitalAsset.create!(variant: spree_variants(:shirt), attachment: attachable_fixture('thinking-cat.jpg')),
          line_item: spree_line_items(:unpacked)
        )
      end

      it { expect(digital_link.access_limit_exceeded?).to be false }
    end
  end

  describe '#authorizable?' do
    context 'count exceeded' do
      let(:digital_link) do
        Spree::DigitalLink.create!(
          digital_asset: Spree::DigitalAsset.create!(variant: spree_variants(:shirt), attachment: attachable_fixture('thinking-cat.jpg')),
          line_item: spree_line_items(:unpacked)
        )
      end

      before do
        digital_link.update(access_counter: 1000)
        digital_link.save!
        digital_link.reload
      end

      it { expect(digital_link.authorizable?).to be false }
    end

    context 'out of date' do
      let(:digital_link) do
        Spree::DigitalLink.create!(
          digital_asset: Spree::DigitalAsset.create!(variant: spree_variants(:shirt), attachment: attachable_fixture('thinking-cat.jpg')),
          line_item: spree_line_items(:unpacked)
        )
      end

      before do
        digital_link.update(created_at: 3.years.ago)
        digital_link.save!
        digital_link.reload
      end

      it { expect(digital_link.authorizable?).to be false }
    end

    context 'still in date' do
      let(:digital_link) do
        Spree::DigitalLink.create!(
          digital_asset: Spree::DigitalAsset.create!(variant: spree_variants(:shirt), attachment: attachable_fixture('thinking-cat.jpg')),
          line_item: spree_line_items(:unpacked)
        )
      end

      it { expect(digital_link.authorizable?).to be true }
    end

    context 'when the order has not been paid' do
      let(:order) { spree_orders(:placed) }
      let(:digital_link) do
        Spree::DigitalLink.create!(
          digital_asset: Spree::DigitalAsset.create!(variant: spree_variants(:shirt), attachment: attachable_fixture('thinking-cat.jpg')),
          line_item: order.line_items.first
        )
      end

      before { order.update_columns(payment_status: 'none') }

      it 'refuses the download until a payment arrives' do
        expect(digital_link.authorizable?).to be false

        order.update_columns(payment_status: 'paid')
        expect(digital_link.reload.authorizable?).to be true
      end

      it 'allows a free order' do
        order.update_columns(total: 0)
        expect(digital_link.reload.authorizable?).to be true
      end

      it 'refuses a legacy unpaid status' do
        order.update_columns(payment_status: 'failed')
        expect(digital_link.reload.authorizable?).to be false
      end

      context 'when the only authorization is an offline payment' do
        let(:check) { Spree::PaymentMethod::Check.create!(name: 'Check 1', store: store) }

        before do
          order.payments.delete_all
          order.update_columns(payment_status: 'authorized')
          Spree::Payment.create!(
            response_code: 'BGS-1',
            order: order,
            payment_method: check,
            source: nil,
            amount: order.total,
            status: 'pending'
          )
        end

        it 'refuses until the payment is received' do
          expect(digital_link.reload.authorizable?).to be false

          order.payments.first.update_columns(status: 'completed')
          expect(digital_link.reload.authorizable?).to be true
        end

        it 'refuses a partial capture with the rest promised by check' do
          order.payments.first.update_columns(amount: order.total - 1)
          Spree::Payment.create!(
            response_code: 'BGS-2',
            order: order,
            payment_method: check,
            source: nil,
            amount: 1,
            status: 'completed'
          )
          order.update_columns(payment_status: 'partially_paid')

          expect(digital_link.reload.authorizable?).to be false
        end

        it 'allows a card authorization' do
          Spree::Payment.create!(
            payment_method: spree_payment_methods(:credit_card),
            source: spree_credit_cards(:ready_to_ship),
            response_code: 'BGS-3',
            order: order,
            amount: order.total,
            status: 'pending'
          )
          expect(digital_link.reload.authorizable?).to be true
        end

        it 'refuses a card authorization that covers only part of the check still owed' do
          order.payments.first.update_columns(amount: order.total - 2)
          Spree::Payment.create!(
            response_code: 'BGS-4',
            order: order,
            payment_method: check,
            source: nil,
            amount: 1,
            status: 'completed'
          )
          Spree::Payment.create!(
            payment_method: spree_payment_methods(:credit_card),
            source: spree_credit_cards(:ready_to_ship),
            response_code: 'BGS-5',
            order: order,
            amount: 1,
            status: 'pending'
          )
          order.update_columns(payment_status: 'partially_paid')

          expect(digital_link.reload.authorizable?).to be false
        end

        it 'counts a payment that completes during the check once' do
          order.payments.first.update_columns(amount: 1)
          first_card = Spree::Payment.create!(
            payment_method: spree_payment_methods(:credit_card),
            source: spree_credit_cards(:ready_to_ship),
            response_code: 'BGS-6',
            order: order,
            amount: (order.total - 1) / 2,
            status: 'pending'
          )
          Spree::Payment.create!(
            payment_method: spree_payment_methods(:credit_card),
            source: spree_credit_cards(:ready_to_ship),
            response_code: 'BGS-7',
            order: order,
            amount: (order.total - 1) / 2,
            status: 'pending'
          )
          completed_meanwhile = false
          allow(digital_link).to receive(:funds_held?).and_wrap_original do |original, payment|
            unless completed_meanwhile
              Spree::Payment.where(id: first_card.id).update_all(status: 'completed')
              completed_meanwhile = true
            end
            original.call(payment)
          end

          expect(digital_link.authorizable?).to be false
        end

        it 'refuses a payment the provider received but has not authorized' do
          Spree::Payment.create!(
            payment_method: spree_payment_methods(:credit_card),
            source: spree_credit_cards(:ready_to_ship),
            response_code: 'BGS-8',
            order: order,
            amount: order.total,
            status: 'pending',
            metadata: { 'bogus_awaiting_authorization' => true }
          )

          expect(digital_link.reload.authorizable?).to be false
        end

        it 'refuses a pending payment whose source has yet to send the money' do
          card_payment = Spree::Payment.create!(
            payment_method: spree_payment_methods(:credit_card),
            source: spree_credit_cards(:ready_to_ship),
            response_code: 'BGS-9',
            order: order,
            amount: order.total,
            status: 'pending'
          )
          allow_any_instance_of(card_payment.source.class).to receive(:holds_funds?).and_return(false)

          expect(digital_link.reload.authorizable?).to be false
        end
      end
    end
  end

  describe 'authorize!' do
    let!(:digital_link) do
      Spree::DigitalLink.create!(
        digital_asset: Spree::DigitalAsset.create!(variant: spree_variants(:shirt), attachment: attachable_fixture('thinking-cat.jpg')),
        access_counter: 2,
        line_item: spree_line_items(:unpacked)
      )
    end
    let!(:digital_link_expired) do
      Spree::DigitalLink.create!(
        digital_asset: Spree::DigitalAsset.create!(variant: spree_variants(:cap), attachment: attachable_fixture('thinking-cat.jpg')),
        access_counter: 100,
        line_item: spree_line_items(:other_unpacked)
      )
    end

    it 'increments the access counter' do
      expect { digital_link.authorize! }.to change(digital_link, :access_counter).from(2).to(3)
    end

    it 'touches the digital_link when autorized' do
      travel 1.day do
        expect do
          digital_link.authorize!
          digital_link.reload
        end.to change { digital_link.updated_at.to_s }
      end
    end

    it 'does not touch the digital_link if not authorized' do
      travel 1.day do
        expect do
          digital_link_expired.authorize!
          digital_link_expired.reload
        end.not_to change { digital_link_expired.updated_at.to_s }
      end
    end

    context 'when the access limit is reached' do
      let(:limit) { store.preferred_digital_asset_authorized_clicks }
      let!(:digital_link) do
        Spree::DigitalLink.create!(
          digital_asset: Spree::DigitalAsset.create!(variant: spree_variants(:belt), attachment: attachable_fixture('thinking-cat.jpg')),
          line_item: spree_line_items(:unpacked),
          access_counter: limit - 1
        )
      end

      it 'allows exactly the configured number of downloads and denies the rest' do
        expect(digital_link.authorize!).to be_truthy
        expect(digital_link.reload.access_counter).to eq(limit)

        expect(digital_link.authorize!).to be_falsey
        expect(digital_link.reload.access_counter).to eq(limit)
      end
    end

    # Proves the check-and-increment is atomic: two concurrent authorize! calls
    # sharing the same token cannot both pass the cap. Requires a database with
    # real concurrent connections and row-level locking (PostgreSQL).
    context 'under concurrent access', if: ENV['DB'] == 'postgres' do
      let(:limit) { store.preferred_digital_asset_authorized_clicks }
      let!(:digital_link) do
        Spree::DigitalLink.create!(
          digital_asset: Spree::DigitalAsset.create!(variant: spree_variants(:belt), attachment: attachable_fixture('thinking-cat.jpg')),
          line_item: spree_line_items(:unpacked),
          access_counter: limit - 1
        )
      end

      it 'never lets the counter exceed the limit' do
        results = Array.new(5) do
          Thread.new do
            ActiveRecord::Base.connection_pool.with_connection do
              Spree::DigitalLink.find(digital_link.id).authorize!
            end
          end
        end.map(&:value)

        expect(results.count { |granted| granted }).to eq(1)
        expect(digital_link.reload.access_counter).to eq(limit)
      end
    end
  end
end
