module Spree
  # A kind of tax number a form can offer, with its name in the current locale.
  class TaxIdentifierKind
    include ActiveModel::Model
    include ActiveModel::Attributes

    attribute :kind, :string

    # @return [String] the kind itself, made readable, when nothing translates it
    def name
      I18n.t("spree.tax_identifier_kinds.#{kind}", default: kind.to_s.humanize)
    end
  end
end
