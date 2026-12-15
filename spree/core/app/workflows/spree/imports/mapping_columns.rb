module Spree
  module Imports
    # Saves an import's mapping rows. A column moving from one field to
    # another is cleared first, so it is not refused as taken by a row saved
    # later in the same pass.
    module MappingColumns
      private

      # @param mappings [Array<Spree::ImportMapping>] rows with their new columns assigned
      def save_mapping_columns(mappings)
        moved = mappings.select { |mapping| mapping.persisted? && mapping.file_column_changed? }
        import.mappings.where(id: moved.map(&:id)).update_all(file_column: nil) if moved.any?
        mappings.each(&:save!)
      end
    end
  end
end
