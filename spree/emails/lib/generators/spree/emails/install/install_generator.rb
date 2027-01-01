require 'rails/generators'
require 'spree/core'

module Spree
  module Emails
    module Generators
      # Kept as a no-op so `rake test_app` and any existing `rails g spree:emails:install`
      # invocations keep working.
      class InstallGenerator < Rails::Generators::Base
        desc 'No-op. spree_emails needs no installation.'

        def notify_nothing_to_install
          say 'spree_emails needs no installation.'
        end
      end
    end
  end
end
