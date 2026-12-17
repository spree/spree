module SpreeAvalara
  # Gives a store connected to Avalara one exemption reason per entity use code,
  # beside the neutral ones core seeds, so a new install and an upgraded store
  # offer the same list. Found by code or name, so a reason the merchant added,
  # renamed or re-coded is left alone. TAXABLE is not a reason to be exempt.
  class SeedExemptionReasons
    # What earlier versions named N, which Avalara defines as local government.
    LEGACY_EDUCATIONAL_REASON = 'Educational org (N)'.freeze

    Result = Struct.new(:created, :moved, :refusals, keyword_init: true)

    # @param store [Spree::Store]
    # @return [SpreeAvalara::SeedExemptionReasons::Result] reasons created, the
    #   educational reason moved (0 or 1), and why a move was refused
    def self.call(store:)
      new(store).call
    end

    def initialize(store)
      @store = store
    end

    def call
      refusals = []
      moved = move_educational_reason(refusals)

      created = EntityUseCodes::ALL.except('TAXABLE').count do |code, label|
        reasons.find_or_create_by_code_or_name!(code: code, name: name_for(code, label)).previously_new_record?
      end

      Result.new(created: created, moved: moved, refusals: refusals)
    end

    private

    attr_reader :store

    def reasons
      store.tax_exemption_reasons
    end

    def name_for(code, label)
      "#{label.capitalize} (#{code})"
    end

    # Before creating, so the M reason it becomes is not created beside it. A
    # store whose own reasons already hold M, or the name, keeps it on N, since
    # which of the two its certificates belong to is the merchant's call.
    def move_educational_reason(refusals)
      reason = reasons.find_by(code: 'N', name: LEGACY_EDUCATIONAL_REASON)
      return 0 if reason.nil?
      return 1 if reason.update(code: 'M', name: name_for('M', EntityUseCodes::ALL['M']))

      refusals << "#{LEGACY_EDUCATIONAL_REASON.inspect} left on N (#{reason.errors.full_messages.to_sentence})"
      0
    end
  end
end
