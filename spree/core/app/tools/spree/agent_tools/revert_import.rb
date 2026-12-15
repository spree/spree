module Spree
  module AgentTools
    # Takes back what a completed import of orders created: the orders nobody
    # changed in Spree since, and the placeholder products they leave unused.
    #
    # Deletes records, so the merchant approves it first. The import runs on
    # in the background; get_import_status shows when it is done.
    class RevertImport < Spree::AgentTools::ImportTool
      tool_name 'revert_import'
      title 'Revert an import'
      description 'Revert a completed import of orders, gift cards or saved cards: delete the records it ' \
                  'created. A record changed in Spree since is kept and listed. Use it to undo a wrong ' \
                  'import before importing the corrected file. The merchant approves before anything is deleted.'
      # Gated per import in `call`, on the write scope of what it imported.
      permission nil
      mutating!

      param :id, description: 'Import id or number', required: true

      def call(id:)
        import = find_import(id)
        return { error: "No import found for #{id.inspect}" } if import.nil?

        required = "write_#{import.class.required_scope}"
        return { error: "You do not have permission to revert a #{import_kind(import)} import." } unless context.holds?(required)

        refusal = unauthorized(:update, import)
        return refusal if refusal
        return { error: 'Only a completed import of orders, gift cards or saved cards can be reverted.' } unless import.can_be_reverted?

        result = Spree.import_revert_workflow.call(import: import)
        return { error: result.error.to_s } if result.failure?

        { ok: true, id: import.prefixed_id, status: import.reload.status, kept: import.preferred_revert_kept.presence }.compact
      end

      def summary(arguments)
        "Revert import #{arguments[:id]}"
      end
    end
  end
end
