module Spree
  module Customers
    # Erases a customer's personal data while leaving the business record
    # intact — GDPR Art. 17 against the accounting-retention obligations that
    # outlive it.
    #
    # The distinction this flow rests on: an order is not personal data, it is
    # a financial record with personal data attached. So totals, tax lines,
    # line items, payments and refunds are never touched, and everything that
    # identifies a person is replaced. Deletion is not on offer — destroying
    # completed orders would trade one legal obligation for another, which is
    # why `Spree::Customer` refuses to be destroyed once it has bought
    # something.
    #
    # Jurisdiction survives on purpose. City, state, country and a truncated
    # postcode stay readable on order addresses because a tax audit has to
    # establish where a sale was taxed; a street line and a name do not serve
    # that and go.
    #
    # This is the only sanctioned erasure path. Anything that adds a table
    # carrying customer-identifiable data extends this flow in the same
    # change — there is a schema guard spec that fails when it does not.
    class Anonymize < Spree::Workflow
      include Spree::PersonalDataMatching

      hooks :validate, :after_anonymize

      # The customer's email as it was before erasure. An +after_anonymize+
      # handler releasing the person's data held by a third party reads it
      # here, because the customer record already holds the tombstone.
      #
      # @return [String, nil]
      attr_reader :original_email

      # What replaces a name. Recognisable as a tombstone rather than looking
      # like a real person called Anonymized.
      REDACTED_NAME = 'Redacted'.freeze

      # A domain under a reserved TLD (RFC 2606), so anonymized addresses pass
      # email validation without being deliverable or colliding with real ones.
      REDACTED_DOMAIN = 'example.invalid'.freeze

      # @param customer [Spree::Customer] the data subject
      # @param store [Spree::Store, nil] the store the request arrived at,
      #   recorded on the event. A customer belongs to one store, and so do
      #   the guest rows matched by their email.
      # @param requested_by [Object, nil] the staff actor; nil for
      #   self-service erasure
      # @return [Spree::ServiceModule::Result] the anonymized customer
      def perform(customer:, store: nil, requested_by: nil)
        super

        step :capture_original_email

        # Veto point — a host app that must keep a customer identifiable for
        # an open dispute, a fraud investigation or a legal hold rejects here.
        run_hooks :validate

        # Read-only: both only collect the attachments for the purge that runs
        # after the commit, so they stay out of the transaction rather than
        # holding locks on orders and carts while they scan. They must still
        # run before the step that rewrites the email, since they match on it.
        step :remove_purchase_order_documents
        step :remove_carrier_documents
        step :remove_buyer_order_documents

        committed = false

        ApplicationRecord.transaction do
          # Inside the transaction so the claim rolls back with the redaction
          # it guards. Claimed before any of it, so a second erasure racing
          # this one finds the row taken rather than rewriting the same person.
          step :claim_erasure
          step :anonymize_account
          step :anonymize_address_book
          step :anonymize_order_addresses
          step :anonymize_order_paperwork
          # Reads the purchases by email, so it runs before the step that
          # rewrites it.
          step :anonymize_payment_sources
          step :anonymize_purchases
          step :forget_gateway_profiles
          step :anonymize_identities
          step :anonymize_sessions
          step :anonymize_merchant_annotations
          step :remove_tax_identifiers
          step :anonymize_consent_records
          step :anonymize_data_requests
          step :record_consent_withdrawal
          step :remove_newsletter_subscriptions
          committed = true
        end

        # Nothing below this line describes what happened unless the redaction
        # actually stuck. `ActiveRecord::Rollback` is swallowed by the block
        # above rather than re-raised, so without the flag a rolled-back
        # erasure would purge the person's files — which no rollback can undo —
        # announce `customer.anonymized` to every subscriber, run the hooks that
        # release gateway data, and hand back success, for a row that is still
        # fully identified.
        unless committed
          return failure(customer, I18n.t('spree.customer_errors.anonymize_failed'))
        end

        purge_collected_attachments

        # Before the event and the hooks: the claim and the redaction were
        # written by UPDATE statements that leave this instance holding the
        # old values, so a subscriber reading `anonymized_at` off the payload
        # would be told the person is still identified.
        customer.reload

        customer.publish_event(
          'customer.anonymized', nil,
          store_id: store&.prefixed_id, requested_by_id: requested_by&.prefixed_id
        )

        run_hooks :after_anonymize
        success(customer)
      end

      private

      # Read before anything rewrites it — guest rows are found by address.
      def capture_original_email
        @original_email = customer.email
        @accepted_marketing = customer.accepts_email_marketing?
      end

      # Stamped rather than claimed, because erasing an already-erased person
      # has to stay possible. Personal data can come back onto an account after
      # the fact — a new address, a tax registration, a note — and refusing a
      # second run would leave it there with nothing able to remove it.
      # Re-scrubbing someone already scrubbed costs nothing and is the only
      # cleanup path there is.
      #
      # Two erasures racing each other therefore both run, which is safe: every
      # step overwrites rather than accumulating, so whichever finishes last
      # leaves the same row. What the timestamp must not do is move backwards
      # on a re-run — it records when the person was first forgotten.
      #
      # The stamp is taken under the customer's row lock, which a queued access
      # request holds while it builds and attaches its export. That is what
      # keeps the two apart: either the export is written before this erasure
      # looks for attachments and gets purged with them, or this claim lands
      # first and the export is refused. Without the lock an export can attach
      # after the scan has already run, stranding a full personal-data file
      # nothing will ever purge.
      def claim_erasure
        customer.with_lock do
          return if customer.reload.anonymized_at.present?

          customer.class.where(id: customer.id, anonymized_at: nil).
            update_all(anonymized_at: Time.current, updated_at: Time.current)
        end
      end

      # The account itself. `update_columns` throughout this flow: validations
      # and callbacks have nothing to add to a redaction, and the email
      # uniqueness check would be a wasted query against a UUID.
      def anonymize_account
        customer.update_columns(
          email: anonymous_email,
          email_confirmed_at: nil,
          first_name: REDACTED_NAME,
          last_name: REDACTED_NAME,
          phone: nil,
          accepts_email_marketing: false,
          email_marketing_consent_updated_at: Time.current,
          email_marketing_consent_source: Spree::ConsentRecord::ANONYMIZATION,
          selected_locale: nil,
          metadata: {},
          internal_note: nil,
          # The credential goes with the identity. Left in place, whoever knew
          # the old password could sign back in and write the name and phone
          # straight back — and a second erasure would then be refused as
          # already done.
          password_digest: nil,
          updated_at: Time.current
        )

        purge_after_commit(customer.avatar)
      end

      # The customer's own address book — soft-deleted as well as scrubbed,
      # since nothing needs to render it again.
      #
      # Reads the table rather than `customer.addresses`, which is scoped to
      # `deleted_at: nil`: an address the person removed years ago is still
      # their street address sitting in the database, and erasure has to reach
      # it.
      def anonymize_address_book
        # One row can be both: checkout account creation re-homes the order's
        # address snapshot onto the new customer, so it sits in the address
        # book while still being what the order was shipped to. Soft-deleting
        # it would contradict the order path, which deliberately leaves those
        # rows undeleted so a tax enquiry can still read the jurisdiction off
        # the sale.
        snapshot_ids = purchase_address_ids

        Spree::Address.where(owner_type: customer.class.base_class.to_s, owner_id: customer.id).
          find_each do |address|
            redact_address(address, deleted: snapshot_ids.exclude?(address.id))
          end
      end

      # Address snapshots on orders and carts. These are not the customer's
      # address book: they are what was on the purchase at the time, and the
      # order keeps them.
      #
      # Carts are their own table since the Cart/Order split, so an abandoned
      # checkout holds its own copy of wherever the person was having it sent,
      # and a checkout split across sellers keeps one on the group beside the
      # copies on each seller's order.
      def anonymize_order_addresses
        address_ids = purchase_address_ids
        return if address_ids.empty?

        # An order can point straight at a row somebody else owns — a B2B
        # checkout selects the company's site rather than copying it — and
        # redacting that would overwrite the shared address for every other
        # member and every other order. Only rows this person owns, or rows
        # nobody owns, are this erasure's to rewrite.
        #
        # Ownership is the id alone, never the type. A snapshot taken from a
        # company site keeps its owner_type so the copy stays addressed to a
        # business rather than to a person, so matching on the type too would
        # skip exactly those copies — and an erasure that quietly covers less
        # than it did raises nothing.
        snapshots = Spree::Address.where(id: address_ids)
        mine = snapshots.where(owner_type: customer.class.base_class.to_s, owner_id: customer.id)
        unowned = snapshots.where(owner_id: nil)

        mine.or(unowned).find_each do |address|
          redact_address(address, deleted: false)
        end
      end

      # Every address a purchase points at. Read once and shared with the
      # address-book step, which must not soft-delete a row that is also one
      # of these.
      #
      # @return [Array<Integer, String>]
      def purchase_address_ids
        @purchase_address_ids ||= [
          owned_purchases(Spree::Order).pluck(:bill_address_id, :ship_address_id),
          owned_purchases(Spree::Cart).pluck(:bill_address_id, :ship_address_id),
          owned_purchases(Spree::OrderGroup).pluck(:bill_address_id, :ship_address_id),
          # A fulfillment keeps the address it was created with, so changing
          # the order's ship address afterwards strands the old row: it is
          # still the street the parcel went to, and nothing else points at it.
          Spree::Fulfillment.where(order_id: owned_purchases(Spree::Order).select(:id)).
            pluck(:address_id),
          # Where the person asked for an invoice to be addressed.
          Spree::InvoiceRequest.where(order_id: owned_purchases(Spree::Order).select(:id)).
            pluck(:billing_address_id)
        ].flatten.compact.uniq
      end

      # Orders, carts and order groups. The money stays; the person goes.
      #
      # An abandoned cart is not a financial record and could simply be
      # deleted, but scrubbing it keeps one rule for every purchase-shaped row
      # and leaves nothing for a later feature to resurrect.
      def anonymize_purchases
        # Read before the rewrite below: a guest purchase matches only by the
        # email it is about to lose.
        bought_line_ids = Spree::LineItem.where(order_id: owned_purchases(Spree::Order).select(:id)).
                          or(Spree::LineItem.where(cart_id: owned_purchases(Spree::Cart).select(:id))).pluck(:id)

        scrubbed = {
          email: customer.email,
          customer_note: nil,
          last_ip_address: nil,
          metadata: {},
          updated_at: Time.current
        }

        # Custom fields on their purchases go too: what the shopper typed at
        # checkout is about them, and so can be what staff wrote beside it.
        # Before the scrub, which changes the email a guest purchase is found by.
        # Their lines stay, for the order history, but lose what was typed on
        # them: an engraving is often a name.
        { Spree::Order => :order_id, Spree::Cart => :cart_id }.each do |model, line_item_owner_column|
          purchase_ids = owned_purchases(model).select(:id)
          Spree::CustomField.where(resource_type: model.polymorphic_name, resource_id: purchase_ids).delete_all_with_translations
          line_item_ids = Spree::LineItem.where(line_item_owner_column => purchase_ids).select(:id)
          Spree::CustomField.where(resource_type: Spree::LineItem.polymorphic_name, resource_id: line_item_ids).delete_all_with_translations
        end

        # Orders carry a staff-written note that carts have no column for, so
        # each is scrubbed to the columns it actually has.
        # Read before the scrub: rewriting a guest order's email is what stops
        # it matching the address it was found by.
        order_ids = owned_purchases(Spree::Order).ids
        owned_purchases(Spree::Order).update_all(scrubbed.merge(internal_note: nil))
        # Timeline comments are staff free text like the note, so they go too,
        # on the customer and on their orders; every other timeline entry
        # references the customer, never copies them.
        Spree::Activity.comments.where(subject_type: Spree::Order.polymorphic_name, subject_id: order_ids).delete_all
        customer.activities.comments.delete_all if customer.respond_to?(:activities)
        owned_purchases(Spree::Cart).update_all(scrubbed)

        owned_purchases(Spree::OrderGroup).
          update_all(email: customer.email, metadata: {}, updated_at: Time.current)

        # Someone the buyer named as a gift card recipient goes with the
        # purchase. The card, a bearer instrument already delivered, stays.
        Spree::GiftCardRecipient.where(line_item_id: bought_line_ids).
          update_all(email: customer.email, name: nil, message: nil, updated_at: Time.current)
      end

      # Everything this person bought, however they were signed in at the time.
      #
      # Matched by email as well as by customer, because a guest checkout
      # leaves `customer_id` null: someone who ordered as a guest and
      # registered afterwards has purchases carrying their address and IP that
      # the account does not own.
      #
      # @param model [Class]
      # @return [ActiveRecord::Relation]
      def owned_purchases(model)
        purchases_about_person(model, customer, email: @original_email)
      end

      # Cards keep their last four digits and expiry — a refund against a
      # retained order has to be traceable — and lose the cardholder name.
      #
      # Deliberately NOT soft-deleted: `Spree::Payment#source` carries no
      # `with_deleted` scope, so a deleted card reads back as nil and a refund
      # or void on a past order would lose the source it needs. Erasing the
      # name is what this step is for; hiding the row would break the ledger
      # the rest of the flow is preserving.
      # The buyer uploaded it, so it is theirs: a purchase order routinely
      # carries letterhead, a name and an address, and redacting the text
      # columns around it would leave the document itself in private storage.
      # The order keeps its `po_number` — that reference is the merchant's
      # record of the sale, not a file about the person.
      def remove_purchase_order_documents
        [Spree::Order, Spree::Cart].each do |model|
          # Asked of the attachments table rather than by loading every
          # purchase to find the few that carry a file: most people have none,
          # and this step runs inside the erasure's transaction.
          ActiveStorage::Attachment.
            where(record_type: model.name, name: 'po_document',
                  record_id: owned_purchases(model).select(:id)).
            find_each { |attachment| purge_after_commit(attachment) }
        end
      end

      # What the buyer uploaded to their orders from their account. Staff and
      # seller uploads stay: they are the merchant's paperwork. Invoices are
      # never touched — the law keeps them, and Spree::Invoice is not here.
      def remove_buyer_order_documents
        Spree::OrderDocument.where(order_id: owned_purchases(Spree::Order).select(:id), uploaded_by_customer: true).
          includes(file_attachment: :blob).find_each do |document|
            @buyer_order_document_ids = (@buyer_order_document_ids || []) << document.id
            purge_after_commit(document.file_attachment) if document.file_attachment
          end
      end

      # The company name and tax number the buyer asked an invoice to carry —
      # an invoice already issued keeps them, as the law requires; the request
      # is only how they got there — and the rows of the documents whose files
      # remove_buyer_order_documents collected.
      def anonymize_order_paperwork
        Spree::InvoiceRequest.where(order_id: owned_purchases(Spree::Order).select(:id)).
          update_all(company_name: nil, tax_id: nil, updated_at: Time.current)
        Spree::OrderDocument.where(id: @buyer_order_document_ids).delete_all if @buyer_order_document_ids.present?
      end

      # A carrier label is a picture of the parcel's address: the buyer's name
      # and street are printed on the PDF, so rewriting the address row leaves
      # the document still carrying them.
      def remove_carrier_documents
        order_ids = owned_purchases(Spree::Order).select(:id)

        owner_ids = {
          'Spree::Fulfillment' => Spree::Fulfillment.where(order_id: order_ids).select(:id),
          'Spree::Return' => Spree::Return.where(order_id: order_ids).select(:id)
        }

        owner_ids.each do |owner_type, ids|
          Spree::ShippingLabel.where(owner_type: owner_type, owner_id: ids).with_attached_file.find_each do |label|
            purge_after_commit(label.file)
          end
        end
      end

      def anonymize_payment_sources
        # Cards are soft-deleted, so a wallet the person emptied still holds
        # their name until this reads past the default scope.
        Spree::CreditCard.with_deleted.where(id: personal_card_ids(customer, email: @original_email)).
          update_all(name: REDACTED_NAME, metadata: {}, updated_at: Time.current)
      end


      # Drops the local mapping to the customer object the processor holds.
      #
      # This does not delete anything at the gateway — nothing here calls one,
      # and a gateway call belongs outside the transaction. A merchant whose
      # processor agreement requires deletion there does it through the
      # `after_anonymize` hook, which runs with the erased customer in hand.
      def forget_gateway_profiles
        customer.gateway_customers.destroy_all
      end

      def anonymize_identities
        customer.identities.destroy_all
      end

      # Refresh tokens carry an IP and a user agent, and an anonymized account
      # should not stay signed in anywhere — nor keep apps it connected over
      # OAuth, which the password column cleared above no longer revokes.
      def anonymize_sessions
        Spree::RefreshToken.where(user_type: customer.class.base_class.to_s, user_id: customer.id).delete_all
        customer.revoke_oauth_access!
      end

      # Merchant-defined data about the person: custom field values, the tags
      # staff filed them under, and the lists they built.
      #
      # The access export discloses all three as this person's data, so
      # erasure has to reach them or the two halves disagree about what the
      # store holds. The schema tripwire cannot catch these — a custom field's
      # value lives in a column called `value`, which no PII-shaped name
      # pattern will ever match.
      # The registration on the account itself. Snapshots frozen onto orders
      # stay put — they are part of the invoice, like the address beside them —
      # but the profile copy is live identifying data with nothing keeping it.
      def remove_tax_identifiers
        customer.tax_identifiers.destroy_all if customer.respond_to?(:tax_identifiers)

        # A company's cart falls back to the buyer's own number when the company
        # has none, and completing it moves its payment sessions to the order.
        sessions = Spree::PaymentSession.with_deleted
        sessions.where(cart_id: Spree::Cart.where(customer_id: customer.id).select(:id)).
          or(sessions.where(order_id: Spree::Order.where(customer_id: customer.id).select(:id))).
          where.not(tax_identifier_snapshot: nil).update_all(tax_identifier_snapshot: nil, updated_at: Time.current)
      end

      def anonymize_merchant_annotations
        customer.custom_fields.destroy_all if customer.respond_to?(:custom_fields)
        customer.tag_list = [] if customer.respond_to?(:tag_list)
        customer.save(validate: false) if customer.changed?
        customer.wishlists.destroy_all

        # A membership is only a link between this person and a company, and
        # after an erasure it would leave a Redacted account on the roster —
        # which at a one-person firm still says who they were. The orders keep
        # their own company reference, so the tax trail is unaffected.
        customer.company_memberships.destroy_all
        customer.registered_companies.update_all(registered_by_id: nil, updated_at: Time.current)
        # The certificate is the company's evidence and stays with it.
        customer.submitted_tax_exemption_certificates.update_all(submitted_by_id: nil, updated_at: Time.current)

        # The balance is money and survives, but the note beside it is free
        # text a staff member wrote about this person — the same reasoning
        # that clears the note on the account itself.
        customer.store_credits.update_all(memo: nil, updated_at: Time.current)
      end

      # The consent rows keep their purpose, source and timestamp — the proof
      # that consent was given survives the person — but lose the contact
      # details and device fingerprints attached to them.
      #
      # Matched by email as well as by owner: a guest checkout records consent
      # against the ORDER, not the account, so a person who bought as a guest
      # before registering has rows this customer does not own.
      def anonymize_consent_records
        personal_consent_records(customer, email: @original_email).
          update_all(email: nil, ip_address: nil, user_agent: nil, updated_at: Time.current)
      end

      # The requests themselves carry the address they were made from. The
      # record of the request survives — a controller has to be able to show
      # it answered one — but the address on it is the very thing being
      # erased, so it becomes the anonymized one.
      def anonymize_data_requests
        requests = Spree::DataRequest.where(customer_id: customer.id)

        # The export files are the erasure's blind spot: each one is a
        # complete copy of everything being erased, sitting behind a link that
        # stays live for days. Rewriting the row's email would leave the
        # payload itself untouched and still fetchable.
        requests.with_attached_export_file.each do |data_request|
          purge_after_commit(data_request.export_file)
        end

        # The token goes too, so a link already emailed stops resolving rather
        # than waiting out its expiry. Confirmation links are bound to it, so
        # a request still waiting for one can never be confirmed.
        requests.awaiting_confirmation.update_all(status: 'lapsed', updated_at: Time.current)
        requests.update_all(
          email: customer.email,
          download_token: nil,
          expires_at: nil,
          updated_at: Time.current
        )
      end

      # Matched by email as well as by customer: guest checkout subscribes with
      # `customer: nil`, so the person's address sits in a row that never
      # pointed at an account.
      # Erasure withdraws marketing consent on the person's behalf. That is a
      # consent decision like any other, so it is recorded as one rather than
      # only flipping the column — the row is what the history is read from.
      def record_consent_withdrawal
        return unless @accepted_marketing

        consent_store = store || Spree::Current.store
        # A console or rake caller may have no store in scope. The erasure is
        # the obligation; the note about it is not worth failing one over.
        return if consent_store.nil?

        Spree::ConsentRecord.record!(
          store: consent_store,
          owner: customer,
          purpose: Spree::ConsentRecord::EMAIL_MARKETING,
          source: Spree::ConsentRecord::ANONYMIZATION,
          accepted: false
        )
      end

      def remove_newsletter_subscriptions
        personal_newsletter_subscribers(customer, email: @original_email).destroy_all
      end

      # @param attachment [ActiveStorage::Attached::One, ActiveStorage::Attachment]
      def purge_after_commit(attachment)
        return if attachment.respond_to?(:attached?) && !attachment.attached?

        @attachments_to_purge ||= []
        @attachments_to_purge << attachment
      end

      def purge_collected_attachments
        Array(@attachments_to_purge).each(&:purge_later)
        @attachments_to_purge = nil
      end

      # @param address [Spree::Address]
      # @param deleted [Boolean] whether to soft-delete it as well
      # What the person left on an address, rewritten; the address itself kept
      # readable enough to answer a tax enquiry.
      #
      # A snapshot copied from a company site is the narrower case. The dock
      # and the trading name on it are the business's, not this person's, and
      # erasing them would take the merchant's record of a lawful sale with
      # them — so only the contact details go. A business address is allowed
      # to name nobody, which is why those fields are emptied rather than
      # stamped: writing "Redacted" where a company never named anyone would
      # invent a person who was not there.
      def redact_address(address, deleted:)
        attributes =
          if address.business_owned?
            { first_name: nil, last_name: nil }
          else
            {
              first_name: REDACTED_NAME,
              last_name: REDACTED_NAME,
              address1: REDACTED_NAME,
              address2: nil,
              company: nil,
              label: nil,
              latitude: nil,
              longitude: nil,
              postal_code: truncated_postal_code(address.postal_code)
            }
          end

        attributes.merge!(phone: nil, alternative_phone: nil, metadata: {}, updated_at: Time.current)
        attributes[:deleted_at] = Time.current if deleted && address.deleted_at.nil?

        address.update_columns(attributes)
      end

      # Keeps enough for a tax jurisdiction, drops enough that it no longer
      # points at a household. The leading characters are the coarse part of
      # every postcode system we serve.
      #
      # @param postal_code [String, nil]
      # @return [String, nil]
      def truncated_postal_code(postal_code)
        return nil if postal_code.blank?

        postal_code.to_s.strip.first(2)
      end

      def anonymous_email
        @anonymous_email ||= "anonymized-#{SecureRandom.uuid}@#{REDACTED_DOMAIN}"
      end


    end
  end
end
