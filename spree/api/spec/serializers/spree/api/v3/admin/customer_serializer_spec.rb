# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::CustomerSerializer do
  let(:store) { @default_store }
  let(:customer) { create(:user) }
  let(:base_params) { { store: store, currency: 'USD' } }

  subject { described_class.new(customer, params: base_params).to_h }

  it 'returns the prefixed id' do
    expect(subject['id']).to eq(customer.prefixed_id)
  end

  describe 'customer_group_ids' do
    it 'is always present, even with no membership' do
      expect(subject['customer_group_ids']).to eq([])
    end

    it 'exposes group membership as prefixed ids' do
      group = create(:customer_group, store: store)
      customer.customer_groups << group

      expect(subject['customer_group_ids']).to contain_exactly(group.prefixed_id)
    end
  end

  # A record loaded without the aggregates (an update re-reads it) counts
  # its orders one query each, still for this store only.
  describe 'order aggregates' do
    before do
      create(:completed_order_with_totals, store: store, customer: customer).update_column(:total, 30)
      create(:completed_order_with_totals, store: create(:store), customer: customer).update_column(:total, 999)
    end

    it "counts the request store's orders only" do
      expect(subject).to include('orders_count' => 1, 'total_spent' => '30.00')
    end

    it "totals only the store's currency" do
      create(:completed_order_with_totals, store: store, customer: customer).update_columns(total: 50, currency: 'EUR')

      expect(subject).to include('orders_count' => 2, 'total_spent' => '30.00')
    end
  end

  describe 'companies' do
    let!(:company) { create(:company, store: store, name: 'Acme Corp') }

    before { create(:company_membership, company: company, customer: customer) }

    # Behind an expand rather than always on: the company payload counts each
    # node's children and members, which a customers list that is not showing
    # them should not pay for.
    it 'is omitted unless expanded' do
      expect(subject).not_to have_key('companies')
    end

    it 'embeds the memberships when expanded' do
      result = described_class.new(customer, params: base_params.merge(expand: ['companies'])).to_h

      expect(result['companies'].map { |c| c['id'] }).to contain_exactly(company.prefixed_id)
      expect(result['companies'].first['name']).to eq('Acme Corp')
    end
  end
end
