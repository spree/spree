module Spree
  module Emails
    module Samples
      class CompanyCertificate < CompanyInvitation
        def variables
          super.slice(:company).merge(
            certificate: { 'certificate_number' => 'TX-RESALE-0042', 'issuing_authority' => 'Texas Comptroller' }
          )
        end
      end
    end
  end
end
