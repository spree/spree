module Spree
  module Api
    module V3
      # Where to send the browser after a decision ({Spree::OauthRedirect}).
      class OauthRedirectSerializer
        include Alba::Resource
        include Typelizer::DSL

        typelize redirect_uri: :string

        attributes :redirect_uri
      end
    end
  end
end
