module Spree
  module Api
    module V3
      class TaxIdentifierKindSerializer
        include Alba::Resource
        include Typelizer::DSL

        typelize kind: [:string, comment: 'What to send as the `kind` of a tax number. Extensions may add more.'],
                 name: [:string, comment: "The kind's name in the language of the request."]

        attributes :kind, :name
      end
    end
  end
end
