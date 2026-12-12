module SpreeVies
  # Asks VIES, the EU's VAT Information Exchange System, whether an EU VAT
  # number is registered — the registry half that core's format-only
  # {Spree::TaxIdentifiers::Validator::EuVat} leaves to an extension.
  #
  # VIES relays each question to the member state's own registry, and those go
  # down routinely. So "could not ask" and "not registered" are kept strictly
  # apart: only a registry saying no makes a number +unverified+, and an outage
  # never becomes a rejection. A check that could not be answered is queued
  # again with a growing delay.
  #
  # Every answer is recorded as evidence alongside the verdict, with the checks
  # before it, because VIES only ever answers "registered now" — and the audit
  # question for a zero-rated sale is whether the number was registered then.
  class Validator < Spree::TaxIdentifiers::Validator::EuVat
    REGISTRY = 'vies'.freeze
    HISTORY_LIMIT = 10
    TIMEOUT = 10.seconds
    MAX_ATTEMPTS = 8
    FIRST_RETRY = 5.minutes
    LAST_RETRY = 6.hours
    # How long every check waits after VIES reports too many concurrent
    # requests. The limit is VIES-wide, so asking about another number sooner
    # only extends it.
    COOL_OFF = 10.minutes
    COOL_OFF_KEY = 'spree_vies/cool_off_until'.freeze
    # A changed number is pending until the check queued for it runs. One still
    # pending this long after its last update lost that check.
    PENDING_GRACE = 1.hour

    # The failures to expect from asking VIES. Everything else is unanswered
    # too, but reported — see #call. VIES faults arrive as Valvat::LookupError;
    # the rest are the network's.
    UNANSWERED_ERRORS = [
      Valvat::LookupError, ::Timeout::Error, SocketError, SystemCallError, IOError, OpenSSL::SSL::SSLError
    ].freeze

    def self.checks_registry?
      true
    end

    def self.swept_owner_types
      [Spree.customer_class.base_class.name, 'Spree::Company', 'Spree::Seller', 'Spree::BusinessEntity']
    end

    # EU VAT numbers that should be asked about again: never asked — including
    # a verdict that arrived with no date — answered longer ago than
    # {SpreeVies.freshness}, left without an answer after every retry of a day,
    # or changed and still pending {PENDING_GRACE} later. Only owners in
    # {swept_owner_types} are re-checked.
    #
    # @return [ActiveRecord::Relation<Spree::TaxIdentifier>]
    def self.due_for_check
      identifiers = Spree::TaxIdentifier.for_kind('eu_vat').where(owner_type: swept_owner_types)

      answered = not_asked_since(identifiers.where(validation_status: %w[verified unverified]), SpreeVies.freshness.ago)
      unanswered = not_asked_since(identifiers.where(validation_status: 'unavailable'), 1.day.ago)
      stuck = identifiers.where(validation_status: 'pending', updated_at: ...PENDING_GRACE.ago)

      identifiers.where(validation_status: nil).or(answered).or(unanswered).or(stuck)
    end

    # No date means nobody here ever asked, which is true since any moment: an
    # imported number keeps the verdict it arrived with
    # (Spree::TaxIdentifier#reset_validation_verdict) and an import has no date
    # to give it.
    def self.not_asked_since(scope, moment)
      scope.where(validated_at: ...moment).or(scope.where(validated_at: nil))
    end
    private_class_method :not_asked_since

    # @param tax_identifier [Spree::TaxIdentifier]
    # @return [Spree::TaxIdentifiers::ValidationResult]
    def call(tax_identifier:)
      @tax_identifier = tax_identifier
      return answered(nil, message: 'Not a well-formed EU VAT number') unless self.class.valid_format?(tax_identifier.value)
      return deferred('VIES asked for fewer concurrent requests; waiting before asking again') if cool_off_remaining.positive?

      details = Valvat::Lookup.validate(
        tax_identifier.value,
        detail: true,
        raise_error: true,
        http: { open_timeout: TIMEOUT.to_i, read_timeout: TIMEOUT.to_i }
      )
      answered(details.presence)
    rescue Valvat::RateLimitError => e
      Rails.cache.write(COOL_OFF_KEY, COOL_OFF.from_now, expires_in: COOL_OFF)
      unanswered(e.message)
    rescue StandardError => e
      # Every failure means nobody answered, including the ones this gem has no
      # name for: letting one reach Spree::TaxIdentifiers::Validate would record
      # it as `unavailable`, replacing the last answer and the history an audit
      # needs. An unexpected one is still reported, since its usual cause is a
      # bug here rather than an outage.
      report(e) unless UNANSWERED_ERRORS.any? { |klass| e.is_a?(klass) }
      unanswered(e.message)
    end

    private

    def report(error)
      Rails.error.report(error, handled: true, context: { tax_identifier_id: @tax_identifier.id }, source: 'spree_vies')
    end

    # @param details [Hash, nil] what VIES returned for a registered number, nil
    #   when it is not registered
    def answered(details, message: nil)
      checked_at = Time.current
      status = details ? 'verified' : 'unverified'
      check = {
        'status' => status,
        'value' => @tax_identifier.value,
        'checked_at' => checked_at.iso8601,
        # Qualified checks — which need the store's own VAT number — are what
        # return a consultation number. Until a store can record one, every
        # check is a plain one, and the evidence says so.
        'qualified' => false,
        'consultation_number' => details&.dig(:request_identifier),
        'name' => details&.dig(:name),
        'address' => details&.dig(:address)
      }.compact

      Spree::TaxIdentifiers::ValidationResult.new(
        status: status,
        checked_at: checked_at,
        message: message || (details ? nil : 'VIES reports this number is not registered'),
        normalized_value: details && "#{details[:country_code]}#{details[:vat_number]}",
        evidence: check.merge('registry' => REGISTRY, 'history' => [check, *history].first(HISTORY_LIMIT))
      )
    end

    # A scheduled re-check that cannot reach VIES leaves the last answer about
    # this number standing rather than replacing it with "unavailable": the
    # number was registered when last asked, and an outage is no evidence
    # otherwise. Its date stays the old one, so it is asked about again.
    def unanswered(message)
      attempts = previous_evidence['attempts'].to_i + 1
      retry_later(attempts)
      not_answered(message, 'attempts' => attempts, 'unanswered_at' => Time.current.iso8601)
    end

    # Waiting out a cool-off is not an attempt: VIES was never asked, so the
    # check is queued again without counting towards {MAX_ATTEMPTS}.
    def deferred(message)
      Spree::TaxIdentifiers::ValidateJob.set(wait: after_cool_off).perform_later(@tax_identifier.id)
      not_answered(message, previous_evidence.slice('attempts', 'unanswered_at'))
    end

    def not_answered(message, attempt)
      attempt = { 'registry' => REGISTRY }.merge(attempt)

      if @tax_identifier.validation_status.in?(%w[verified unverified])
        Spree::TaxIdentifiers::ValidationResult.new(
          status: @tax_identifier.validation_status,
          checked_at: @tax_identifier.validated_at,
          message: message,
          normalized_value: previous_evidence['normalized_value'],
          evidence: previous_evidence.merge(attempt)
        )
      else
        Spree::TaxIdentifiers::ValidationResult.new(
          status: 'unavailable', checked_at: Time.current, message: message,
          evidence: attempt.merge('history' => history)
        )
      end
    end

    def retry_later(attempts)
      return if attempts > MAX_ATTEMPTS

      wait = [FIRST_RETRY * (2**(attempts - 1)), LAST_RETRY].min
      wait = [wait, after_cool_off].max if cool_off_remaining.positive?
      Spree::TaxIdentifiers::ValidateJob.set(wait: wait).perform_later(@tax_identifier.id)
    end

    # When to ask again after a cool-off: at a random point in the cool-off's
    # length after it ends, so the checks it held back don't all reach VIES at
    # the same moment and set it off again.
    def after_cool_off
      cool_off_remaining + rand(COOL_OFF.to_i).seconds
    end

    def cool_off_remaining
      until_time = Rails.cache.read(COOL_OFF_KEY)
      until_time ? [until_time - Time.current, 0].max : 0
    end

    # Answers only: the attempts in between would push out the answers an
    # audit needs.
    def history
      Array(previous_evidence['history'])
    end

    def previous_evidence
      @previous_evidence ||= (@tax_identifier.validation_evidence || {}).to_h.except('message')
    end
  end
end
