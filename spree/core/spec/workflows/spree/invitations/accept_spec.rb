require 'spec_helper'

RSpec.describe Spree::Invitations::Accept do
  use_record_fixtures

  subject { described_class.call(invitation: invitation) }

  let(:invitation) do
    Spree::Invitation.create!(
      role: Spree::Role.create!(name: 'Role 1', resource: @default_store),
      email: 'invitee1@example.com',
      inviter: spree_admin_users(:admin),
      invitee: invitee
    )
  end
  let(:invitee) { Spree.admin_user_class.create!(email: 'invitee1@example.com', password: 'secret123') }

  it 'marks the invitation accepted and stamps the time' do
    expect { subject }.to change { invitation.reload.status }.from('pending').to('accepted')
    expect(invitation.accepted_at).to be_present
  end

  it 'grants the invitee the role they were invited to' do
    subject

    expect(invitation.role_user.user).to eq(invitee)
    expect(invitation.role_user.role).to eq(invitation.role)
  end

  it 'publishes invitation.accepted', events: true do
    allow(invitation).to receive(:publish_event).with(anything)
    expect(invitation).to receive(:publish_event).with('invitation.accepted')

    subject
  end

  context 'when already accepted' do
    before { invitation.update!(status: 'accepted') }

    it 'refuses' do
      expect(subject).not_to be_success
      expect(subject.error.value).to eq(:invitation_already_accepted)
    end
  end

  context 'when expired' do
    before { invitation.update_column(:expires_at, 1.day.ago) }

    it 'refuses and leaves the invitation pending' do
      expect(subject).not_to be_success
      expect(subject.error.value).to eq(:invitation_expired)
      expect(invitation.reload.status).to eq('pending')
    end
  end

  context 'when it has no expiry and was created more than two weeks ago' do
    before { invitation.update_columns(expires_at: nil, created_at: 15.days.ago) }

    it 'refuses it as expired' do
      expect(subject).not_to be_success
      expect(subject.error.value).to eq(:invitation_expired)
      expect(invitation.reload.status).to eq('pending')
    end
  end

  # A resend rotated the token after the caller loaded the invitation.
  context 'when resent while loaded' do
    before { Spree::Invitation.find(invitation.id).regenerate_token }

    it 'refuses the superseded token and grants no role' do
      expect(subject).not_to be_success
      expect(subject.error.value).to eq(:invitation_not_acceptable)
      expect(invitation.reload.status).to eq('pending')
    end
  end

  # A removal from staff revoked it after the caller loaded it.
  context 'when revoked while loaded' do
    before { Spree::Invitation.find(invitation.id).destroy }

    it 'refuses and grants no role' do
      expect(subject).not_to be_success
      expect(subject.error.value).to eq(:invitation_not_acceptable)
      expect(Spree::RoleUser.where(user: invitee)).not_to exist
    end
  end

  # Each invitation can be for a different role; only the first one counts.
  context 'when the invitee joined through another invitation' do
    before { create(:invitation, invitee: invitee, resource: invitation.resource).then { |other| described_class.call(invitation: other) } }

    it 'refuses and adds no role' do
      expect { subject }.not_to change(Spree::RoleUser.where(user: invitee), :count)
      expect(subject.error.value).to eq(:invitation_invitee_already_member)
      expect(invitation.reload.status).to eq('pending')
    end
  end

  # A transaction never blocks on its own lock, so these need real
  # connections and committed rows.
  context 'when racing another change to the same team', if: %w[postgres mysql].include?(ENV.fetch('DB', nil)) do
    self.use_transactional_tests = false

    let(:seller) { Spree::Seller.create!(store: @default_store, name: 'Race acceptance') }
    let(:invitee) { create(:admin_user, :without_admin_role) }

    def invite(name)
      create(:invitation, invitee: invitee, resource: seller, role: Spree::Role.create!(resource: seller, name: name))
    end

    # Runs each block on its own connection, released together.
    def race(*blocks)
      gate = Queue.new
      threads = blocks.map do |block|
        Thread.new do
          gate.pop
          ActiveRecord::Base.connection_pool.with_connection { block.call }
        end
      end
      blocks.size.times { gate << true }
      threads.map(&:value)
    end

    # Everything here is committed, the inviters and the store admin role
    # the invitation factory creates included, so delete exactly what this
    # example added.
    before do
      @existing = { roles: Spree::Role.ids, users: Spree.admin_user_class.ids, role_users: Spree::RoleUser.ids }
    end

    before do
      # Each acceptance waits before its grant, so without the seller lock a
      # second one would pass the membership check before the first commits.
      allow_any_instance_of(described_class).to(receive(:grant_role).and_wrap_original do |original|
        sleep 0.2
        original.call
      end)
    end

    after do
      Spree::Invitation.where(resource: seller).delete_all
      Spree::RoleUser.where.not(id: @existing[:role_users]).delete_all
      Spree::Role.where.not(id: @existing[:roles]).delete_all
      seller.really_destroy!
      Spree.admin_user_class.where.not(id: @existing[:users]).find_each(&:destroy!)
    end

    it 'grants only one of two invitations to the same person' do
      invitations = %w[race_a race_b].map { |name| invite(name) }

      results = race(*invitations.map { |invitation| -> { described_class.call(invitation: Spree::Invitation.find(invitation.id)) } })

      expect(results.count(&:success?)).to eq(1)
      expect(Spree::RoleUser.where(user: invitee).count).to eq(1)
    end

    # Removal takes the seller lock and then the invitations, as acceptance
    # does, so whichever goes first, neither waits on the other forever.
    it 'leaves a member removed while their other invitation is accepted' do
      # Both sent before the first is accepted: a member cannot be invited.
      first_invitation = invite('race_a')
      pending_invitation = invite('race_b')
      described_class.call(invitation: first_invitation)

      race(
        -> { described_class.call(invitation: Spree::Invitation.find(pending_invitation.id)) },
        -> { seller.class.find(seller.id).then { |locked| locked.with_lock { locked.remove_user(invitee) } } }
      )

      expect(Spree::RoleUser.where(user: invitee)).not_to exist
      expect(pending_invitation.reload).not_to be_accepted
    end
  end

  context 'without an invitee' do
    let(:invitee) { nil }

    it 'refuses' do
      expect(subject).not_to be_success
      expect(subject.error.value).to eq(:invitation_invitee_missing)
    end
  end
end
