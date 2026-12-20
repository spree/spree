# frozen_string_literal: true

module Spree
  module SellerRequirements
    # The seller has accepted the marketplace's terms.
    #
    # `terms_effective_from` is how a marketplace asks again after rewriting
    # them: everyone who accepted before that date falls back to unmet, and
    # the seller sees the requirement return to their checklist.
    class AcceptTerms < Spree::SellerRequirement
      # What the seller reads in the panel. Optional: a marketplace that
      # already publishes customer Terms of Service can leave this blank
      # and the checklist falls back to that policy, so the two cannot
      # drift. A seller agreement that is not the shopper-facing document
      # is written here instead.
      preference :terms_body, :text, default: nil, nullable: true
      # `:date`, so the dashboard renders a date picker rather than a text box
      # an operator can type a malformed date into. The value stays a
      # `yyyy-MM-dd` string on the wire and in storage — see `effective_from`
      # for why the timezone is applied on read rather than at coercion.
      preference :terms_effective_from, :date, default: nil
      # A published copy of the same terms, for a marketplace that also
      # hosts them on a public page. Optional — the panel renders the
      # body above; this is the "open the full document" link.
      preference :terms_url, :string, default: nil

      # A date nobody can parse would otherwise read as "no date at all", and
      # this requirement would quietly count sellers on years-old terms as
      # having accepted the current ones. Refused on save so it cannot be
      # stored, rather than interpreted generously afterwards.
      validate :terms_effective_from_must_be_a_date
      # The seller panel renders it as a link. Trimmed and checked only when
      # the link itself changes, so a requirement saved before this check
      # existed can still be saved for another reason, its other preferences
      # included.
      before_validation(if: :terms_url_changed?) { self.preferred_terms_url = preferred_terms_url.strip if preferred_terms_url.is_a?(String) }
      validates :preferred_terms_url, url: { allow_blank: true, message: :invalid_url }, if: :terms_url_changed?

      def met_by_seller?(seller)
        accepted_at = seller.terms_accepted_at
        return false if accepted_at.blank?
        return true if effective_from.blank?

        accepted_at >= effective_from
      end

      # The terms themselves, so the seller can read what they are accepting.
      # `action_url` is the checklist's existing "go here" channel for a
      # published copy; the body is what the panel renders inline. The panel
      # renders it as a link, so a stored value that is not an http(s)
      # address is not handed out.
      #
      # @return [String, nil]
      def action_url(_seller)
        Spree::Delivery.http_url(preferred_terms_url)
      end

      # Sanitized markup the seller reads before accepting. The requirement's
      # own body wins; otherwise the store's Terms of Service, so a
      # marketplace that already wrote that policy does not write it twice.
      #
      # @return [String, nil]
      def terms_html
        source = preferred_terms_body.presence || store_terms_body
        return if source.blank?

        Spree::RichTextSanitizer.sanitize(source).presence
      end

      # `iso8601`, not `parse`: parse fills in whatever a value leaves out, so
      # "09:00" becomes nine o'clock *today* and the threshold would move every
      # midnight — sellers who met it yesterday would fall out of compliance
      # overnight. A cut-off has to be a fixed instant.
      #
      # Read in the store's timezone, not the server's: a date the operator
      # types means midnight where they trade, and interpreting "2026-01-01"
      # in UTC would move the deadline by hours for everyone else.
      #
      # @return [ActiveSupport::TimeWithZone, nil]
      def effective_from
        return nil if preferred_terms_effective_from.blank?

        # `find_zone` answers nil for a zone it does not know, so a store
        # carrying a bad value falls back rather than raising here.
        zone = Time.find_zone(store&.preferred_timezone.to_s) || Time.zone

        zone.iso8601(preferred_terms_effective_from.to_s)
      rescue ArgumentError, Date::Error
        nil
      end

      private

      def terms_url_changed?
        preferred_terms_url != attribute_in_database(:preferences)&.dig('terms_url')
      end

      def terms_effective_from_must_be_a_date
        return if preferred_terms_effective_from.blank?
        return if effective_from.present?

        # On the preference rather than :base, so the operator's form marks the
        # field they got wrong instead of only showing a summary line.
        errors.add(:preferred_terms_effective_from, :invalid_terms_effective_from,
                   message: I18n.t('spree.seller_requirements.invalid_terms_effective_from'))
      end

      def store_terms_body
        return if store.nil?

        store.policies.with_matching_name(I18n.t('spree.terms_of_service')).detect(&:with_body?)&.body
      end
    end
  end
end
