require 'rails/generators/active_record/migration/migration_generator'

module Spree
  # Rails' migration generator, with references following the Spree
  # conventions: no foreign key constraint, so a reference never points at an
  # unprefixed table (`size_guides` rather than `spree_size_guides`), and a
  # reference added to an existing table allows null unless written with `!`.
  #
  #   bin/rails g spree:migration AddSizeGuideToSpreeProducts size_guide:belongs_to
  class MigrationGenerator < ActiveRecord::Generators::MigrationGenerator
    source_root ActiveRecord::Generators::MigrationGenerator.source_root

    desc 'Creates a new migration, with references that follow the Spree conventions'

    module SpreeReference
      attr_accessor :added_to_existing_table

      def options_for_migration
        options = super
        options[:foreign_key] = false unless polymorphic?
        # The rows a table already has carry no value for a new column.
        options.delete(:null) if added_to_existing_table && attr_options[:null] != false
        options
      end
    end

    def initialize(*)
      super
      added = file_name.match?(/\Aadd_.*_to_/)
      attributes.select(&:reference?).each do |attribute|
        attribute.extend(SpreeReference)
        attribute.added_to_existing_table = added
      end
    end
  end
end
