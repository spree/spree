require 'spec_helper'

describe Spree.admin_user_class, type: :model do
  use_record_fixtures

  let(:admin_user) { spree_admin_users(:admin) }

  def create_session(user, **attributes)
    Spree::RefreshToken.create!(
      user: user,
      audience: 'admin_api',
      expires_at: Spree::RefreshToken.default_expiry.from_now,
      **attributes
    )
  end

  it_behaves_like 'account lockout' do
    let(:lockable) { admin_user }
  end

  describe 'email' do
    it 'rejects a malformed email' do
      record = described_class.new(email: 'not-an-email', password: 'secret123')

      expect(record).not_to be_valid
      expect(record.errors.of_kind?(:email, :invalid)).to be(true)
    end

    it 'rejects an email longer than 254 characters' do
      record = described_class.new(email: "#{'a' * 245}@example.com", password: 'secret123')

      expect(record).not_to be_valid
      expect(record.errors.of_kind?(:email, :too_long)).to be(true)
    end

    it 'keeps an existing malformed email saveable when the email does not change' do
      record = spree_admin_users(:admin)
      record.update_column(:email, 'legacy-invalid')

      expect(record.reload.update(first_name: 'Updated')).to be(true)
    end
  end

  describe 'password reset tokens' do
    it 'round-trips through find_by_password_reset_token' do
      token = admin_user.generate_token_for(:password_reset)
      expect(described_class.find_by_password_reset_token(token)).to eq(admin_user)
    end

    it 'invalidates the token when the password changes' do
      token = admin_user.generate_token_for(:password_reset)
      admin_user.update!(password: 'new-secret-123', password_confirmation: 'new-secret-123')
      expect(described_class.find_by_password_reset_token(token)).to be_nil
    end
  end

  describe 'deactivation' do
    it 'starts active' do
      expect(admin_user).not_to be_deactivated
    end

    it 'records when the account was switched off' do
      admin_user.deactivate!

      expect(admin_user.reload).to be_deactivated
      expect(admin_user.deactivated_at).to be_within(2.seconds).of(Time.current)
    end

    it 'ends every session the account holds, on every surface' do
      create_session(admin_user)
      Spree::RefreshToken.create!(
        expires_at: Spree::RefreshToken.default_expiry.from_now,
        user: admin_user,
        audience: 'seller_api'
      )
      someone_else = create_session(spree_admin_users(:other_admin))

      admin_user.deactivate!

      expect(Spree::RefreshToken.where(user: admin_user)).to be_empty
      expect(Spree::RefreshToken.exists?(someone_else.id)).to be(true)
    end

    it 'keeps the first deactivation time when called again' do
      admin_user.deactivate!
      first = admin_user.reload.deactivated_at

      travel(1.hour) { admin_user.deactivate! }

      expect(admin_user.reload.deactivated_at).to eq(first)
    end

    it 'ends the sessions of an account already marked deactivated' do
      admin_user.update_column(:deactivated_at, 1.day.ago)
      create_session(admin_user)

      admin_user.deactivate!

      expect(Spree::RefreshToken.where(user: admin_user)).to be_empty
    end

    # Switching an account off must not depend on its other attributes
    # passing today's validations.
    it 'deactivates an account that no longer validates' do
      allow(admin_user).to receive(:valid?).and_return(false)

      admin_user.deactivate!

      expect(admin_user.reload).to be_deactivated
    end

    it 'lets a reactivated account in again' do
      admin_user.deactivate!
      admin_user.reactivate!

      expect(admin_user.reload).not_to be_deactivated
    end
  end

  describe '#status' do
    it 'is active by default' do
      expect(admin_user.status).to eq('active')
    end

    it 'is locked within the lockout window' do
      admin_user.update!(locked_at: Time.current)

      expect(admin_user.status).to eq('locked')
    end

    it 'is deactivated, even while locked' do
      admin_user.update!(locked_at: Time.current)
      admin_user.deactivate!

      expect(admin_user.status).to eq('deactivated')
    end
  end

  describe '#invited_by' do
    let(:store) { @default_store }
    let(:inviter) { spree_admin_users(:other_admin) }

    def invite(status:)
      Spree::Invitation.create!(
        role: Spree::Role.create!(name: 'Role 1', resource: @default_store),
        email: 'invitee1@example.com',
        resource: store,
        inviter: inviter
      ).tap do |invitation|
        invitation.update_columns(invitee_type: admin_user.class.polymorphic_name, invitee_id: admin_user.id, status: status)
      end
    end

    it 'is the inviter of the invitation the user accepted on the store' do
      invite(status: 'accepted')

      expect(admin_user.invited_by(store)).to eq(inviter)
    end

    it 'ignores an invitation the user has not accepted' do
      invite(status: 'pending')

      expect(admin_user.invited_by(store)).to be_nil
    end

    it 'is nil for a user added without an invitation' do
      expect(admin_user.invited_by(store)).to be_nil
    end
  end

  describe 'sessions' do
    let!(:older) { create_session(admin_user, created_at: 2.days.ago) }
    let!(:newer) do
      Spree::RefreshToken.create!(
        expires_at: Spree::RefreshToken.default_expiry.from_now,
        user: admin_user,
        audience: 'seller_api',
        created_at: 1.hour.ago
      )
    end
    let!(:expired) { create_session(admin_user, created_at: 1.minute.ago, expires_at: 1.second.ago) }

    it 'lists the sessions that can still be refreshed, most recently used first' do
      expect(admin_user.active_sessions).to eq([newer, older])
    end

    it 'deletes its sessions with the account' do
      expect { admin_user.destroy }.to change { Spree::RefreshToken.where(user: admin_user).count }.from(3).to(0)
    end
  end

  describe '#last_active_at' do
    it 'is stamped when a session starts and when it refreshes' do
      token = Spree::RefreshToken.create_for(admin_user, audience: 'admin_api')
      expect(admin_user.reload.last_active_at).to be_within(1.second).of(token.created_at)

      travel 10.minutes do
        refreshed = token.rotate!
        expect(admin_user.reload.last_active_at).to be_within(1.second).of(refreshed.created_at)
      end
    end

    it 'never moves back when an older session is recorded last' do
      newer = create_session(admin_user, created_at: 1.minute.ago)
      create_session(admin_user, created_at: 1.hour.ago)

      expect(admin_user.reload.last_active_at).to be_within(1.second).of(newer.created_at)
    end

    it 'outlives the session when the account signs out' do
      token = Spree::RefreshToken.create_for(admin_user, audience: 'admin_api')
      token.destroy

      expect(admin_user.reload.last_active_at).to be_present
    end

    it 'is nil for an account that never signed in' do
      expect(admin_user.last_active_at).to be_nil
    end
  end

  describe '#can_be_deleted?' do
    subject { admin_user.can_be_deleted? }

    context 'when store has other admin users' do
      before { spree_admin_users(:other_admin) }

      it { is_expected.to be(true) }
    end

    context 'when store has no other admin users' do
      before { Spree::RoleUser.where(user: spree_admin_users(:other_admin)).delete_all }

      it { is_expected.to be(false) }
    end
  end

  context 'Callbacks' do
    describe 'cleans up admin user resources' do
      let!(:other_admin_user) { spree_admin_users(:other_admin) }
      let!(:cancelled_orders) { Array.new(2) { Spree::Order.create!(customer: spree_customers(:jane), canceler: admin_user, email: 'jane@example.com', status: 'canceled', canceled_at: Time.current) } }
      let!(:approved_orders) { Array.new(2) { Spree::Order.create!(customer: spree_customers(:sam), approver: admin_user) } }
      let!(:gift_card_batches) { Array.new(2) { Spree::GiftCardBatch.create!(created_by: admin_user, amount: 100, prefix: 'TEST') } }
      let!(:gift_cards) { Array.new(2) { Spree::GiftCard.create!(amount: 10, created_by: admin_user) } }
      let!(:refunds) do
        Array.new(2) do
          Spree::Refund.create!(
            payment: Spree::Payment.create!(order: spree_orders(:placed), payment_method: spree_payment_methods(:credit_card),
                                            source: spree_credit_cards(:ready_to_ship), amount: 45.75, response_code: "BGS-#{SecureRandom.hex(3)}"),
            transaction_id: "refund-#{SecureRandom.hex(3)}",
            reason: Spree::RefundReason.create!(name: "Goodwill #{SecureRandom.hex(3)}"), status: 'completed',
            refunder: admin_user, amount: 1
          )
        end
      end
      let!(:returns) do
        spree_orders(:shipped, :other_shipped).map do |order|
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
      end
      let!(:store_credits) { Array.new(2) { Spree::StoreCredit.create!(customer: spree_customers(:ana), amount: 150, currency: 'USD', created_by: admin_user) } }
      let!(:exports) { Array.new(2) { Spree::Export.create!(type: 'Spree::Exports::Products', format: 'csv', user: admin_user) } }

      it 'nullifies admin user resources' do
        expect { admin_user.destroy }.to change(Spree.admin_user_class, :count).by(-1).and change(Spree::Export, :count).by(-2)

        expect(cancelled_orders.all? { |order| order.reload.canceler_id.nil? }).to be_truthy
        expect(approved_orders.all? { |order| order.reload.approver_id.nil? }).to be_truthy
        expect(gift_card_batches.all? { |batch| batch.reload.created_by_id.nil? }).to be_truthy
        expect(gift_cards.all? { |gift_card| gift_card.reload.created_by_id.nil? }).to be_truthy
        expect(refunds.all? { |refund| refund.reload.refunder_id.nil? }).to be_truthy
        expect(returns.all? { |return_record| return_record.reload.created_by_id.nil? }).to be_truthy
        expect(store_credits.all? { |store_credit| store_credit.reload.created_by_id.nil? }).to be_truthy
      end

      # A type left behind would name a class no id points at.
      it 'clears both halves of a polymorphic actor' do
        admin_user.destroy

        expect(cancelled_orders.map { |order| order.reload.canceler_type }).to all(be_nil)
        expect(approved_orders.map { |order| order.reload.approver_type }).to all(be_nil)
        expect(refunds.map { |refund| refund.reload.refunder_type }).to all(be_nil)
        expect(returns.map { |record| record.reload.created_by_type }).to all(be_nil)
      end

      # Deleting a member of staff has to erase them from rows written before
      # the actor columns existed too — that window is exactly the upgrade
      # path, and it is personal data.
      it 'clears a row the backfill has not reached yet' do
        legacy = Spree::Order.create!(customer: spree_customers(:jane), canceler: admin_user, email: 'jane@example.com', status: 'canceled',
                                      canceled_at: Time.current)
        Spree::Order.where(id: legacy.id).update_all(canceler_type: nil)

        admin_user.destroy

        expect(legacy.reload.canceler_id).to be_nil
      end

      # Ids are per-table, so an API key can share this user's numeric id. A
      # bare foreign key would have swept its rows up with the user's.
      it 'leaves another kind of actor alone' do
        api_key = Spree::ApiKey.create!(name: 'API key 1', server_side: false, key_type: 'secret', scopes: ['write_all'])
        key_order = Spree::Order.create!(
          customer: spree_customers(:jane),
          canceler: api_key,
          email: 'jane@example.com',
          status: 'canceled',
          canceled_at: Time.current
        )

        admin_user.destroy

        expect(key_order.reload.canceler).to eq(api_key)
      end
    end
  end

  describe '#destroy (regression tests)' do
    subject(:destroy_admin_user) { admin_user.destroy }

    context 'admin user invited other' do
      let(:other_user) { described_class.create!(email: 'other_user@example.com', password: 'secret123') }
      let(:invitation) do
        Spree::Invitation.create!(
          role: Spree::Role.create!(name: 'Role 2', resource: @default_store),
          email: other_user.email,
          inviter: admin_user
        )
      end

      context 'other users accept invitation' do
        before do
          Spree.invitation_accept_workflow.call(invitation: invitation)
        end

        it 'does not remove other user\'s role' do
          expect { destroy_admin_user }.not_to change { other_user.role_users.count }
        end
      end
    end
  end
end
