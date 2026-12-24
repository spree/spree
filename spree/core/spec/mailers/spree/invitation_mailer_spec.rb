require 'spec_helper'

RSpec.describe Spree::InvitationMailer, type: :mailer do
  use_record_fixtures

  let(:store) { @default_store }
  let(:inviter) { spree_admin_users(:admin) }
  let(:invitation) do
    Spree::Invitation.create!(
      role: Spree::Role.create!(name: 'Role 1', resource: @default_store),
      email: 'invited@example.com',
      inviter: inviter,
      resource: store,
      skip_email: true
    )
  end
  let(:spree) { Spree::Core::Engine.routes.url_helpers }
  let(:legacy_admin_url) { "http://test.com/admin/invitations/#{invitation.id}?token=#{invitation.token}" }
  let(:spa_acceptance_url) { Rails.application.routes.url_helpers.admin_invitation_acceptance_url(invitation) }

  describe '#invitation_email' do
    subject(:mail) { described_class.invitation_email(invitation) }

    context 'for an invitation on a non-default store' do
      let(:other_store) do
        Spree::Store.create!(
          code: 'other-1',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          name: 'Second Store',
          mail_from_address: 'hello@second.example.com',
          url: 'second.example.com'
        )
      end
      let(:invitation) do
        Spree::Invitation.create!(
          role: Spree::Role.create!(name: 'Role 2', resource: other_store),
          email: 'invited@example.com',
          inviter: inviter,
          resource: other_store,
          skip_email: true
        )
      end

      # Regression: the shared header/footer and from address read
      # current_store, which used to fall back to the default store when
      # delivering from a background job.
      it 'brands the email with the invitation store, not the default store' do
        expect(mail.from).to eq(['hello@second.example.com'])
        expect(email_body(mail)).to include('Second Store')
      end
    end

    it 'renders the subject' do
      expect(mail.subject).to eq(
        I18n.t('spree.invitation_mailer.invitation_email.subject', resource_name: store.name)
      )
    end

    it 'sends to the correct recipient' do
      expect(mail.to).to eq([invitation.email])
    end

    it 'sends from the store mail from address' do
      expect(mail.from).to eq([store.mail_from_address])
    end

    it 'sets reply-to as the store customer support email' do
      expect(mail.reply_to).to eq([store.customer_support_email])
    end

    # The link target depends on whether the legacy `spree_admin` Rails gem
    # is loaded — when present its `admin_invitation_url` route helper takes
    # precedence so existing deployments keep working unchanged. When
    # absent (the 6.0 SPA-only setup) the mailer falls back to the
    # `admin_invitation_acceptance` direct route, which points at the SPA.
    context 'when the legacy spree_admin gem is installed' do
      before do
        allow(spree).to receive(:respond_to?).and_call_original
        allow(spree).to receive(:respond_to?).with(:admin_invitation_url).and_return(true)
        allow(spree).to receive(:admin_invitation_url).and_return(legacy_admin_url)
      end

      it 'uses spree.admin_invitation_url for the accept link' do
        expect(email_body(mail)).to include(I18n.t('spree.accept'))
        expect(email_body(mail)).to include(legacy_admin_url)
        expect(email_body(mail)).not_to include(spa_acceptance_url)
      end
    end

    context 'when the legacy spree_admin gem is not installed' do
      before do
        allow(spree).to receive(:respond_to?).and_call_original
        allow(spree).to receive(:respond_to?).with(:admin_invitation_url).and_return(false)
        Spree::Config[:dashboard_url] = 'https://admin.example.com'
      end

      after do
        Spree::Config[:dashboard_url] = nil
      end

      it 'uses the admin_invitation_acceptance helper for the accept link' do
        expect(email_body(mail)).to include(I18n.t('spree.accept'))
        expect(email_body(mail)).to include(spa_acceptance_url)
        expect(email_body(mail)).not_to include(legacy_admin_url)
      end

      it 'honors Spree::Config[:dashboard_url] in the rendered URL' do
        expect(email_body(mail)).to include(
          "https://admin.example.com/accept-invitation/#{invitation.prefixed_id}"
        )
      end

      # An invitation onto a seller has to open the seller panel: the
      # dashboard's acceptance page authenticates through the Admin API,
      # which no seller may call.
      context 'for an invitation onto a seller' do
        let(:seller) { spree_sellers(:newcomer) }
        let(:invitation) do
          Spree::Invitation.create!(
            role: Spree::Role.create!(name: 'Role 3', resource: seller),
            email: 'invited@example.com',
            inviter: inviter,
            resource: seller,
            skip_email: true
          )
        end

        before { Spree::Config[:seller_panel_url] = 'https://sellers.example.com' }
        after { Spree::Config[:seller_panel_url] = nil }

        it 'points at the seller panel rather than the dashboard' do
          expect(email_body(mail)).to include(
            "https://sellers.example.com/accept-invitation/#{invitation.prefixed_id}"
          )
          expect(email_body(mail)).not_to include('https://admin.example.com/accept-invitation')
        end
      end

      # A marketplace that has not deployed a panel still has to send a
      # working link, and the dashboard at least exists.
      it 'falls back to the dashboard when no seller panel is configured' do
        seller = spree_sellers(:newcomer)
        seller_invitation = Spree::Invitation.create!(
          role: Spree::Role.create!(name: 'Role 4', resource: seller),
          email: 'invited@example.com',
          inviter: inviter,
          resource: seller,
          skip_email: true
        )

        expect(Rails.application.routes.url_helpers.admin_invitation_acceptance_url(seller_invitation)).
          to start_with('https://admin.example.com/accept-invitation')
      end
    end

    context 'when neither the legacy gem nor dashboard_url is configured' do
      before do
        allow(spree).to receive(:respond_to?).and_call_original
        allow(spree).to receive(:respond_to?).with(:admin_invitation_url).and_return(false)
      end

      # Falls through to the store's storefront URL — keeps the dummy/test
      # app + all-in-one installs working without any Spree::Config setup.
      it 'falls back to the storefront URL' do
        expect(email_body(mail)).to match(%r{accept-invitation/#{invitation.prefixed_id}\?token=#{invitation.token}})
      end
    end
  end

  describe '#invitation_accepted' do
    subject(:mail) { described_class.invitation_accepted(invitation) }

    let(:invitee) do
      Spree.admin_user_class.create!(
        email: 'admin1@example.com',
        password: 'secret123',
        first_name: 'John',
        last_name: 'Doe'
      ).tap { |admin| Spree::RoleUser.create!(user: admin, role: Spree::Role.default_admin_role) }
    end

    before do
      invitation.update!(invitee: invitee)
    end

    it 'renders the subject' do
      expect(mail.subject).to eq(
        I18n.t('spree.invitation_mailer.invitation_accepted.subject', invitee_name: invitee.name, resource_name: store.name)
      )
    end

    it 'includes the invitee name in the body' do
      expect(email_body(mail)).to include(invitee.name)
    end

    it 'sends to the correct recipient' do
      expect(mail.to).to eq([inviter.email])
    end

    it 'sends from the store mail from address' do
      expect(mail.from).to eq([store.mail_from_address])
    end

    it 'sets reply-to as the store customer support email' do
      expect(mail.reply_to).to eq([store.customer_support_email])
    end
  end
end
