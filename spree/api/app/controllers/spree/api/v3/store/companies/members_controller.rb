module Spree
  module Api
    module V3
      module Store
        module Companies
          # The people with standing over one node, listed and managed by
          # members whose company role holds the members keys. Adding takes an
          # email and always sends an invitation, even to an existing customer:
          # a member typing an address cannot vouch that it is the person they
          # mean, so the invitee accepts with the emailed token. The response
          # is the same whether or not the email has an account.
          #
          # Nobody gives a role holding a key they lack, or changes or removes
          # a member whose role holds one; and the last member who can manage
          # members stays (docs/plans/6.2-company-member-roles.md).
          class MembersController < BaseController
            before_action -> { require_permission!('read_company_members') }, only: :index
            before_action -> { require_permission!(Spree::Company::MANAGE_MEMBERS_KEY) }, only: :create

            request_params 'AddCompanyMemberParams', action: :create do |body|
              body.attribute :customer_email, :string, required: true, example: 'colleague@acme.test'
              body.attribute :role_id, :string, example: 'crole_UkLWZg9DAJ',
                                                description: "One of the company's roles. Buyer when left out."
            end

            request_params 'UpdateCompanyMemberParams', action: :update do |body|
              body.attribute :role_id, :string, required: true, example: 'crole_UkLWZg9DAJ',
                                                description: "One of the company's roles."
            end

            # POST /api/v3/store/companies/:company_id/members
            def create
              role = params[:role_id].present? ? company_role : @parent.buyer_role
              raise Spree::Storefront::AccessDenied unless storefront_access_policy.grantable_role?(role, on: @parent)

              result = Spree.company_add_member_workflow.call(
                company: @parent,
                email: params.require(:customer_email),
                role: role,
                inviter: current_user,
                require_acceptance: true
              )

              if result.success?
                render json: Spree.api.company_invitation_serializer.new(result.value, params: serializer_params).to_h,
                       status: :created
              elsif result.error.value == :email_confirmation_required
                render_result_error(result, code: ERROR_CODES[:email_confirmation_required])
              else
                render_result_error(result)
              end
            end

            # PATCH /api/v3/store/companies/:company_id/members/:id
            def update
              role = company_role
              raise Spree::Storefront::AccessDenied unless storefront_access_policy.can_change_member?(@resource, to: role)

              render_result Spree.company_change_member_role_workflow.call(membership: @resource, role: role, actor: current_user)
            end

            # DELETE /api/v3/store/companies/:company_id/members/:id
            #
            # A member may always leave, unless they are the last who can
            # manage the company's members.
            def destroy
              raise Spree::Storefront::AccessDenied unless storefront_access_policy.can_remove_member?(@resource)

              result = Spree.company_remove_member_workflow.call(membership: @resource, actor: current_user)
              result.success? ? head(:no_content) : render_result_error(result)
            end

            protected

            def model_class
              Spree::CompanyMembership
            end

            def serializer_class
              Spree.api.company_membership_serializer
            end

            def scope
              @parent.memberships
            end

            def parent_association
              :memberships
            end

            def collection_includes
              [:customer, :role]
            end

            private

            # A role id from another company is not found here.
            def company_role
              @parent.roles.find_by_prefix_id!(params.require(:role_id))
            end
          end
        end
      end
    end
  end
end
