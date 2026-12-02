module Spree
  module Api
    module V3
      module Seller
        # The operator's price shape, except `currency` may be left out: the
        # request's currency is assumed (see `default_price_currencies`).
        class PriceRequestSchema < Spree::Api::V3::RequestSchema
          attribute :currency, :currency,
                    example: 'USD',
                    description: "Omit to price in the request's currency: the `X-Spree-Currency` header or `currency` " \
                                 "parameter when the store supports it, otherwise the store's default currency."
          attribute :amount, :decimal,
                    required: true,
                    example: '24.00',
                    description: 'A canonical decimal string (`"1234.56"`: period decimal, no grouping). ' \
                                 'The API does not parse localized input.'
          attribute :compare_at_amount, :decimal, nullable: true, example: '30.00'
        end
      end
    end
  end
end
