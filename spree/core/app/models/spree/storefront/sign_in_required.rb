module Spree
  module Storefront
    # Raised instead of {AccessDenied} when the caller holds the guest token of
    # a cart or order a customer has since adopted, and sends no sign-in. That
    # caller is most likely the customer whose session lapsed, so the API
    # answers 401 and a storefront signs them back in rather than dropping the
    # cart. Another customer is still refused with 403.
    class SignInRequired < AccessDenied
    end
  end
end
