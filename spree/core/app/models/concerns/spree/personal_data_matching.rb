module Spree
  # Finds the rows that belong to one person across the tables that record an
  # email without owning a customer.
  #
  # Shared by the access export and the erasure workflow so the two cannot
  # disagree about which rows are about this person — an address one of them
  # reaches and the other does not is either data disclosed but not erased, or
  # erased but never disclosed.
  #
  # Matching is case-insensitive because the models disagree: a customer's and
  # an order's address keeps the casing it was typed in, while a newsletter
  # address is stored downcased. Someone who checks out as `Ada@Example.com`
  # and subscribes as `ada@example.com` is one person, and an exact comparison
  # would leave the guest checkout behind — still holding their name, street
  # and IP address — after they asked to be forgotten.
  module PersonalDataMatching
    extend ActiveSupport::Concern

    private

    # Rows of `model` owned by this customer, plus the ones left behind by a
    # guest checkout: someone who ordered as a guest and registered afterwards
    # has purchases carrying their address and IP with a null customer.
    #
    # @param model [Class] an ActiveRecord class with `customer_id` and `email`
    # @param email [String] the address to match, before any redaction
    # @param customer_id [String, Integer]
    # @param store_id [Integer, nil] the customer's store; see #with_email
    # @return [ActiveRecord::Relation]
    def rows_about_person(model, email:, customer_id:, store_id: nil)
      model.where(customer_id: customer_id).
        or(with_email(model, email, store_id: store_id).where(customer_id: nil))
    end

    # Every card this person used: saved to the account — including ones they
    # removed, since cards are soft-deleted — plus the ones a guest checkout
    # left behind, which carry no customer and are reachable only through the
    # payment that spent them. A payment names exactly one of a cart, an order
    # or a group, and keeps the cart one until completion repoints it.
    #
    # @param customer [Spree::Customer]
    # @param email [String] the address to match, before any redaction
    # @return [Array<Integer, String>]
    def personal_card_ids(customer, email:)
      cards = Spree::Payment.where(source_type: 'Spree::CreditCard')

      from_payments = cards.where(order_id: purchases_about_person(Spree::Order, customer, email: email).select(:id)).
                      or(cards.where(cart_id: purchases_about_person(Spree::Cart, customer, email: email).select(:id))).
                      or(cards.where(order_group_id: purchases_about_person(Spree::OrderGroup, customer, email: email).select(:id))).
                      pluck(:source_id)

      (customer.credit_cards.with_deleted.ids + from_payments).compact.uniq
    end

    # Consent this person gave, whether the account recorded it or an order did
    # before the account existed.
    #
    # @param customer [Spree::Customer]
    # @param email [String]
    # @return [ActiveRecord::Relation]
    def personal_consent_records(customer, email:)
      Spree::ConsentRecord.
        where(owner_type: customer.class.base_class.to_s, owner_id: customer.id).
        or(with_email_not_owned_by_others(Spree::ConsentRecord, email,
                                          customer_type: customer.class.base_class.to_s,
                                          customer_id: customer.id,
                                          store_id: customer.try(:store_id)))
    end

    # Newsletter sign-ups. Unlike a purchase, a sign-up at this address is this
    # person's whoever owns the row — the address IS the subscription, so there
    # is no unowned-only narrowing here.
    #
    # @param customer [Spree::Customer]
    # @param email [String]
    # @return [ActiveRecord::Relation]
    def personal_newsletter_subscribers(customer, email:)
      Spree::NewsletterSubscriber.where(customer_id: customer.id).
        or(with_email(Spree::NewsletterSubscriber, email, store_id: customer.try(:store_id)))
    end

    # Named for the two callers that spell the email differently: the export
    # reads the live address, the erasure the one captured before redaction.
    #
    # @param model [Class]
    # @param customer [Spree::Customer]
    # @param email [String]
    # @return [ActiveRecord::Relation]
    def purchases_about_person(model, customer, email:)
      rows_about_person(model, email: email, customer_id: customer.id, store_id: customer.try(:store_id))
    end

    # Rows of `model` whose `email` is this address, whatever its casing.
    #
    # The exact match goes through the model, so a table whose email the app
    # encrypts is still matched: SQL only ever sees its ciphertext.
    #
    # @param model [Class]
    # @param email [String]
    # @param store_id [Integer, nil] the customer's store. Another store's
    #   rows are included only while no customer of that store holds the
    #   address: there they belong to that store's own customer, while a guest
    #   checkout from before customers had stores is still this person's.
    # @return [ActiveRecord::Relation]
    def with_email(model, email, store_id: nil)
      rows = model.where(email: email.to_s).
             or(model.where(model.arel_table[:email].lower.eq(email.to_s.downcase)))
      return rows unless store_id && model.column_names.include?('store_id')

      customers = Spree.customer_class.unscoped
      held_elsewhere = customers.where(customers.arel_table[:email].lower.eq(email.to_s.downcase)).
                       where.not(store_id: [store_id, nil]).select(:store_id)
      rows.where(store_id: store_id).or(rows.where.not(store_id: held_elsewhere))
    end

    # Rows at this address that no *other* person already owns.
    #
    # Consent given before an account existed is owned by nothing, or by the
    # order it was given during — both are this person's. A row owned by a
    # different customer is theirs, however the address now reads: addresses
    # get reused, and someone signing up at a colleague's old one must not
    # inherit their consent history or be able to erase it.
    #
    # @param model [Class] an ActiveRecord class with a polymorphic `owner`
    # @param email [String]
    # @param customer_type [String] the owner type that denotes an account
    # @param customer_id [String, Integer]
    # @return [ActiveRecord::Relation]
    def with_email_not_owned_by_others(model, email, customer_type:, customer_id:, store_id: nil)
      with_email(model, email, store_id: store_id).
        where.not(owner_type: customer_type).
        or(with_email(model, email, store_id: store_id).where(owner_type: customer_type, owner_id: customer_id)).
        or(with_email(model, email, store_id: store_id).where(owner_type: nil))
    end
  end
end
