module Spree
  module AgentTools
    # Exports records to a CSV the merchant can download.
    #
    # Mutating not because it changes the store — it does not — but because
    # it produces a file of store data and emails a link to it. That leaves
    # the building, so a merchant decides, not the model. Additive, since
    # nothing in the store is overwritten.
    class CreateExport < Spree::AgentTool
      tool_name 'create_export'
      title 'Export records'
      description 'Export records to a CSV file. Say which kind of records and, ' \
                  'optionally, the same filters search_resources accepts. The merchant ' \
                  'approves before the file is generated.'
      # Exports are gated on the READ scope of what is being exported — the
      # Admin API treats an export as a read, because that is what it is. That
      # is a per-resource question, so it is answered in `call` rather than
      # here: a class-level key would hide the tool from a caller who may
      # export orders but not products.

      # Exports whose rows carry a bearer instrument — a code that spends
      # money for whoever reads it. Refused outright rather than stripped,
      # because an export of gift cards without their codes answers nothing
      # the merchant asked for. `Spree::Mcp::Exports` reads this list too, so
      # a file made before this existed stays unreadable.
      BEARER_EXPORTS = %w[gift_cards coupon_codes].freeze

      permission nil
      mutating!
      additive!

      param :resource, description: 'What to export: products, orders, customers',
                       required: true
      param :filters, type: :object,
                      description: 'Optional Ransack filters, e.g. {"status_eq": "active"}'

      def call(resource:, filters: nil)
        export_class = export_class_for(resource)
        return unknown_resource(resource) if export_class.nil?

        required = "read_#{export_class.required_scope}"
        unless context.holds?(required)
          return { error: "You do not have permission to export #{resource.to_s.tr('_', ' ')}." }
        end

        # Refused here rather than at read, so the merchant is not left with a
        # generated file of live codes waiting to be collected.
        if Spree::AgentTools::CreateExport::BEARER_EXPORTS.include?(resource.to_s)
          return { error: "#{resource.to_s.tr('_', ' ').capitalize} carry codes that spend money for " \
                          'whoever reads them, so they cannot be exported here. Download them from ' \
                          'the dashboard instead.' }
        end

        # Created through the Admin API, so what it checks of an export is
        # checked for an agent too: the records a filter reaches, the members
        # a report reads. The export belongs to the asking admin; a key has no
        # user, and its scopes are the whole filter.
        path = ResourceMap.find('exports')&.api_path(:index)
        return { error: 'Exports are not available here.' } if path.blank?

        response = ApiDispatch.new(context).call(
          method: :post, path: path,
          body: { type: export_class.api_type, search_params: filters.presence }.compact
        )
        return { error: response.error_message } unless response.success?

        id = response.data['id']

        {
          ok: true,
          id: id,
          resource: resource.to_s,
          # Generation is a background job, so there is no file yet. Naming
          # the tool that finishes the job keeps the model from sending the
          # merchant to the dashboard for something it can fetch itself.
          # Naming the MCP resource matters: a client that can read one will
          # otherwise never learn the file is there, and the model reports a
          # download path to a merchant instead of reading the rows itself.
          resource_uri: "spree+export://#{id}",
          message: 'The export is being prepared. Once it is ready you can read its contents ' \
                   "from the MCP resource spree+export://#{id}, or call " \
                   "get_resource (resource: \"exports\", id: \"#{id}\") for its " \
                   'status and a download_url to hand the merchant.'
        }
      end

      def summary(arguments)
        label = arguments[:resource].to_s.tr('_', ' ')
        return "Export all #{label}" if arguments[:filters].blank?

        filters = arguments[:filters].keys.map { |key| key.to_s.tr('_', ' ') }.join(', ')
        "Export #{label} filtered by #{filters}"
      end

      private

      # Only the export kinds Spree actually ships, resolved by name rather
      # than constantized from model input.
      def export_class_for(resource)
        key = resource.to_s.downcase
        Spree::Export.descendants.find do |klass|
          klass.name.demodulize.underscore == key
        end
      end

      def unknown_resource(resource)
        {
          error: "Cannot export #{resource.inspect}",
          available: Spree::Export.descendants.map { |k| k.name.demodulize.underscore }.sort
        }
      end
    end
  end
end
