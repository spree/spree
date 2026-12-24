# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::CustomerSerializer do
  use_record_fixtures

  let(:store) { @default_store }
  let(:customer) { spree_customers(:jane) }
  let(:base_params) { { store: store, currency: 'USD' } }

  subject { described_class.new(customer, params: base_params).to_h }

  it 'returns the prefixed id' do
    expect(subject['id']).to eq(customer.prefixed_id)
  end

  describe 'newsletter_subscriber' do
    # An order kept from before customers had stores can embed another
    # store's customer; that store's subscription is not this store's to show.
    it "reads the requesting store's subscription, not the customer's store's" do
      other_store = spree_stores(:other)
      legacy = Spree.customer_class.create!(
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        store: other_store,
        email: 'ada@example.com'
      )
      Spree::NewsletterSubscriber.create!(store: other_store, email: 'ada@example.com', customer: legacy)

      json = described_class.new(legacy, params: base_params.merge(expand: ['newsletter_subscriber'])).to_h

      expect(json['newsletter_subscriber']).to be_nil
    end
  end

  describe 'customer_group_ids' do
    it 'is always present, even with no membership' do
      expect(subject['customer_group_ids']).to eq([])
    end

    it 'exposes group membership as prefixed ids' do
      group = Spree::CustomerGroup.create!(name: 'Customer Group 1', store: store)
      customer.customer_groups << group

      expect(subject['customer_group_ids']).to contain_exactly(group.prefixed_id)
    end
  end

  describe 'companies' do
    let!(:company) { Spree::Company.create!(store: store, name: 'Acme Corp') }

    before { Spree::CompanyMembership.create!(company: company, customer: customer) }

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
