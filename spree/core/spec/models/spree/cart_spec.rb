require 'spec_helper'

describe Spree::Cart, type: :model do
  use_record_fixtures

  it_behaves_like 'a purchase carrying a PO reference' do
    subject(:purchase) { spree_carts(:empty) }
  end

  let(:store) { @default_store }
  let(:customer) { spree_customers(:jane) }

  describe 'Validations' do
    describe '#email' do
      it 'allows a blank email — presence during checkout is a Requirements concern' do
        expect(Spree::Cart.new(currency: 'USD', store: store, email: nil)).to be_valid
      end

      it 'rejects a malformed email whenever one is present' do
        cart = Spree::Cart.new(currency: 'USD', store: store, email: 'not-an-email')

        expect(cart).not_to be_valid
        expect(cart.errors[:email]).to be_present
      end

      it 'keeps a cart with a previously accepted email saveable' do
        cart = spree_carts(:empty).tap { |cart| cart.update!(email: 'buyer@example.com') }
        cart.update_column(:email, 'legacy..buyer@example.com')

        expect(cart.reload).to be_valid
      end

      it 'rejects an email longer than 254 characters' do
        expect(Spree::Cart.new(currency: 'USD', store: store, email: "#{'a' * 250}@x.com")).not_to be_valid
      end
    end
  end

  describe '#payment_sessions_holding_money' do
    let(:cart) { spree_carts(:empty) }
    let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1', store: store) }

    def session_with(status:, payment_status: nil)
      session = Spree::PaymentSessions::Bogus.create!(
        external_id: "bogus_#{SecureRandom.hex(3)}",
        external_data: { 'client_secret' => "bogus_secret_#{SecureRandom.hex(3)}" },
        status: 'pending',
        currency: 'USD',
        cart: cart,
        payment_method: payment_method,
        amount: 10
      )
      session.update_column(:status, status)
      if payment_status
        Spree::Payment.create!(
          source: spree_credit_cards(:ready_to_ship),
          cart: cart,
          order: nil,
          payment_method: payment_method,
          response_code: session.external_id,
          amount: 10,
          status: payment_status,
          skip_amount_limit: true
        )
      end
      session
    end

    it 'lists settled sessions whose payment still counts' do
      held = session_with(status: 'completed', payment_status: 'completed')
      session_with(status: 'completed', payment_status: 'invalid')
      session_with(status: 'processing')
      session_with(status: 'pending', payment_status: 'checkout')

      expect(cart.payment_sessions_holding_money).to eq([held])
    end

    # Replaced by another session and paid anyway, or returned with a void the
    # provider refused.
    it 'lists a canceled session whose payment still counts' do
      held = session_with(status: 'canceled', payment_status: 'pending')
      session_with(status: 'canceled', payment_status: 'void')
      session_with(status: 'canceled')

      expect(cart.payment_sessions_holding_money).to eq([held])
    end

    # A session Spree gave up on can still be paid; its payment fences the cart all the same.
    it 'lists a failed or expired session whose payment still counts' do
      failed = session_with(status: 'failed', payment_status: 'completed')
      expired = session_with(status: 'expired', payment_status: 'pending')
      session_with(status: 'failed')

      expect(cart.payment_sessions_holding_money).to contain_exactly(failed, expired)
    end
  end

  describe 'changing currency' do
    let(:cart) { spree_carts(:filled) }
    let!(:payment_session) do
      Spree::PaymentSessions::Bogus.create!(
        payment_method: spree_payment_methods(:credit_card),
        external_id: 'bogus_2',
        external_data: { 'client_secret' => 'bogus_secret_2' },
        status: 'pending',
        currency: 'USD',
        cart: cart,
        amount: cart.total
      )
    end

    # The session's intent was opened for the old currency's amount.
    it 'cancels the payment sessions opened in the old currency once the change commits' do
      expect { cart.update!(currency: 'EUR', skip_market_resolution: true) }.
        to have_enqueued_job(Spree::Payments::CancelUnusedSessionsJob).with(cart_id: cart.id)
    end

    it 'enqueues nothing when the currency stays' do
      expect { cart.update!(email: 'buyer@example.com') }.not_to have_enqueued_job(Spree::Payments::CancelUnusedSessionsJob)
    end

    it 'enqueues nothing when no session is left in another currency' do
      payment_session.update_columns(status: 'canceled')

      expect { cart.update!(currency: 'EUR', skip_market_resolution: true) }.
        not_to have_enqueued_job(Spree::Payments::CancelUnusedSessionsJob)
    end
  end

  describe '#completion_claimed?' do
    let(:cart) { spree_carts(:empty) }

    it 'does not claim a cart that has not started completion' do
      expect(cart).not_to be_completion_claimed
    end

    it 'blocks mutations while the completion claim is live' do
      cart.update_column(:completing_at, Time.current)

      expect(cart).to be_completion_claimed
    end

    it 'releases an expired claim when no completion result was retained' do
      cart.update_column(:completing_at, 6.minutes.ago)

      expect(cart).not_to be_completion_claimed
    end

    it 'does not extend an expired claim for an underpaid retained draft' do
      cart.update_column(:completing_at, 6.minutes.ago)
      draft = spree_orders(:empty).tap { |order| order.update!(cart: cart) }
      draft.update_column(:total, 10)
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-2',
        order: draft,
        amount: 4,
        status: 'completed'
      )

      expect(cart.reload).not_to be_completion_claimed
    end

    it 'keeps the claim while a retained draft has full payment coverage' do
      cart.update_column(:completing_at, 6.minutes.ago)
      draft = spree_orders(:empty).tap { |order| order.update!(cart: cart) }
      draft.update_column(:total, 10)
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-3',
        order: draft,
        amount: 10,
        status: 'pending'
      )

      expect(cart.reload).to be_completion_claimed
    end

    [Spree::Order, Spree::OrderGroup].each do |result_type|
      it "keeps a retained #{result_type.model_name.element} fenced after the claim expires" do
        cart.update_column(:completing_at, 6.minutes.ago)
        result_type.create!(store: store, cart: cart, email: 'buyer@example.com', currency: 'USD')

        expect(cart.reload).to be_completion_claimed
      end
    end

    # The gateway took the buyer's money for this cart's contents; emptied or
    # edited, the cart can no longer complete and the buyer stays charged
    # without an order (SANDBOX-V2-1Y).
    context 'when a payment session has settled' do
      let(:payment_session) do
        Spree::PaymentSessions::Bogus.create!(
          payment_method: spree_payment_methods(:credit_card),
          external_id: 'bogus_3',
          external_data: { 'client_secret' => 'bogus_secret_3' },
          status: 'pending',
          currency: 'USD',
          cart: cart,
          amount: 10
        )
      end

      # A payment may not exceed what the cart owes, and the cart has no
      # priced items here.
      before { cart.update_column(:total, 10) }

      it 'fences a cart whose session the gateway completed' do
        payment_session.update_column(:status, 'completed')

        expect(cart.reload).to be_payment_session_settled
        expect(cart).to be_completion_claimed
      end

      it 'fences a cart whose session the gateway accepted and is processing' do
        payment_session.update_column(:status, 'processing')

        expect(cart.reload).to be_completion_claimed
      end

      it 'fences a cart holding a live payment settled from a session' do
        Spree::Payment.create!(
          source: spree_credit_cards(:ready_to_ship),
          cart: cart,
          order: nil,
          payment_method: payment_session.payment_method,
          response_code: payment_session.external_id,
          amount: 10,
          status: 'pending'
        )

        expect(cart.reload).to be_completion_claimed
      end

      it 'leaves completion itself free to place the order' do
        payment_session.update_column(:status, 'completed')

        expect(cart.reload).not_to be_completion_attempt_claimed
      end

      %w[pending failed canceled expired].each do |status|
        it "does not fence a cart whose only session is #{status}" do
          payment_session.update_column(:status, status)

          expect(cart.reload).not_to be_completion_claimed
        end
      end

      # A completed session never moves again, so the payment settled from it
      # is what says whether the money is still held.
      %w[void failed].each do |payment_status|
        it "releases a cart whose completed session's payment is #{payment_status}" do
          payment_session.update_column(:status, 'completed')
          Spree::Payment.create!(
            source: spree_credit_cards(:ready_to_ship),
            cart: cart,
            order: nil,
            payment_method: payment_session.payment_method,
            response_code: payment_session.external_id,
            amount: 10,
            status: payment_status
          )

          expect(cart.reload).not_to be_payment_session_settled
          expect(cart).not_to be_completion_claimed
        end
      end

      # Response codes are unique per payment method only, so the same
      # identifier under another method is a different payment.
      it 'keeps fencing a completed session when a payment under another method with its identifier is void' do
        payment_session.update_column(:status, 'completed')
        other_method = Spree::Gateway::Bogus.create!(name: 'Credit Card 1', store: store)
        Spree::Payment.create!(
          source: spree_credit_cards(:ready_to_ship),
          cart: cart,
          order: nil,
          payment_method: other_method,
          response_code: payment_session.external_id,
          amount: 10,
          status: 'void'
        )

        expect(cart.reload).to be_payment_session_settled
        expect(cart).to be_completion_claimed
      end

      it 'does not fence a failed session for a live payment under another method with its identifier' do
        payment_session.update_column(:status, 'failed')
        other_method = Spree::Gateway::Bogus.create!(name: 'Credit Card 2', store: store)
        Spree::Payment.create!(
          source: spree_credit_cards(:ready_to_ship),
          cart: cart,
          order: nil,
          payment_method: other_method,
          response_code: payment_session.external_id,
          amount: 10,
          status: 'pending'
        )

        expect(cart.reload).not_to be_payment_session_settled
      end

      it 'keeps fencing a cart whose failed session still has a valid settled payment' do
        payment_session.update_column(:status, 'failed')
        Spree::Payment.create!(
          source: spree_credit_cards(:ready_to_ship),
          cart: cart,
          order: nil,
          payment_method: payment_session.payment_method,
          response_code: payment_session.external_id,
          amount: 10,
          status: 'pending'
        )

        expect(cart.reload).to be_payment_session_settled
      end

      it 'keeps fencing a completed session when another payment without a response code failed' do
        payment_session.update_column(:status, 'completed')
        Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          cart: cart,
          order: nil,
          amount: 10,
          status: 'failed',
          response_code: nil
        )

        expect(cart.reload).to be_payment_session_settled
      end

      it 'does not fence a cart for an offline payment awaiting checkout' do
        Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          response_code: 'BGS-10',
          cart: cart,
          order: nil,
          amount: 10,
          status: 'checkout'
        )

        expect(cart.reload).not_to be_completion_claimed
      end
    end
  end

  describe '#checkout_steps' do
    let(:cart) { Spree::Cart.new(currency: 'USD', store: store) }

    before { allow(cart).to receive_messages(delivery_step_required?: true) }

    context 'when confirmation not required' do
      before do
        allow(cart).to receive_messages confirmation_required?: false
        allow(cart).to receive_messages payment_required?: true
      end

      specify do
        expect(cart.checkout_steps).to eq(%w(address delivery payment complete))
      end
    end

    context 'when confirmation required' do
      before do
        allow(cart).to receive_messages confirmation_required?: true
        allow(cart).to receive_messages payment_required?: true
      end

      specify do
        expect(cart.checkout_steps).to eq(%w(address delivery payment confirm complete))
      end
    end

    context 'when delivery not required' do
      before { allow(cart).to receive_messages delivery_step_required?: false }

      specify do
        expect(cart.checkout_steps).to eq(%w(address complete))
      end
    end

    context 'when payment not required' do
      before { allow(cart).to receive_messages payment_required?: false }

      specify do
        expect(cart.checkout_steps).to eq(%w(address delivery complete))
      end
    end
  end

  describe '#current_checkout_step' do
    let(:cart) { Spree::Cart.new(currency: 'USD', store: store) }
    let(:unmet) { [] }

    before do
      allow(cart).to receive_messages(delivery_step_required?: true, payment_required?: true,
                                      confirmation_required?: false)
      allow(Spree::Checkout::Requirements).to receive(:new).with(cart).
        and_return(instance_double(Spree::Checkout::Requirements, call: unmet))
    end

    context 'when something is still outstanding' do
      let(:unmet) { [{ step: 'delivery', field: 'delivery_method' }] }

      it 'reports the step that thing belongs to' do
        expect(cart.current_checkout_step).to eq('delivery')
      end
    end

    context 'when the missing thing is the basket itself' do
      let(:unmet) { [{ step: 'cart', field: 'line_items' }] }

      it 'reports address, since the customer never sees a cart step' do
        expect(cart.current_checkout_step).to eq('address')
      end
    end

    context 'when nothing is outstanding' do
      it 'waits on the last step rather than reporting completion' do
        expect(cart.current_checkout_step).to eq('payment')
      end

      it 'waits on confirm where the checkout advertises a review pass' do
        allow(cart).to receive_messages(confirmation_required?: true)

        expect(cart.current_checkout_step).to eq('confirm')
      end

      it 'reports complete once the cart has actually completed' do
        allow(cart).to receive_messages(completed?: true)

        expect(cart.current_checkout_step).to eq('complete')
      end
    end
  end

  describe '#checkout_step_index' do
    let(:cart) { Spree::Cart.new(currency: 'USD', store: store) }

    before { allow(cart).to receive_messages(delivery_step_required?: true) }

    it 'always returns an integer' do
      expect(cart.checkout_step_index('imnotthere')).to be_a Integer
      expect(cart.checkout_step_index('delivery')).to be > 0
    end
  end

  describe 'lifecycle events' do
    # The V3 cart serializer resolves by convention when spree_api is loaded;
    # core's dummy app only sees the fallback payload.
    it 'carries the prefixed id in the event payload' do
      cart = spree_carts(:empty)

      expect(cart.event_payload[:id]).to eq(cart.prefixed_id)
    end
  end

  describe 'readonly after completion' do
    let(:cart) { spree_carts(:empty) }

    it 'rejects every write path once completed' do
      cart.update_columns(completed_at: Time.current)

      reloaded = Spree::Cart.find(cart.id)
      expect(reloaded).to be_readonly
      expect { reloaded.update!(email: 'x@example.com') }.to raise_error(ActiveRecord::ReadOnlyRecord)
      expect { reloaded.update_columns(email: 'x@example.com') }.to raise_error(ActiveRecord::ReadOnlyRecord)
      expect { reloaded.touch }.to raise_error(ActiveRecord::ReadOnlyRecord)
      expect { reloaded.destroy }.to raise_error(ActiveRecord::ReadOnlyRecord)
    end

    it 'lets the completion write through and locks the instance after it' do
      expect { cart.update_columns(completed_at: Time.current) }.not_to raise_error
      expect(cart).to be_readonly
    end
  end

  describe 'lifecycle' do
    without_record_fixtures

    it 'scopes complete/incomplete on completed_at' do
      incomplete = Spree::Cart.create!(currency: 'USD')
      complete = Spree::Cart.create!(currency: 'USD', completed_at: Time.current)

      expect(described_class.complete).to contain_exactly(complete)
      expect(described_class.incomplete).to contain_exactly(incomplete)
    end
  end

  describe '#orderable_variants' do
    let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
    let(:catalog) { Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store) }
    let(:listed) { spree_products(:shirt) }
    let(:hidden) { spree_products(:cap) }
    let(:cart) { spree_carts(:empty).tap { |cart| cart.update!(customer: customer) } }

    before do
      Spree::CatalogProduct.create!(catalog: catalog, product: listed)
      Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)
      Spree::CompanyMembership.create!(company: company, customer: customer)
    end

    it "narrows to the catalogs of the buyer's company" do
      expect(cart.orderable_variants).to include(listed.default_variant)
      expect(cart.orderable_variants).not_to include(hidden.default_variant)
    end

    # A buyer in two companies has no sole standing, so only the company the
    # cart names can say which agreement applies.
    it 'answers from the company the cart is for' do
      other_company = Spree::Company.create!(name: 'Acme Corp 2', store: store)
      other_catalog = Spree::Catalog.create!(name: 'Wholesale Catalog 2', active: true, store: store)
      Spree::CatalogProduct.create!(catalog: other_catalog, product: hidden)
      Spree::CatalogAssignment.create!(catalog: other_catalog, assignable: other_company)
      Spree::CompanyMembership.create!(company: other_company, customer: customer)
      cart.update!(company: other_company)

      expect(cart.orderable_variants).to include(hidden.default_variant)
      expect(cart.orderable_variants).not_to include(listed.default_variant)
    end

    it "leaves out a catalog product not published on the cart's channel" do
      listed.product_publications.destroy_all

      expect(cart.orderable_variants).not_to include(listed.default_variant)
    end

    it "leaves out a product whose publication on the cart's channel has ended" do
      listed.product_publications.update_all(unpublished_at: 1.hour.ago)

      expect(cart.orderable_variants).not_to include(listed.default_variant)
    end
  end

  describe '#remove_out_of_stock_items!' do
    let(:cart) { spree_carts(:filled).tap { |cart| cart.update!(customer: customer) } }

    context 'when all items are in stock' do
      it 'does not remove any items' do
        expect { cart.remove_out_of_stock_items! }.not_to change { cart.line_items.count }
      end

      it 'sets warnings to empty array' do
        cart.remove_out_of_stock_items!
        expect(cart.warnings).to eq([])
      end
    end

    context 'when an item is out of stock' do
      before do
        cart.line_items.first.variant.stock_levels.update_all(count_on_hand: 0, backorderable: false)
      end

      it 'removes the out of stock item' do
        expect { cart.remove_out_of_stock_items! }.to change { cart.reload.line_items.count }.by(-1)
      end

      it 'populates warnings with structured data' do
        cart.remove_out_of_stock_items!
        expect(cart.warnings.length).to eq(1)
        expect(cart.warnings.first[:code]).to eq('line_item_removed')
        expect(cart.warnings.first[:message]).to be_present
        expect(cart.warnings.first[:variant_id]).to start_with('variant_')
        expect(cart.warnings.first[:line_item_id]).to start_with('li_')
      end
    end

    context 'when a product is discontinued' do
      before do
        cart.line_items.first.product.update_columns(status: 'discontinued')
      end

      it 'removes the item and populates warnings' do
        cart.remove_out_of_stock_items!
        expect(cart.warnings.length).to eq(1)
        expect(cart.warnings.first[:code]).to eq('line_item_removed')
      end
    end

    it 'uses the configured remove out of stock items service' do
      custom_service = Class.new(Spree::Carts::RemoveOutOfStockItems)
      allow(Spree).to receive(:cart_remove_out_of_stock_items_service).and_return(custom_service)
      expect(custom_service).to receive(:call).with(cart: cart).and_call_original

      cart.remove_out_of_stock_items!
    end
  end

  describe '#coupon_code=' do
    it 'normalizes to a stripped, lowercased code' do
      expect(Spree::Cart.new(currency: 'USD', coupon_code: '  SAVE10  ').read_attribute(:coupon_code)).to eq('save10')
    end

    it 'tolerates nil' do
      expect(Spree::Cart.new(currency: 'USD', coupon_code: nil).read_attribute(:coupon_code)).to be_nil
    end
  end

  describe '#number' do
    it 'mirrors the prefixed id (deprecated API bridge)' do
      cart = spree_carts(:empty)

      expect(cart.number).to eq(cart.prefixed_id)
    end
  end

  describe '#name' do
    it 'returns the billing address full name' do
      bill_address = Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '1 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        firstname: 'John',
        lastname: 'Doe'
      )
      cart = spree_carts(:empty).tap { |cart| cart.update!(bill_address: bill_address) }

      expect(cart.name).to eq('John Doe')
    end

    it 'falls back to the shipping address when billing is blank' do
      ship_address = Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '2 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        firstname: 'Jane',
        lastname: 'Roe'
      )
      cart = spree_carts(:empty).tap { |cart| cart.update!(bill_address: nil, ship_address: ship_address) }

      expect(cart.name).to eq('Jane Roe')
    end

    it 'is nil with no addresses' do
      expect(Spree::Cart.new(currency: 'USD', store: store, bill_address: nil, ship_address: nil).name).to be_nil
    end
  end

  describe 'open cart statuses' do
    without_record_fixtures

    let!(:abandoned) do
      Spree::Cart.create!(
        currency: 'USD',
        store: store
      ).tap { |cart| cart.update_columns(updated_at: 25.hours.ago) }
    end
    let!(:active) do
      Spree::Cart.create!(
        currency: 'USD',
        store: store
      ).tap { |cart| cart.update_columns(updated_at: 23.hours.ago) }
    end
    let!(:completed) do
      Spree::Cart.create!(
        currency: 'USD',
        store: store
      ).tap { |cart| cart.update_columns(completed_at: 2.days.ago, updated_at: 2.days.ago) }
    end

    it "reads an open cart's status either side of the store's window, and none for a completed cart" do
      expect([abandoned, active, completed].map(&:cart_status)).to eq(['abandoned', 'active', nil])
    end

    it 'lists the abandoned carts, and counts them' do
      expect(described_class.abandoned).to contain_exactly(abandoned)
      expect(described_class.abandoned.count).to eq(1)
    end

    it 'reads the window from the current store' do
      allow(store).to receive(:preferred_abandoned_cart_after_hours).and_return(12)

      Spree::Current.set(store: store) do
        expect(described_class.abandoned).to contain_exactly(abandoned, active)
        expect(active.cart_status).to eq('abandoned')
      end
    end

    it 'judges the statuses and the status filter by one cutoff for the unit of work' do
      allow(store).to receive(:abandoned_cart_cutoff).and_call_original

      Spree::Current.set(store: store) do
        described_class.incomplete.ransack(with_status: ['abandoned']).result.map(&:cart_status)
      end

      expect(store).to have_received(:abandoned_cart_cutoff).once
    end

    it 'filters by status through Ransack, never reaching a completed cart' do
      expect(described_class.ransack(with_status: ['abandoned']).result).to contain_exactly(abandoned)
      expect(described_class.ransack(with_status: ['active']).result).to contain_exactly(active)
      expect(described_class.ransack(with_status: %w[active abandoned]).result).to contain_exactly(abandoned, active)
      expect(described_class.ransack(with_status: ['converted']).result).to be_empty
    end

    it 'keeps the token and completion filters for the storefront alone, whatever the search is run as' do
      expect(described_class.ransackable_attributes(:store)).to include('token', 'completed_at')
      expect(described_class.ransackable_attributes).not_to include('token', 'completed_at')
      expect(described_class.ransackable_attributes(Object.new)).not_to include('token', 'completed_at')
    end
  end

  describe 'who to contact about a cart' do
    without_record_fixtures

    let(:customer) do
      Spree.customer_class.create!(
        password: 'secret123',
        email: 'member@example.com',
        first_name: 'Grace',
        last_name: 'Hopper'
      )
    end
    let!(:guest_with_email) do
      Spree::Cart.create!(
        currency: 'USD',
        store: store,
        email: 'guest@example.com',
        bill_address: nil,
        ship_address: nil
      )
    end
    let!(:signed_in) do
      Spree::Cart.create!(
        currency: 'USD',
        store: store,
        email: nil,
        customer: customer,
        bill_address: nil,
        ship_address: nil
      )
    end
    let!(:anonymous) { Spree::Cart.create!(currency: 'USD', store: store, email: nil, bill_address: nil, ship_address: nil) }

    it "falls back to the signed-in customer's email and name" do
      expect(signed_in.contact_email).to eq('member@example.com')
      expect(signed_in.contact_name).to eq('Grace Hopper')
      expect(guest_with_email.contact_email).to eq('guest@example.com')
      expect([anonymous.contact_email, anonymous.contact_name]).to eq([nil, nil])
    end

    it 'filters to the carts someone can be reached about, and to the rest' do
      expect(described_class.ransack(contactable: true).result).to contain_exactly(guest_with_email, signed_in)
      expect(described_class.ransack(contactable: 'false').result).to contain_exactly(anonymous)
    end

    it "searches the cart's email and the customer's" do
      expect(described_class.ransack(search: 'member@').result).to contain_exactly(signed_in)
      expect(described_class.ransack(search: 'GUEST@example').result).to contain_exactly(guest_with_email)
      expect(described_class.ransack(search: 'nobody').result).to be_empty
    end

    it 'finds a cart by its id, with or without the prefix, and only that one' do
      reference = signed_in.prefixed_id.delete_prefix('cart_')

      expect(described_class.ransack(search: reference).result).to contain_exactly(signed_in)
      expect(described_class.ransack(search: " #{signed_in.prefixed_id} ").result).to contain_exactly(signed_in)
      expect(described_class.ransack(search: reference.swapcase).result).not_to include(signed_in)
      expect(described_class.ransack(search: "#{reference}a").result).not_to include(signed_in)
    end

    it 'keeps these filters out of the storefront' do
      expect(described_class.ransackable_scopes(:store)).not_to include('contactable', 'search', 'with_status')
    end
  end

  describe '#preferred_stock_location' do
    let(:cart) { spree_carts(:empty) }
    let(:pickup_location) do
      Spree::StockLocation.create!(
        name: 'Location 1',
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        pickup_enabled: true
      )
    end

    it 'persists the pickup choice' do
      cart.update!(preferred_stock_location_id: pickup_location.id)

      expect(cart.reload.preferred_stock_location).to eq(pickup_location)
    end
  end

  describe '#recalculate_totals!' do
    it 'runs the configured totals workflow on itself' do
      cart = spree_carts(:empty)

      expect(Spree.cart_recalculate_totals_workflow).to receive(:call).with(cart: cart)
      cart.recalculate_totals!
    end
  end

  describe '#outstanding_balance' do
    it 'is total minus payment_total (carts never net refunds)' do
      expect(Spree::Cart.new(currency: 'USD', total: 100, payment_total: 40).outstanding_balance).to eq(60)
    end
  end

  describe '#rotate_token!' do
    let(:cart) { spree_carts(:empty) }
    let!(:old_token) { cart.token }

    it 'replaces the token' do
      expect(cart.rotate_token!).not_to eq(old_token)
      expect(cart.reload.token).not_to eq(old_token)
      expect(cart.agent_handed_off_at).to be_nil
    end

    # A completion interrupted after its draft order was created: the old
    # token must not keep reading the purchase the cart turns into.
    it 'moves the token of a draft order and a group made from the cart' do
      order = Spree::Order.create!(store: store, customer: customer, token: old_token, cart: cart)
      group = Spree::OrderGroup.create!(
        customer: spree_customers(:jane),
        currency: 'USD',
        email: 'buyer@example.com',
        store: store,
        token: old_token,
        cart: cart
      )
      child = Spree::Order.create!(store: store, customer: customer, token: old_token, order_group: group)
      unrelated = spree_orders(:empty)

      new_token = cart.rotate_token!

      expect([order, group, child].map { |record| record.reload.token }).to all(eq(new_token))
      expect(unrelated.reload.token).not_to eq(new_token)
    end

    it 'records the first handoff of a cart an agent created, on the cart and its draft order' do
      agent_cart = Spree::Cart.create!(currency: 'USD', store: store, agent_user_agent: 'ExampleAgent/1.0')
      order = Spree::Order.create!(store: store, customer: customer, token: agent_cart.token, cart: agent_cart)

      agent_cart.rotate_token!
      handed_off_at = agent_cart.reload.agent_handed_off_at

      expect(handed_off_at).to be_present
      expect(order.reload.agent_handed_off_at).to eq(handed_off_at)

      agent_cart.rotate_token!
      expect(agent_cart.reload.agent_handed_off_at).to eq(handed_off_at)
    end
  end

  describe 'the agent behind a cart' do
    it 'keeps the columns the cart was created with' do
      cart = Spree::Cart.create!(currency: 'USD', store: store, agent_user_agent: 'ExampleAgent/1.0', agent_verified: true)

      begin
        cart.update(agent_user_agent: 'Other/2.0', agent_verified: false)
      rescue ActiveRecord::ReadonlyAttributeError
        # Raised where the app sets raise_on_assign_to_attr_readonly.
      end

      expect(cart.reload).to have_attributes(agent_user_agent: 'ExampleAgent/1.0', agent_verified: true)
    end

    it 'names the agent only when a user agent or profile address is given' do
      profile = 'https://agent.example.com/profile'
      named = described_class.agent_attributes_from(user_agent: 'ExampleAgent/1.0', profile_url: profile, verified: 'true')
      unsure = described_class.agent_attributes_from(user_agent: 'ExampleAgent/1.0', profile_url: nil, verified: 'yes')

      expect(named).to eq(agent_user_agent: 'ExampleAgent/1.0', agent_profile_url: profile, agent_verified: true)
      expect(unsure).to include(agent_verified: false)
      expect(described_class.agent_attributes_from(user_agent: '', profile_url: nil, verified: 'true')).to eq({})
    end

    it 'cuts a long user agent and drops a profile address that does not fit' do
      attributes = described_class.agent_attributes_from(
        user_agent: "ExampleAgent/1.0 #{'x' * 300}", profile_url: "https://agent.example.com/#{'p' * 300}", verified: nil
      )

      expect(attributes[:agent_user_agent].length).to eq(255)
      expect(attributes[:agent_profile_url]).to be_nil
      expect(described_class.agent_attributes_from(user_agent: nil, profile_url: "https://a.example.com/#{'p' * 300}", verified: nil)).to eq({})
    end

    describe '#agent_name' do
      it 'is the host of the profile address' do
        cart = Spree::Cart.new(
          currency: 'USD',
          agent_profile_url: 'https://agent.example.com/.well-known/ucp',
          agent_user_agent: 'ExampleAgent/1.0'
        )

        expect(cart.agent_name).to eq('agent.example.com')
      end

      it 'is otherwise the product name in the user agent' do
        expect(Spree::Cart.new(
          currency: 'USD',
          agent_user_agent: 'ExampleAgent/1.0 (+https://example.com)'
        ).agent_name).to eq('ExampleAgent')
        expect(Spree::Cart.new(
          currency: 'USD',
          agent_user_agent: 'Mozilla/5.0 (compatible; ExampleBot/2.1; +https://example.com)'
        ).agent_name).to eq('ExampleBot')
      end

      it 'is nil when no agent created the cart' do
        expect(Spree::Cart.new(currency: 'USD', agent_profile_url: 'not a url').agent_name).to be_nil
        expect(Spree::Cart.new(currency: 'USD').agent_name).to be_nil
      end
    end
  end

  describe '#discount_codes' do
    it 'lists the codes of its promotions and an entered code waiting to qualify, lowercased' do
      cart = spree_carts(:empty)
      promotion = Spree::Promotion.create!(name: 'Promo', starts_at: 1.hour.ago, code: 'SAVE10', store: store)
      cart.promotions << promotion
      cart.update_column(:coupon_code, 'later5')

      expect(cart.discount_codes).to contain_exactly('save10', 'later5')
    end
  end

  describe '#associate_customer!' do
    let(:cart) { spree_carts(:empty).tap { |cart| cart.update!(customer: nil, email: nil) } }
    let(:user) do
      Spree.customer_class.create!(
        email: 'customer2@example.com',
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        ship_address: spree_addresses(:home),
        bill_address: spree_addresses(:office)
      )
    end

    it 'binds the user, takes the email and copies valid default addresses' do
      cart.associate_customer!(user)

      expect(cart.reload.customer).to eq(user)
      expect(cart.email).to eq(user.email)
      expect(cart.bill_address_id).to eq(user.bill_address_id)
    end

    it 'keeps an existing email when override is disabled' do
      cart.update!(email: 'original@example.com')

      cart.associate_customer!(user, false)

      expect(cart.reload.email).to eq('original@example.com')
    end
  end

  describe '#merge!' do
    it 'runs the configured merge workflow and reloads' do
      cart = spree_carts(:empty)
      other_cart = spree_carts(:other_empty)
      workflow = class_double(Spree::Carts::Merge).as_stubbed_const

      expect(workflow).to receive(:call).with(cart: cart, other_cart: other_cart, customer: nil)

      cart.merge!(other_cart)
    end
  end

  describe 'delivery proposals' do
    let(:country) { @default_country }
    let(:state) { country.states.first }
    let!(:zone) { Spree::Zone.create!(name: 'Zone 1') }
    let!(:shipping_method) do
      Spree::DeliveryMethod.create!(
        name: 'UPS Ground 1',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
      ).tap do |method|
        method.calculator.preferred_amount = 5
        method.calculator.save
      end
    end
    let(:ship_address) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '3 Lovely Street',
        city: 'New York',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        country_code: country.iso,
        state_code: state.abbr
      )
    end
    let(:cart) { spree_carts(:filled).tap { |cart| cart.update!(ship_address: ship_address, email: 'buyer@example.com') } }
    let(:express) do
      Spree::DeliveryMethod.create!(
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
        name: 'Express'
      ).tap do |method|
        method.calculator.preferred_amount = 15
        method.calculator.save
      end
    end

    def choose(delivery_method)
      fulfillment = cart.fulfillments.reload.first
      fulfillment.selected_delivery_rate_id = fulfillment.delivery_rates.find_by!(delivery_method: delivery_method).id
    end

    describe '#rebuild_fulfillments!' do
      it 'builds cart-owned proposals from the current items and address' do
        cart.rebuild_fulfillments!

        expect(cart.fulfillments).to be_present
        expect(cart.fulfillments.map(&:order_id).uniq).to eq([nil])
        expect(cart.fulfillments.first.address_id).to eq(ship_address.id)
        expect(cart.fulfillments.first.delivery_rates).to be_present
      end

      it 'prices each proposal at its selected rate' do
        cart.rebuild_fulfillments!

        fulfillment = cart.fulfillments.first
        expect(fulfillment.selected_delivery_rate.cost).to eq(5)
        expect(fulfillment.reload.cost).to eq(5)
      end

      it 'keeps the delivery method the customer chose' do
        express
        cart.rebuild_fulfillments!
        choose(express)

        cart.rebuild_fulfillments!

        fulfillment = cart.fulfillments.first
        expect(fulfillment.selected_delivery_rate.delivery_method).to eq(express)
        expect(fulfillment.cost).to eq(15)
      end

      it 'falls back to the default when the chosen method is no longer offered' do
        express
        cart.rebuild_fulfillments!
        choose(express)
        express.destroy

        cart.rebuild_fulfillments!

        fulfillment = cart.fulfillments.first
        expect(fulfillment.selected_delivery_rate.delivery_method).to eq(shipping_method)
        expect(fulfillment.cost).to eq(5)
      end

      it 'is idempotent and never touches a completed cart' do
        cart.rebuild_fulfillments!
        expect { cart.rebuild_fulfillments! }.not_to change { cart.fulfillments.count }

        cart.update_columns(completed_at: Time.current)
        expect(Spree::Cart.find(cart.id).rebuild_fulfillments!).to be_nil
      end

      context 'without a destination' do
        let(:cart) { spree_carts(:filled).tap { |cart| cart.update!(email: 'buyer@example.com') } }
        let!(:pickup_location) do
          Spree::StockLocation.create!(
            name: 'Location 2',
            country_code: 'US',
            state_code: 'NY',
            active: true,
            backorderable_default: true,
            propagate_all_variants: false,
            pickup_enabled: true,
            pickup_stock_policy: 'any',
            store: store
          )
        end

        before do
          Spree::DeliveryMethod.create!(
            name: 'Store pickup 1',
            fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
            calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0),
            store: store
          )
        end

        it 'proposes nothing rather than preselecting pickup' do
          cart.rebuild_fulfillments!

          expect(cart.fulfillments).to be_empty
          expect(cart.shipping_address_required?).to be(true)
        end

        it 'proposes nothing when an item is added' do
          Spree.cart_add_item_workflow.call(cart: cart, variant: cart.line_items.first.variant, quantity: 1)

          expect(cart.fulfillments.reload).to be_empty
        end

        it 'proposes pickup once the customer chooses a pickup location' do
          cart.update!(preferred_stock_location_id: pickup_location.id)

          cart.rebuild_fulfillments!

          expect(cart.fulfillments.first.selected_delivery_rate.delivery_method).to be_pickup
        end

        it 'proposes straight away when no item ships to an address' do
          digital = Spree::DeliveryProfiles::Digital.create!(name: 'Digital', store: store)
          ebook = Spree::Product.create!(
            name: 'Ebook',
            status: 'active',
            store: store,
            track_inventory: false,
            delivery_profile: digital,
            prices: [{ currency: 'USD', amount: 19.99 }]
          )
          cart.line_items.first.update!(variant: ebook.default_variant)
          Spree::DeliveryMethod.create!(
            name: 'Download',
            store: store,
            delivery_profile: digital,
            fulfillment_provider: 'Spree::FulfillmentProvider::Digital',
            calculator: Spree::Calculator::Shipping::DigitalDelivery.new
          )

          cart.rebuild_fulfillments!

          expect(cart.fulfillments).to be_present
        end
      end
    end

    describe '#refresh_stale_delivery_rates!' do
      before do
        spree_delivery_methods(:ups, :fedex, :dhl).each { |method| method.update!(storefront_visible: false) }
        express.update!(storefront_visible: false)
        cart.recalculate_for_address_change!
        quoted_a_while_ago
      end

      # Backdated rather than travelled: only the order of the two moments matters.
      def quoted_a_while_ago
        Spree::DeliveryMethod.with_deleted.update_all(updated_at: 2.hours.ago)
        Spree::DeliveryRate.where(fulfillment: cart.fulfillments).update_all(created_at: 1.hour.ago)
      end

      def create_payment_session(**attributes)
        Spree::PaymentSessions::Bogus.create!(
          cart: cart,
          amount: cart.total,
          currency: cart.currency,
          payment_method: spree_payment_methods(:credit_card),
          external_id: 'bogus_1',
          **attributes
        )
      end

      def offered_methods
        cart.fulfillments.reload.flat_map(&:delivery_rates).map(&:delivery_method)
      end

      it 'leaves the delivery options alone while no delivery method changed' do
        expect(cart).not_to be_delivery_rates_stale
        expect(cart).not_to receive(:rebuild_fulfillments!)

        expect(cart.refresh_stale_delivery_rates!).to be(false)
      end

      it 'offers a method shown again after the options were quoted' do
        expect(offered_methods).to eq([shipping_method])

        express.update!(storefront_visible: true)

        expect(cart).to be_delivery_rates_stale
        expect(cart.refresh_stale_delivery_rates!).to be(true)
        expect(offered_methods).to contain_exactly(shipping_method, express)
        expect(cart.fulfillments.first.selected_delivery_rate.delivery_method).to eq(shipping_method)
        expect(cart).not_to be_delivery_rates_stale
      end

      it 'moves the choice to the default rate when the chosen method is hidden, and reprices the delivery' do
        express.update!(storefront_visible: true)
        cart.refresh_stale_delivery_rates!
        choose(express)
        quoted_a_while_ago

        express.update!(storefront_visible: false)
        cart.refresh_stale_delivery_rates!

        expect(offered_methods).to eq([shipping_method])
        expect(cart.fulfillments.first.selected_delivery_rate.delivery_method).to eq(shipping_method)
        expect(cart.reload.delivery_total).to eq(5)
      end

      it 'keeps the pickup point chosen for a method that is still selected' do
        point = { 'external_id' => 'locker-1', 'name' => 'Locker 1' }
        cart.fulfillments.first.update_columns(pickup_point_data: point)

        express.update!(storefront_visible: true)
        cart.refresh_stale_delivery_rates!

        expect(cart.fulfillments.reload.first.pickup_point_data).to eq(point)
      end

      it 'quotes again when a method is repriced or deleted' do
        shipping_method.calculator.update!(preferred_amount: 7)
        cart.refresh_stale_delivery_rates!
        expect(cart.fulfillments.first.selected_delivery_rate.cost).to eq(7)

        quoted_a_while_ago
        express.update!(storefront_visible: true)
        cart.refresh_stale_delivery_rates!
        quoted_a_while_ago
        express.destroy

        expect(cart).to be_delivery_rates_stale
      end

      it 'keeps the quoted delivery while the buyer may be paying for it at the gateway' do
        session = create_payment_session(status: 'pending')
        shipping_method.calculator.update!(preferred_amount: 9)

        expect(cart).not_to be_delivery_rates_stale
        expect(cart.refresh_stale_delivery_rates!).to be(false)
        expect(cart.fulfillments.first.selected_delivery_rate.cost).to eq(5)

        session.update_columns(status: 'failed')
        expect(cart).to be_delivery_rates_stale
      end

      it 'quotes again once the payment session has expired' do
        create_payment_session(status: 'expired', expires_at: 1.hour.ago)
        shipping_method.calculator.update!(preferred_amount: 9)

        expect(cart).to be_delivery_rates_stale
      end

      it 'ignores delivery methods of other stores and completed carts' do
        other_store = spree_stores(:other)
        Spree::DeliveryMethod.create!(
          name: 'UPS Ground 3',
          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
          store: other_store,
          delivery_profile: other_store.default_delivery_profile
        )
        expect(cart).not_to be_delivery_rates_stale

        express.update!(storefront_visible: true)
        cart.update_columns(completed_at: Time.current)
        expect(Spree::Cart.find(cart.id)).not_to be_delivery_rates_stale
      end
    end

    describe '#prune_undeliverable_fulfillments!' do
      it 'drops proposals with no delivery rates and records a warning per line item' do
        cart.rebuild_fulfillments!
        cart.fulfillments.each { |fulfillment| fulfillment.delivery_rates.delete_all }

        cart.prune_undeliverable_fulfillments!

        expect(cart.fulfillments.reload).to be_empty
        expect(cart.warnings.map { |warning| warning[:code] }).to include('delivery_unavailable')
      end

      # A free rate is still a rate: pruning is about having nothing to offer,
      # never about what the offer costs.
      it 'keeps a proposal whose only delivery rate is free' do
        shipping_method.calculator.update!(preferred_amount: 0)

        cart.rebuild_fulfillments!

        fulfillment = cart.fulfillments.first
        expect(fulfillment.selected_delivery_rate.cost).to eq(0)
        expect(fulfillment).to be_free
        expect(cart.warnings).to be_blank
        expect(cart.ensure_available_delivery_rates).to be(true)
      end
    end

    describe '#ensure_available_delivery_rates' do
      it 'errors when there are no deliverable proposals' do
        expect(cart.ensure_available_delivery_rates).to be(false)
        expect(cart.errors[:base]).to be_present

        cart.errors.clear
        cart.rebuild_fulfillments!
        expect(cart.ensure_available_delivery_rates).to be(true)
      end
    end

    describe '#set_fulfillments_cost' do
      it 'persists the delivery total and grand total from fulfillment costs' do
        cart.rebuild_fulfillments!
        cart.recalculate_totals!

        cart.set_fulfillments_cost

        expect(cart.reload.delivery_total).to eq(cart.fulfillments.sum(&:cost))
        expect(cart.total).to eq(cart.item_total + cart.delivery_total + cart.adjustment_total)
      end
    end

    describe '#ensure_updated_fulfillments' do
      it 'rebuilds for open carts and skips completed ones' do
        expect(cart).to receive(:rebuild_fulfillments!)
        cart.ensure_updated_fulfillments

        cart.update_columns(completed_at: Time.current)
        completed = Spree::Cart.find(cart.id)
        expect(completed).not_to receive(:rebuild_fulfillments!)
        completed.ensure_updated_fulfillments
      end

      it 'keeps the chosen delivery and its price when an item is added after the address' do
        express
        cart.recalculate_for_address_change!
        choose(express)

        Spree.cart_add_item_workflow.call(cart: cart, variant: cart.line_items.first.variant, quantity: 1)

        expect(cart.fulfillments.reload.first.selected_delivery_rate.delivery_method).to eq(express)
        expect(cart.reload.delivery_total).to eq(15)
      end

      context 'with a discount code applied' do
        let(:promotion) { Spree::Promotion.create!(name: 'Promo', code: 'SAVE', starts_at: 1.hour.ago, store: store) }

        def apply_code_and_add_item
          cart.recalculate_for_address_change!
          cart.coupon_code = promotion.code
          Spree::PromotionHandler::Coupon.new(cart).apply

          Spree.cart_add_item_workflow.call(cart: cart, variant: cart.line_items.first.variant, quantity: 1)
          cart.reload
        end

        it 'keeps both the order discount and the delivery charge' do
          Spree::Promotion::Actions::CreateAdjustment.create!(
            promotion: promotion,
            calculator: Spree::Calculator::FlatRate.new(preferred_amount: 10)
          )
          apply_code_and_add_item

          expect(cart.delivery_total).to eq(5)
          expect(cart.discount_total).to eq(-10)
          expect(cart.total).to eq(cart.item_total + 5 - 10)
        end

        # The rebuild deletes the old proposal's discount, so free shipping has
        # to be written again against the new proposal's cost.
        it 'keeps a free-shipping code covering the whole delivery charge' do
          Spree::Promotion::Actions::FreeShipping.create!(promotion: promotion)
          apply_code_and_add_item

          expect(cart.delivery_total).to eq(5)
          expect(cart.discount_total).to eq(-5)
          expect(cart.total).to eq(cart.item_total)
        end
      end
    end

    describe '#recalculate_for_address_change!' do
      it 'reprices items, rebuilds proposals and recalculates totals' do
        cart.recalculate_for_address_change!

        expect(cart.fulfillments.reload).to be_present
        expect(cart.reload.delivery_total).to be > 0
        expect(cart.total).to eq(cart.item_total + cart.delivery_total + cart.adjustment_total)
      end

      # A guest's address edit updates the row in place, so its id alone cannot
      # tell a new destination from the old one.
      it 'starts from the default rate when the address is edited in place' do
        express
        cart.recalculate_for_address_change!
        choose(express)
        cart.ship_address.update!(address1: '5 Edited Way')

        cart.recalculate_for_address_change!

        expect(cart.fulfillments.reload.first.selected_delivery_rate.delivery_method).to eq(shipping_method)
        expect(cart.reload.delivery_total).to eq(5)
      end

      # The re-price used to be computed into memory and dropped: nothing here
      # saves the line items, and the recalculation that follows resets the
      # association cache. A destination change has to leave the new figure in the
      # column, or the customer is charged the price quoted for the old country.
      it 'persists the repriced line item, not just the in-memory attribute' do
        line_item = cart.line_items.first
        line_item.update_columns(price: 1)

        cart.recalculate_for_address_change!

        expect(cart.line_items.reload.first.price).not_to eq(1)
        expect(line_item.reload.price).to eq(line_item.variant.price_for(
          Spree::Pricing::Context.from_order(line_item.variant, cart)
        ).amount)
      end
    end
  end
end
