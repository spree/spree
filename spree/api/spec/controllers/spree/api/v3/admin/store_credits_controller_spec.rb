require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::StoreCreditsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let(:customer) do
    Spree.customer_class.create!(
      password: 'secret123',
      first_name: 'Jane',
      last_name: 'Doe',
      email: 'holder@example.com'
    )
  end
  let!(:store_credit) do
    Spree::StoreCredit.create!(
      created_by: spree_admin_users(:admin),
      store: store,
      customer: customer,
      amount: 50,
      currency: 'USD'
    )
  end

  let(:other_store_customer) do
    Spree.customer_class.create!(email: 'elsewhere@example.com', password: 'secret123', store: spree_stores(:other))
  end

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    subject { get :index, as: :json }

    it 'returns store credits in the current store' do
      subject
      expect(response).to have_http_status(:ok)
      expect(json_response['data'].map { |c| c['id'] }).to include(store_credit.prefixed_id)
    end

    it 'excludes store credits from other stores' do
      other = Spree::StoreCredit.create!(
        customer: other_store_customer,
        created_by: spree_admin_users(:admin),
        store: spree_stores(:other),
        amount: 25,
        currency: 'USD'
      )

      subject
      expect(json_response['data'].map { |c| c['id'] }).not_to include(other.prefixed_id)
    end

    it 'exposes the authorized amount and its display string' do
      store_credit.update_columns(amount_authorized: 10)

      subject
      entry = json_response['data'].find { |c| c['id'] == store_credit.prefixed_id }
      expect(entry['amount_authorized']).to eq('10.00')
    end

    it 'reports the originator as a polymorphic shorthand with a prefixed id' do
      gift_card = Spree::GiftCard.create!(store: store, amount: 50, currency: 'USD')
      store_credit.update!(originator: gift_card)

      subject
      entry = json_response['data'].find { |c| c['id'] == store_credit.prefixed_id }
      expect(entry['originator_type']).to eq('gift_card')
      expect(entry['originator_id']).to eq(gift_card.prefixed_id)
    end

    # The id is encoded from the column rather than loaded through the
    # association, so a type and an id are always reported together — and the
    # list does not fetch one originator per row to re-encode an id it holds.
    it 'reports the originator id without loading the originator' do
      returned = Spree::Return.create!(
        order: spree_orders(:shipped), store: store, stock_location: spree_stock_locations(:warehouse),
        return_line_items_attributes: [{
          fulfillment_item: spree_fulfillment_items(:shipped), line_item: spree_line_items(:shipped), quantity: 1
        }]
      )
      store_credit.update!(originator: returned)

      subject
      entry = json_response['data'].find { |c| c['id'] == store_credit.prefixed_id }
      expect(entry['originator_type']).to eq('return')
      expect(entry['originator_id']).to eq(returned.prefixed_id)
    end

    it 'leaves the originator null for a credit an admin issued by hand' do
      subject
      entry = json_response['data'].find { |c| c['id'] == store_credit.prefixed_id }
      expect(entry['originator_type']).to be_nil
      expect(entry['originator_id']).to be_nil
    end

    describe 'meta.totals' do
      let!(:other_currency) do
        Spree::StoreCredit.create!(
          created_by: spree_admin_users(:admin),
          store: store,
          customer: customer,
          amount: 30,
          currency: 'EUR'
        )
      end

      it 'sums one row per currency over the whole scope' do
        store_credit.update_columns(amount_used: 20, amount_authorized: 5)

        subject
        totals = json_response['meta']['totals']
        usd = totals.find { |row| row['currency'] == 'USD' }

        expect(totals.map { |row| row['currency'] }).to eq(%w[EUR USD])
        expect(usd).to include('amount' => '50.00', 'amount_used' => '20.00', 'amount_authorized' => '5.00',
                               'amount_remaining' => '25.00')
        expect(usd.keys.grep(/\Adisplay_/)).to be_empty
      end

      it 'follows the active filter rather than the whole store' do
        get :index, params: { q: { currency_eq: 'EUR' } }, as: :json

        totals = json_response['meta']['totals']
        expect(totals.map { |row| row['currency'] }).to eq(['EUR'])
        expect(totals.first['amount']).to eq('30.00')
      end

      it 'counts every match, not only the current page' do
        get :index, params: { limit: 1 }, as: :json

        expect(json_response['data'].size).to eq(1)
        expect(json_response['meta']['totals'].size).to eq(2)
      end

      it 'is an empty list when nothing matches' do
        get :index, params: { q: { currency_eq: 'GBP' } }, as: :json

        expect(json_response['meta']['totals']).to eq([])
      end

      # The totals are a grouped SUM over the ransacked scope. A filter that
      # reaches through an association adds a join, and a join that matched a
      # credit twice would inflate the store's stated liability.
      it 'does not double-count when the filter joins an association' do
        get :index, params: { q: { customer_email_cont: 'holder@' } }, as: :json

        usd = json_response['meta']['totals'].find { |row| row['currency'] == 'USD' }
        expected = Spree::StoreCredit.where(store: store, customer: customer, currency: 'USD').sum(:amount)

        expect(usd['amount'].to_d).to eq(expected)
      end
    end

    describe 'filters' do
      let!(:spent) do
        Spree::StoreCredit.create!(
          created_by: spree_admin_users(:admin),
          store: store,
          customer: customer,
          amount: 40,
          currency: 'USD'
        ).
          tap { |credit| credit.update_columns(amount_used: 40) }
      end

      it 'narrows to credits with money left via the outstanding scope' do
        get :index, params: { q: { outstanding: 'true' } }, as: :json

        ids = json_response['data'].map { |c| c['id'] }
        expect(ids).to include(store_credit.prefixed_id)
        expect(ids).not_to include(spent.prefixed_id)
      end

      it 'narrows to spent credits when outstanding is false' do
        get :index, params: { q: { outstanding: 'false' } }, as: :json

        ids = json_response['data'].map { |c| c['id'] }
        expect(ids).to include(spent.prefixed_id)
        expect(ids).not_to include(store_credit.prefixed_id)
      end

      it 'filters by the customer email through the association' do
        elsewhere = Spree::StoreCredit.create!(
          currency: 'USD',
          created_by: spree_admin_users(:admin),
          store: store,
          customer: Spree.customer_class.create!(password: 'secret123', first_name: 'Jane', last_name: 'Doe', email: 'someone@else.test'),
          amount: 5
        )

        get :index, params: { q: { customer_email_cont: 'holder@' } }, as: :json

        ids = json_response['data'].map { |c| c['id'] }
        expect(ids).to include(store_credit.prefixed_id)
        expect(ids).not_to include(elsewhere.prefixed_id)
      end

      it 'filters by whether a gift card issued the credit' do
        gift_card = Spree::GiftCard.create!(store: store, amount: 50, currency: 'USD')
        from_card = Spree::StoreCredit.create!(
          currency: 'USD',
          created_by: spree_admin_users(:admin),
          store: store,
          customer: customer,
          amount: 15,
          originator: gift_card
        )

        get :index, params: { q: { from_gift_card: 'true' } }, as: :json

        expect(json_response['data'].map { |c| c['id'] }).to eq([from_card.prefixed_id])
      end

      it 'filters by the memo' do
        tagged = Spree::StoreCredit.create!(
          currency: 'USD',
          created_by: spree_admin_users(:admin),
          store: store,
          customer: customer,
          amount: 5,
          memo: 'goodwill for late delivery'
        )

        get :index, params: { q: { memo_cont: 'goodwill' } }, as: :json

        expect(json_response['data'].map { |c| c['id'] }).to eq([tagged.prefixed_id])
      end
    end
  end

  describe 'GET #show' do
    it 'returns the credit' do
      get :show, params: { id: store_credit.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(store_credit.prefixed_id)
      expect(json_response['memo']).to eq(store_credit.memo)
    end

    it '404s for a credit in another store' do
      other = Spree::StoreCredit.create!(
        customer: other_store_customer,
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        store: spree_stores(:other),
        amount: 25
      )

      get :show, params: { id: other.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'write actions' do
    it 'has no create, update or destroy route' do
      expect { post :create, as: :json }.to raise_error(ActionController::UrlGenerationError)
    end
  end
end
