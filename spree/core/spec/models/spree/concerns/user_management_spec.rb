require 'spec_helper'

describe Spree::UserManagement do
  use_record_fixtures

  let(:test_store) { spree_stores(:other) }
  let(:admin_user) { spree_admin_users(:admin) }
  # A role belongs to what it governs, so a grant on this store needs one here.
  let(:role) { Spree::Role.create!(name: 'test_role', resource: test_store) }

  describe 'instance methods' do
    describe '#remove_role' do
      # A developer-made role and a linked one can share a displayed name.
      it 'removes every role the membership check matches' do
        seller = Spree::Seller.create!(store: test_store, name: 'Bright Sparks')
        definition = Spree::SellerRole.create!(store: test_store, name: 'Manager', permissions: %w[read_orders])
        Spree::Role.create!(resource: seller, name: 'Manager', permissions: %w[read_products])
        seller.add_user(admin_user, seller.roles.find_by!(seller_role: definition))

        admin_user.remove_role('Manager', seller)

        expect(admin_user.has_spree_role?('Manager', seller)).to be(false)
      end
    end

    describe '#replace_user_roles' do
      before { test_store.add_user(admin_user) }

      it "replaces the user's roles on the resource" do
        test_store.replace_user_roles(admin_user, [role])

        expect(admin_user.spree_roles.for_resource(test_store)).to eq([role])
      end

      # A role deleted meanwhile would leave the user with no role at all.
      it 'refuses a role deleted meanwhile and keeps the old ones' do
        stale = Spree::Role.find(role.id)
        role.delete

        expect { test_store.replace_user_roles(admin_user, [stale]) }.to raise_error(ActiveRecord::RecordNotFound)
        expect(admin_user.has_spree_role?('admin', test_store)).to be(true)
      end
    end

    describe '#add_user' do
      it 'adds a user to the resource with the default role' do
        test_store.add_user(admin_user)

        expect(test_store.users).to include(admin_user)
        expect(admin_user.has_spree_role?('admin', test_store)).to be true
      end

      it 'refuses a role owned by another resource' do
        foreign_role = Spree::Role.create!(
          name: 'elsewhere',
          resource: create_store(name: 'Other Store 1', code: 'other-1', url: 'other1.example.com')
        )

        expect { test_store.add_user(admin_user, foreign_role) }.to raise_error(ArgumentError)
      end

      it 'adds a user to the resource with a specified role' do
        test_store.add_user(admin_user, role)

        expect(test_store.users).to include(admin_user)
        expect(test_store.role_users.where(user: admin_user, role: role)).to exist
      end
    end

    describe '#remove_user' do
      before do
        test_store.add_user(admin_user)
      end

      it 'removes a user from the resource' do
        expect(test_store.users).to include(admin_user)

        test_store.remove_user(admin_user)

        expect(test_store.users.reload).not_to include(admin_user)
      end

      context 'with invitations still pending for the user' do
        # Sent before the account joined, as an invitation can't name a member.
        let!(:pending_invitation) do
          admin_user.role_users.destroy_all
          invitation = Spree::Invitation.create!(
            inviter: spree_admin_users(:other_admin),
            resource: test_store,
            role: role,
            email: admin_user.email.upcase
          )
          test_store.add_user(admin_user)
          invitation
        end
        let!(:other_invitation) do
          Spree::Invitation.create!(
            email: 'invitee2@example.com',
            inviter: spree_admin_users(:other_admin),
            resource: test_store,
            role: role
          )
        end
        let!(:other_store_invitation) do
          other_store = create_store(name: 'Other Store 2', code: 'other-2', url: 'other2.example.com')
          Spree::Invitation.create!(
            inviter: spree_admin_users(:other_admin),
            resource: other_store,
            role: other_store.default_user_role,
            email: admin_user.email
          )
        end

        it 'revokes them, so they cannot rejoin by accepting one' do
          test_store.remove_user(admin_user)

          expect(Spree::Invitation.find_by(id: pending_invitation.id)).to be_nil
          expect(other_invitation.reload).not_to be_deleted
          expect(other_store_invitation.reload).not_to be_deleted
        end
      end
    end

    describe '#default_user_role' do
      it 'returns the store own admin role' do
        expect(test_store.default_user_role).to eq(Spree::Role.default_admin_role(test_store))
      end
    end
  end
end
