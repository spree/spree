require 'spec_helper'

describe Spree::AdminUserMethods do
  use_record_fixtures

  let(:admin_user) { spree_admin_users(:admin) }
  let(:current_store) { @default_store }

  describe 'normalizations' do
    it 'normalizes email' do
      admin_user.update(email: '  ADMIN@EXAMPLE.COM  ')
      expect(admin_user.email).to eq('ADMIN@EXAMPLE.COM')
    end

    it 'normalizes first_name' do
      admin_user.update(first_name: '  John  ')
      expect(admin_user.first_name).to eq('John')
    end

    it 'normalizes last_name' do
      admin_user.update(last_name: '  Doe  ')
      expect(admin_user.last_name).to eq('Doe')
    end
  end

  describe '#full_name' do
    context 'when names are present' do
      before do
        admin_user.update(first_name: 'John', last_name: 'Doe')
      end

      it 'returns the full name' do
        expect(admin_user.full_name).to eq('John Doe')
      end
    end

    context 'when names are nil' do
      before do
        admin_user.update(first_name: nil, last_name: nil)
      end

      it 'returns nil' do
        expect(admin_user.full_name).to be_nil
      end
    end
  end

  describe '#can_be_deleted?' do
    subject { admin_user.can_be_deleted? }

    context 'when store has other users with roles' do
      before { spree_admin_users(:other_admin) }

      it { is_expected.to be(true) }
    end

    context 'when admin user is the only one on the store' do
      before { Spree::RoleUser.where(user: spree_admin_users(:other_admin)).delete_all }

      it { is_expected.to be(false) }
    end
  end

  describe 'ransackable attributes and associations' do
    it 'allows searching by id, email, names and roles' do
      expect(Spree.admin_user_class.ransackable_attributes).to include('id', 'email', 'first_name', 'last_name')
      expect(Spree.admin_user_class.ransackable_associations).to include('spree_roles')
    end
  end

  describe 'callbacks' do
    describe 'after_destroy' do
      let!(:other_admin_user) { spree_admin_users(:other_admin) }

      describe '#nullify_approver_id_in_approved_orders' do
        let!(:approved_order) { spree_orders(:empty).tap { |order| order.update!(approver: admin_user) } }

        it 'nullifies approver_id on approved orders' do
          admin_user.destroy
          expect(approved_order.reload.approver_id).to be_nil
        end
      end

      describe '#cleanup_admin_user_resources' do
        let!(:canceled_order) do
          spree_orders(:empty).tap { |order| order.update!(canceler: admin_user, status: 'canceled', canceled_at: Time.current) }
        end
        let!(:created_order) { spree_orders(:other_empty).tap { |order| order.update!(created_by: admin_user) } }
        let!(:gift_card) { Spree::GiftCard.create!(amount: 10, created_by: admin_user) }
        let!(:gift_card_batch) { Spree::GiftCardBatch.create!(created_by: admin_user, amount: 100, prefix: 'TEST') }
        let!(:refund) do
          Spree::Refund.create!(
            payment: Spree::Payment.create!(order: spree_orders(:placed), payment_method: spree_payment_methods(:credit_card),
                                            source: spree_credit_cards(:ready_to_ship), amount: 45.75, response_code: 'BGS-1'),
            transaction_id: 'refund-1',
            reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
            status: 'completed',
            refunder: admin_user,
            amount: 1
          )
        end
        let!(:return_record) do
          order = spree_orders(:shipped)
          item = order.fulfillment_items.first
          Spree::Return.create!(
            order: order,
            store: order.store,
            stock_location: spree_stock_locations(:warehouse),
            created_by: admin_user,
            return_line_items: [
              Spree::ReturnLineItem.new(fulfillment_item: item, line_item: item.line_item, variant: item.variant, quantity: 1)
            ]
          )
        end
        let!(:store_credit) do
          Spree::StoreCredit.create!(
            customer: spree_customers(:jane),
            amount: 150,
            currency: 'USD',
            created_by: admin_user
          )
        end
        let!(:export) { Spree::Export.create!(type: 'Spree::Exports::Products', format: 'csv', user: admin_user) }

        it 'nullifies canceler_id on canceled orders' do
          admin_user.destroy
          expect(canceled_order.reload.canceler_id).to be_nil
        end

        it 'nullifies created_by_id on created orders' do
          admin_user.destroy
          expect(created_order.reload.created_by_id).to be_nil
        end

        it 'nullifies the author on saved reports, which are store-wide and outlive them' do
          report = Spree::SavedReport.create!(
            name: 'Sales by channel',
            query: { 'metrics' => %w[total_sales orders], 'dimensions' => %w[channel] },
            store: current_store,
            user: admin_user
          )

          admin_user.destroy
          expect(report.reload.user_id).to be_nil
        end

        it 'nullifies created_by_id on gift cards' do
          admin_user.destroy
          expect(gift_card.reload.created_by_id).to be_nil
        end

        it 'nullifies created_by_id on gift card batches' do
          admin_user.destroy
          expect(gift_card_batch.reload.created_by_id).to be_nil
        end

        it 'nullifies refunder_id on refunds' do
          admin_user.destroy
          expect(refund.reload.refunder_id).to be_nil
        end

        it 'nullifies created_by_id on returns' do
          admin_user.destroy
          expect(return_record.reload.created_by_id).to be_nil
        end

        it 'nullifies created_by_id on store credits' do
          admin_user.destroy
          expect(store_credit.reload.created_by_id).to be_nil
        end


        it 'destroys exports' do
          expect { admin_user.destroy }.to change(Spree::Export, :count).by(-1)
        end
      end
    end
  end
end
