module Spree
  module Api
    module V3
      # Only the name: the code is what the store's tax provider reads.
      class TaxExemptionReasonSerializer < BaseSerializer
        typelize name: :string

        attributes :name
      end
    end
  end
end
