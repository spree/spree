# frozen_string_literal: true

module Spree
  # Turns company events into mail: the invitation to join one, the notice to
  # the store that a registered company waits for review, and the approval.
  # Riding the events rather than the write path lets a host app silence the
  # customer emails (consumer transactional emails off) and send its own.
  class CompanyEmailSubscriber < Spree::Subscriber
    subscribes_to 'company_invitation.created', 'company.registered', 'company.approved', 'customer.email_confirmed'

    on 'company_invitation.created', :send_invitation_email
    on 'company.registered', :send_store_owner_notification
    on 'company.approved', :send_approved_email
    on 'customer.email_confirmed', :send_postponed_notifications

    private

    def send_invitation_email(event)
      invitation = Spree::CompanyInvitation.find_by_prefix_id(event.payload['id'])
      return unless invitation
      return unless invitation.pending?
      return unless invitation.store&.sends_customer_email?('spree/company_mailer/invitation_email')

      CompanyMailer.invitation_email(invitation.id).deliver_later
    end

    def send_store_owner_notification(event)
      notify_store_owner(find_company(event))
    end

    # The notice about a company waits until its registrant has confirmed their
    # email, so sign-ups with somebody else's address don't fill the inbox.
    def send_postponed_notifications(event)
      customer = Spree.customer_class.find_by_prefix_id(event.payload['id'])
      return unless customer

      customer.registered_companies.pending.find_each { |company| notify_store_owner(company) }
      customer.registered_companies.active.where.not(approval_email_postponed_at: nil).find_each { |company| send_postponed_approval(company) }
    end

    # Nothing to review when the store approves companies automatically.
    def notify_store_owner(company)
      return unless company&.pending?
      return if company.store.new_order_notifications_email.blank? || company.awaiting_email_confirmation?
      # Both events can arrive at once, and an address can be confirmed again
      # after a change: whoever sets the time sends the one email.
      return if Spree::Company.where(id: company.id, review_notified_at: nil).update_all(review_notified_at: Time.current).zero?

      begin
        enqueue!(CompanyMailer.store_owner_notification_email(company.id))
      rescue StandardError
        # Nothing was queued, so the retry of this job has to find it unsent.
        Spree::Company.where(id: company.id).update_all(review_notified_at: nil)
        raise
      end
    end

    # Nobody is told that a company may order while it still can't: the email
    # waits until its registrant has confirmed their address.
    def send_approved_email(event)
      company = find_company(event)
      return unless company&.registered_by

      company.update_columns(approval_email_postponed_at: company.awaiting_email_confirmation? ? Time.current : nil)
      return deliver_approved_email(company) if company.approval_email_postponed_at.nil?

      # They may have confirmed while this ran, and that event found nothing to send.
      send_postponed_approval(Spree::Company.find(company.id))
    end

    # Whoever clears the time sends the one email.
    def send_postponed_approval(company)
      # Also when they changed their address again before this ran.
      return if company.awaiting_email_confirmation?

      postponed_at = company.approval_email_postponed_at
      return if Spree::Company.where(id: company.id).where.not(approval_email_postponed_at: nil).update_all(approval_email_postponed_at: nil).zero?

      begin
        deliver_approved_email(company)
      rescue StandardError
        # Nothing was queued, so the retry of this job has to find it unsent.
        Spree::Company.where(id: company.id).update_all(approval_email_postponed_at: postponed_at)
        raise
      end
    end

    def deliver_approved_email(company)
      return unless company.store.sends_customer_email?('spree/company_mailer/approved_email')

      enqueue!(CompanyMailer.approved_email(company.id))
    end

    # Rails answers false, and raises nothing, when the queue refuses a job.
    def enqueue!(message)
      message.deliver_later || raise(ActiveJob::EnqueueError, 'The email was not queued')
    end

    def find_company(event)
      Spree::Company.find_by_prefix_id(event.payload['id'])
    end
  end
end
