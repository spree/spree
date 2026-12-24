require 'spec_helper'
require 'rake'

describe 'spree:remove_orphan_order_promotions' do
  use_record_fixtures

  subject { Rake::Task['spree:remove_orphan_order_promotions'] }

  before(:all) do
    Rake::Task.define_task(:environment)
    load Spree::Core::Engine.root.join('lib', 'tasks', 'remove_orphan_order_promotions.rake')
  end

  before { subject.reenable }

  let(:store) { @default_store }
  let(:promotion) { promotion_taking_off(10, code: 'save10') }
  let(:cart) { spree_carts(:filled) }

  def promotion_taking_off(amount, code:)
    Spree::Promotion.create!(name: 'Promo', code: code, starts_at: 1.hour.ago, store: store).tap do |promotion|
      Spree::Promotion::Actions::CreateAdjustment.create!(
        promotion: promotion,
        calculator: Spree::Calculator::FlatRate.new(preferred_amount: amount)
      )
    end
  end

  before do
    cart.coupon_code = promotion.code
    Spree::PromotionHandler::Coupon.new(cart).apply
  end

  it 'removes order promotions whose promotion is gone and keeps the others' do
    kept_cart = spree_carts(:other_filled)
    other = promotion_taking_off(5, code: 'other5')
    kept_cart.coupon_code = other.code
    Spree::PromotionHandler::Coupon.new(kept_cart).apply
    Spree::Promotion.unscoped.where(id: promotion.id).delete_all

    expect { silence_output { subject.invoke } }.to change(Spree::OrderPromotion, :count).by(-1)

    expect(cart.reload.order_promotions).to be_empty
    expect(kept_cart.reload.order_promotions.count).to eq(1)
  end

  def silence_output
    original = $stdout
    $stdout = StringIO.new
    yield
  ensure
    $stdout = original
  end
end
