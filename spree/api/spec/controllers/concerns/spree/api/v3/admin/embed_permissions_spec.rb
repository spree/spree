require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::EmbedPermissions do
  let(:held) { %w[read_stock] }
  let(:caller_permissions) do
    Class.new do
      include Spree::Api::V3::Admin::EmbedPermissions

      def initialize(held) = @held = held
      def holds_permission?(key) = @held.include?(key)
      public :filter_audience
    end.new(held)
  end

  def kept(model, query)
    model.ransack(query, auth_object: caller_permissions.filter_audience(model)).base.conditions.select(&:valid?)
  end

  describe 'filters' do
    it 'ignores a condition through the seller, the staff roles, a line item or a promotion', :aggregate_failures do
      expect(kept(Spree::Order, seller_name_start: 'a')).to be_empty
      expect(kept(Spree.customer_class, spree_roles_name_eq: 'admin')).to be_empty
      expect(kept(Spree::StockReservation, line_item_price_gt: 1)).to be_empty
      expect(kept(Spree::Order, promotions_name_start: 'a')).to be_empty
    end

    it "ignores a condition through a gift card's deprecated customers association" do
      expect(kept(Spree::GiftCard, users_email_start: 'a')).to be_empty
    end

    it "ignores a condition on a variant's purchase cost, keeping the SKU" do
      conditions = kept(Spree::StockLevel, variant_cost_price_gt: 1, variant_sku_eq: 'X')

      expect(conditions.map { |condition| condition.attributes.first.name }).to eq(['variant_sku'])
    end

    it 'keeps a condition through records no permission guards' do
      expect(kept(Spree::StockReservation, stock_level_stock_location_id_eq: 1).size).to eq(1)
    end

    context 'with the keys for those records' do
      let(:held) { %w[read_stock read_orders read_products] }

      it 'keeps the conditions', :aggregate_failures do
        expect(kept(Spree::StockReservation, line_item_price_gt: 1).size).to eq(1)
        expect(kept(Spree::StockLevel, variant_cost_price_gt: 1).size).to eq(1)
      end
    end
  end
end
