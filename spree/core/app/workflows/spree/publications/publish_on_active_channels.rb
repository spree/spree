module Spree
  module Publications
    # The create-workflow step that publishes a new category or collection on
    # every active channel of its store, unless its attributes carry a
    # `publications` set. The including workflow names the record
    # `publishable`. The events go out once the workflow's transaction commits.
    module PublishOnActiveChannels
      private

      def publish_on_active_channels
        return if publishable.publications_assigned?

        publishable.store.channels.active.publish_records(publishable.class, publishable.id)
      end
    end
  end
end
