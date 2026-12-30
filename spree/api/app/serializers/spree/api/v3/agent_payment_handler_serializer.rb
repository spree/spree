module Spree
  module Api
    module V3
      # A Universal Commerce Protocol payment handler a payment method offers
      # to shoppers' AI agents.
      class AgentPaymentHandlerSerializer
        include Alba::Resource
        include Typelizer::DSL

        typelize name: [:string, comment: 'The handler name agents look for, such as com.example.payments'],
                 id: [:string, comment: "The provider's short name and the payment method's id. An instrument names it as handler_id."],
                 version: :string,
                 spec: [:string, nullable: true, comment: "Address of the handler's specification"],
                 schema: [:string, nullable: true, comment: 'Address of the JSON Schema of config'],
                 config: ['Record<string, unknown>', comment: 'Public values the agent needs to issue a credential'],
                 instruments: ['Array<{ type: string; config?: Record<string, unknown>; constraints?: Record<string, unknown> }>',
                               comment: "The instruments the handler accepts, such as { type: 'card' }"]

        attributes :name, :id, :version, :spec, :schema, :config, :instruments
      end
    end
  end
end
