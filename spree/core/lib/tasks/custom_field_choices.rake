namespace :spree do
  namespace :custom_fields do
    desc <<~DESC
      Moves the choices of choice custom fields out of the definition's
      `validations` into rows of their own (6.1), so each choice's label can
      be translated. Only databases built from a 6.1 development version
      hold such choices; Spree 6.0 has no choice fields.
      Idempotent: a definition whose rules no longer list choices is skipped.
    DESC
    task move_choices_to_records: :environment do
      moved = Spree::CustomFieldDefinition.move_choices_to_records
      puts "  Moved the choices of #{moved} custom field definition(s)"
    end
  end
end
