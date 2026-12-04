module Spree
  module MaintenanceTasks
    module Upgrade
      # Before 6.1 Spree kept two things of its own in custom fields, creating
      # the definitions behind the merchant's back: a payment's gateway errors
      # (`gateway.processing_errors`) and the address a media file was
      # imported from (`external.url`). They now live in the payment's
      # metadata and in the media's `external_url` column. This moves every
      # stored value there and deletes the two definitions, which would
      # otherwise stay in the merchant's list of custom fields.
      #
      # Walks the stored values, so a run that stops is started again and
      # carries on with what is left.
      class MoveCoreDataOutOfCustomFields < Spree::MaintenanceTask
        supports_dry_run
        collection_batch_size 1_000

        SOURCES = {
          'Spree::Payment' => Spree::Payment::LEGACY_GATEWAY_PROCESSING_ERRORS_CUSTOM_FIELD_KEY,
          'Spree::Media' => Spree::Media::EXTERNAL_URL_CUSTOM_FIELD_KEY
        }.freeze

        def collection
          Spree::CustomField.unscoped.where(custom_field_definition_id: definitions.select(:id)).order(:id)
        end

        # A value whose record is gone is deleted with the rest.
        def process(custom_field)
          custom_field.transaction do
            tally(custom_field.resource_type == 'Spree::Payment' ? move_gateway_errors(custom_field) : move_external_url(custom_field))
            Spree::CustomField.unscoped.where(id: custom_field.id).delete_all_with_translations unless dry_run?
          end
        end

        # A definition that gained a value while the step ran is kept for the
        # next run.
        def after_complete
          return if dry_run?

          definitions.find_each do |definition|
            next if Spree::CustomField.unscoped.exists?(custom_field_definition_id: definition.id)

            definition.destroy
            tally(:definitions_deleted)
          end
        end

        private

        def definitions
          SOURCES.map do |resource_type, full_key|
            namespace, key = full_key.split('.', 2)
            Spree::CustomFieldDefinition.unscoped.where(resource_type: resource_type, namespace: namespace, key: key)
          end.reduce(:or)
        end

        # Errors recorded since the update come after the ones moved here.
        def move_gateway_errors(custom_field)
          payment = Spree::Payment.unscoped.lock.find_by(id: custom_field.resource_id)
          return outcome(:without_a_record) if payment.nil?

          key = Spree::Payment::GATEWAY_PROCESSING_ERRORS_METADATA_KEY
          errors = stored_errors(custom_field) + Array.wrap(payment.metadata[key])
          payment.update_columns(metadata: payment.metadata.merge(key => errors)) if errors.any? && !dry_run?
          outcome(:gateway_errors_moved)
        end

        # A value that is not the list of `{ message: }` Spree wrote is kept
        # as the message itself, never dropped.
        def stored_errors(custom_field)
          stored = custom_field.read_attribute(:value)
          parsed = begin
            stored.is_a?(String) ? JSON.parse(stored) : stored
          rescue JSON::ParserError
            stored
          end

          Array.wrap(parsed).compact_blank.map { |error| error.is_a?(Hash) ? error : { 'message' => error.to_s } }
        end

        # An address the file was given since the update wins over the old one.
        def move_external_url(custom_field)
          media = Spree::Media.unscoped.where(id: custom_field.resource_id)
          url = custom_field.read_attribute(:value).to_s.strip
          moved = url.present? && !dry_run? && media.where(external_url: [nil, '']).update_all(external_url: url).positive?

          moved || media.exists? ? outcome(:external_urls_moved) : outcome(:without_a_record)
        end

        # A dry run reports the same outcomes, as what would happen.
        def outcome(name)
          dry_run? ? :"would_be_#{name}" : name
        end
      end
    end
  end
end
