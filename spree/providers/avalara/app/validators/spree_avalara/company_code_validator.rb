module SpreeAvalara
  # Refuses a business entity's Avalara company code that the store's account
  # does not hold, as connecting the integration refuses its own. A mistyped
  # code would otherwise surface at the first checkout of that company's
  # markets, as a refusal the shopper can do nothing about.
  #
  # Only a definite "no such company" refuses. With nothing connected there is
  # no account to ask, and an Avalara that cannot be reached must not stop a
  # merchant saving their settings: the code is then sent as typed.
  class CompanyCodeValidator < ActiveModel::Validator
    # @param reference [Spree::ExternalReference]
    # @return [void]
    def validate(reference)
      return unless reference.system == SpreeAvalara::PROVIDER_ID
      return unless reference.resource_type == Spree::BusinessEntity.polymorphic_name
      return if reference.external_id.blank? || !reference.external_id_changed?
      # Already refused, as a code another entity holds is: nothing to ask Avalara.
      return if reference.errors.any?

      integration = Integration.active_for(reference.store)
      return if integration.nil? || integration.client.company_exists?(reference.external_id)

      reference.errors.add(
        :base, I18n.t('spree.integrations.avalara.errors.company_not_found', company_code: reference.external_id)
      )
    rescue SpreeAvalara::RequestError => e
      Rails.error.report(e, handled: true, context: { store_id: reference.store_id }, source: 'spree_avalara')
    end
  end
end
