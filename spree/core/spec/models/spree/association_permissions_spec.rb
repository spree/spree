require 'spec_helper'

RSpec.describe Spree::AssociationPermissions do
  subject(:permissions) { described_class.new { |key| held.include?(key) } }

  let(:held) { %w[read_stock] }

  describe '#permitted?' do
    it 'allows an association no permission guards' do
      expect(permissions.permitted?(:stock_level)).to be(true)
    end

    it 'refuses an association into records the caller may not read' do
      expect(permissions.permitted?(:order)).to be(false)
    end

    context 'with one of several keys' do
      let(:held) { %w[read_payments] }

      it 'allows the association' do
        expect(permissions.permitted?('payment_method')).to be(true)
      end
    end
  end

  describe 'as a Ransack auth object' do
    it 'drops a condition through a guarded association' do
      search = Spree::StockReservation.ransack({ order_email_start: 'a' }, auth_object: permissions)

      expect(search.base.conditions.select(&:valid?)).to be_empty
    end

    it 'drops a sort through a guarded association' do
      search = Spree::StockReservation.ransack({ s: 'order_email asc' }, auth_object: permissions)

      expect(search.sorts.select(&:valid?)).to be_empty
    end

    it "drops a condition through a gift card's deprecated customers association" do
      search = Spree::GiftCard.ransack({ users_email_start: 'a' }, auth_object: permissions)

      expect(search.base.conditions.select(&:valid?)).to be_empty
    end

    it 'drops a condition through the seller, the staff roles, a line item or a promotion' do
      expect(Spree::Order.ransack({ seller_name_start: 'a' }, auth_object: permissions).base.conditions.select(&:valid?)).to be_empty
      expect(Spree.customer_class.ransack({ spree_roles_name_eq: 'admin' }, auth_object: permissions).base.conditions.select(&:valid?)).to be_empty
      expect(Spree::StockReservation.ransack({ line_item_price_gt: 1 }, auth_object: permissions).base.conditions.select(&:valid?)).to be_empty
      expect(Spree::Order.ransack({ promotions_name_start: 'a' }, auth_object: permissions).base.conditions.select(&:valid?)).to be_empty
    end

    it "drops a condition on a variant's purchase cost" do
      search = Spree::StockLevel.ransack({ variant_cost_price_gt: 1, variant_sku_eq: 'X' }, auth_object: permissions)

      expect(search.base.conditions.select(&:valid?).map { |condition| condition.attributes.first.name }).to eq(['variant_sku'])
    end

    it 'keeps a condition through an unguarded association' do
      search = Spree::StockReservation.ransack({ stock_level_stock_location_id_eq: 1 }, auth_object: permissions)

      expect(search.base.conditions.size).to eq(1)
    end
  end

  describe '#permitted_search_params' do
    it 'keeps only what the caller may run' do
      params = { 'status_eq' => 'complete', 'customer_email_start' => 'a', 's' => 'customer_email asc', 'cf_brand_eq' => 'x' }

      expect(permissions.permitted_search_params(Spree::Order, params)).to eq('status_eq' => 'complete', 'cf_brand_eq' => 'x')
    end

    it 'drops a group holding a guarded condition' do
      params = { 'g' => [{ 'm' => 'or', 'number_eq' => 'R1', 'customer_email_start' => 'a' }] }

      expect(permissions.permitted_search_params(Spree::Order, params)).to eq({})
    end

    it 'keeps the groups and conditions beside a guarded one' do
      params = {
        'g' => [{ 'customer_email_start' => 'a' }, { 'number_eq' => 'R1' }],
        'c' => { '0' => { 'a' => %w[customer_email], 'p' => 'eq', 'v' => ['x'] }, '1' => { 'a' => %w[number], 'p' => 'eq', 'v' => ['R1'] } }
      }

      expect(permissions.permitted_search_params(Spree::Order, params)).to eq(
        'g' => [{ 'number_eq' => 'R1' }],
        'c' => { '1' => { 'a' => %w[number], 'p' => 'eq', 'v' => ['R1'] } }
      )
    end

    it 'drops a raw condition naming a guarded attribute among others' do
      params = { 'c' => [{ 'a' => %w[number customer_email], 'p' => 'eq', 'm' => 'or', 'v' => ['R1'] }] }

      expect(permissions.permitted_search_params(Spree::Order, params)).to eq({})
    end

    context 'when the caller may read customers' do
      let(:held) { %w[read_customers] }

      it 'keeps the condition' do
        params = { 'customer_email_start' => 'a' }

        expect(permissions.permitted_search_params(Spree::Order, params)).to eq(params)
      end
    end
  end
end
