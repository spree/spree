# frozen_string_literal: true

module Spree
  # Turns company events into mail: the invitation to join one, the notice to
  # the store that a registered company waits for review, and the approval.
  # Riding the events rather than the write path lets a host app silence the
  # customer emails (consumer transactional emails off) and send its own.
  class CompanyEmailSubscriber < Spree::Subscriber
    subscribes_to 'company_invitation.created', 'company.registered', 'company.approved'

    on 'company_invitation.created', :send_invitation_email
    on 'company.registered', :send_store_owner_notification
    on 'company.approved', :send_approved_email

    private

    def send_invitation_email(event)
      invitation = Spree::CompanyInvitation.find_by_prefix_id(event.payload['id'])
      return unless invitation
      return unless invitation.pending?
      return unless invitation.store&.sends_customer_email?('spree/company_mailer/invitation_email')

      CompanyMailer.invitation_email(invitation.id).deliver_later
    end

    # Nothing to review when the store approves companies automatically.
    def send_store_owner_notification(event)
      company = find_company(event)
      return unless company&.pending?
      return if company.store.new_order_notifications_email.blank?

      CompanyMailer.store_owner_notification_email(company.id).deliver_later
    end

    def send_approved_email(event)
      company = find_company(event)
      return unless company&.registered_by
      return unless company.store.sends_customer_email?('spree/company_mailer/approved_email')

      CompanyMailer.approved_email(company.id).deliver_later
    end

    def find_company(event)
      Spree::Company.find_by_prefix_id(event.payload['id'])
    end
  end
end
