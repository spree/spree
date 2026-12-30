class CreateSpreeCustomFieldChoicesAndTranslations < ActiveRecord::Migration[8.1]
  def change
    create_table :spree_custom_field_choices do |t|
      t.references :custom_field_definition, null: false, index: false
      t.string :value, null: false
      t.string :label
      t.integer :position, null: false, default: 0

      t.timestamps null: false
    end
    add_index :spree_custom_field_choices, [:custom_field_definition_id, :position],
              name: 'index_custom_field_choices_on_definition_and_position'

    create_table :spree_custom_field_choice_translations do |t|
      t.string :label
      t.string :locale, null: false
      t.references :spree_custom_field_choice, null: false, index: false

      t.timestamps null: false
    end
    add_index :spree_custom_field_choice_translations, :locale,
              name: 'index_custom_field_choice_translations_on_locale'
    add_index :spree_custom_field_choice_translations, [:spree_custom_field_choice_id, :locale],
              unique: true, name: 'index_custom_field_choice_translations_on_choice_and_locale'

    create_table :spree_custom_field_definition_translations do |t|
      t.string :label
      t.string :locale, null: false
      t.references :spree_custom_field_definition, null: false, index: false

      t.timestamps null: false
    end
    add_index :spree_custom_field_definition_translations, :locale,
              name: 'index_custom_field_definition_translations_on_locale'
    add_index :spree_custom_field_definition_translations, [:spree_custom_field_definition_id, :locale],
              unique: true, name: 'index_custom_field_definition_translations_on_def_and_locale'

    create_table :spree_custom_field_translations do |t|
      t.text :value
      t.string :locale, null: false
      t.references :spree_custom_field, null: false, index: false

      t.timestamps null: false
    end
    add_index :spree_custom_field_translations, :locale,
              name: 'index_custom_field_translations_on_locale'
    add_index :spree_custom_field_translations, [:spree_custom_field_id, :locale],
              unique: true, name: 'index_custom_field_translations_on_custom_field_and_locale'
  end
end
