module Spree
  module Emails
    module Samples
      class CompanyApproved < CompanyInvitation
        def variables
          super.slice(:company)
        end
      end
    end
  end
end
