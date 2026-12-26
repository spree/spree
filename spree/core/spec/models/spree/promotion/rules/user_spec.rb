require 'spec_helper'

describe Spree::Promotion::Rules::User, type: :model do
  use_record_fixtures

  let(:rule) { Spree::Promotion::Rules::User.new }
  let(:random_user) { spree_customers(:jane) }
  let(:user_placing_order) { spree_customers(:sam) }

  describe '#eligible?' do
    let(:order) { Spree::Order.new(customer: user_placing_order) }

    it 'is not eligible if users are not provided' do
      expect(rule).not_to be_eligible(order)
    end

    context 'when users include user placing the order' do
      let(:users) { [user_placing_order, random_user] }

      it 'is eligible if users include user placing the order' do
        allow(rule).to receive_messages(eligible_user_ids: users.map(&:id))

        expect(rule).to be_eligible(order)
      end
    end

    context 'when users does not include user placing the order' do
      let(:users) { [spree_customers(:ana), spree_customers(:lee)] }

      it 'is not eligible if user placing the order is not listed' do
        allow(rule).to receive_messages(eligible_user_ids: users.map(&:id))

        expect(rule).not_to be_eligible(order)
      end
    end
  end

  describe '#add_users' do
    let(:promotion) { Spree::Promotion.create!(name: 'Promo', code: 'CODE-1', starts_at: 1.hour.ago) }
    let(:rule) { Spree::Promotion::Rules::User.create!(promotion: promotion) }

    it 'adds users to the promotion rule' do
      rule.user_ids_to_add = [random_user.id, user_placing_order.id]
      rule.save!
      expect(rule.users).to include(random_user, user_placing_order)
    end

    it 'removes users from the promotion rule' do
      rule.user_ids_to_add = [random_user.id, user_placing_order.id]
      rule.save!
      rule.user_ids_to_add = []
      rule.save!
      expect(rule.users).to be_empty
    end

    it 'does not remove the users when nil is passed' do
      rule.user_ids_to_add = [random_user.id, user_placing_order.id]
      rule.save!
      rule.user_ids_to_add = nil
      rule.save!
      expect(rule.users).to include(random_user, user_placing_order)
    end

    it 'touches the record to invalidate cache' do
      rule.user_ids_to_add = [random_user.id]
      rule.save!
      original_updated_at = rule.updated_at

      rule.update_column(:updated_at, 1.day.ago)
      rule.user_ids_to_add = [user_placing_order.id]
      rule.save!

      expect(rule.reload.updated_at).to be > original_updated_at
    end
  end
end
