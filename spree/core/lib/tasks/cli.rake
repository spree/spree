namespace :spree do
  namespace :cli do
    desc 'Ensure a default publishable API key exists and print its token'
    task ensure_api_key: :environment do
      store = Spree::Store.default
      key = store.api_keys.active.publishable.first ||
            store.api_keys.create!(name: 'Default', key_type: 'publishable', skip_admin_notification: true)
      print key.plaintext_token
    end

    desc 'Create an API key (REPLACE=true revokes active keys of the same name first, ' \
         'SKIP_ADMIN_NOTIFICATION=true sends no email to store admins)'
    task create_api_key: :environment do
      name = ENV.fetch('NAME')
      key_type = ENV.fetch('KEY_TYPE')
      scopes = ENV.fetch('SCOPES', '').split(',').map(&:strip).reject(&:empty?)
      store = Spree::Store.default
      # Names are unique among a store's active keys, so a key the CLI mints
      # under a fixed name on every run supersedes the previous one. Both
      # steps in one transaction: a failed create must not leave the operator
      # with the old key revoked and no replacement.
      key = Spree::ApiKey.transaction do
        store.api_keys.active.where(name: name).find_each(&:revoke!) if ENV['REPLACE'] == 'true'
        store.api_keys.create!(name: name, key_type: key_type, scopes: scopes,
                               skip_admin_notification: ENV['SKIP_ADMIN_NOTIFICATION'] == 'true')
      end
      print key.plaintext_token
    end

    desc 'List API keys (pipe-delimited)'
    task list_api_keys: :environment do
      Spree::Store.default.api_keys.order(created_at: :desc).each do |k|
        status = k.revoked_at ? 'revoked' : 'active'
        token = k.secret? ? k.token_prefix : k.token
        # A line break in a name would split the row in two.
        name = k.name.gsub(/[\r\n]+/, ' ')
        puts [k.prefixed_id, name, k.key_type, token, k.created_at.strftime('%Y-%m-%d %H:%M'), status].join('|')
      end
    end

    desc 'Revoke an API key by prefixed ID'
    task revoke_api_key: :environment do
      id = ENV.fetch('ID')
      key = Spree::Store.default.api_keys.find_by_prefix_id!(id)
      key.revoke!
      print key.name
    end

    desc 'Create an admin user'
    task create_admin: :environment do
      email = ENV.fetch('EMAIL')
      password = ENV.fetch('PASSWORD')

      # Creates the role row if the database predates it, so this works on a
      # freshly migrated app that has not been seeded.
      admin_role = Spree::Role.default_admin_role

      # Never silently ignore the supplied password: an operator rerunning
      # this to "reset" a password would otherwise get a success exit while
      # nothing changed.
      if Spree.admin_user_class.exists?(email: email)
        abort "An admin with email #{email} already exists — password NOT changed. Use a password reset to change it."
      end

      admin = Spree.admin_user_class.create!(
        email: email,
        password: password,
        password_confirmation: password
      )
      admin.add_role(admin_role.name, Spree::Store.default)
      print admin.email
    end
  end
end
