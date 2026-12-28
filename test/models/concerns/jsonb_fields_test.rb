# frozen_string_literal: true

require_relative '../../test_helpers/cicd_model_helper'

class JsonbFieldsTest < Minitest::Test
  # A small ActiveModel store exercises callbacks without creating database tables.
  class Store
    include ActiveModel::Model
    include ActiveModel::Serialization
    include ActiveModel::Validations::Callbacks
    extend ActiveModel::Callbacks
    define_model_callbacks :save
    class_attribute :filter_attributes, default: []
    attr_accessor :config, :detail, :provider_data

    include JsonbFields
    jsonb_fields :config, Cicd::Schema::CONFIG
    jsonb_fields :detail, Checks::Schema::RUN_DETAIL
    jsonb_fields :provider_data, Cicd::Schema::PAYLOAD, accessors: false, redact: true

    def initialize(**attributes)
      @config, @detail, @provider_data, @stored = {}, {}, {}, {}
      super(attributes)
    end

    def [](column) = public_send(column)
    def []=(column, value)
      public_send("#{column}=", value)
    end
    def attribute_in_database(column) = @stored[column.to_s]
    def attributes = { 'config' => config, 'detail' => detail, 'provider_data' => provider_data }

    def save!
      raise 'Invalid test record' unless valid?

      run_callbacks(:save) { @stored = attributes.deep_dup }
    end
  end

  def test_accessors_round_trip_typed_values_and_validate_direct_json_assignment
    store = Store.new
    store.dispatch = { 'status' => '17' }
    store.started_at = Time.utc(2026, 10, 23)
    assert store.valid?
    assert_equal 17, store.dispatch['status']
    assert_equal Time.utc(2026, 10, 23), store.started_at
    store.detail = { 'dispatch' => { 'status' => 'invalid' }, 'typo' => true }
    refute store.valid?
    assert_includes store.errors.details[:detail].map { |error| error[:field] }, 'typo'
  end

  def test_secrets_are_encrypted_masked_and_keep_ciphertext_when_unchanged
    key = ActiveRecord::Encryption::Key.new(SecureRandom.random_bytes(32))
    provider = ActiveRecord::Encryption::KeyProvider.new(key)
    ActiveRecord::Encryption.with_encryption_context(key_provider: provider) do
      store = Store.new(config: { 'signing_secret' => 'test-only-secret' })
      assert_equal '[FILTERED]', store.signing_secret
      refute_includes store.serializable_hash.to_json, 'test-only-secret'
      store.save!
      cipher = store.config['signing_secret']
      refute_equal 'test-only-secret', cipher
      assert_equal 'test-only-secret', store.secret_value(:config, :signing_secret)
      store.signing_secret = 'test-only-secret'
      store.save!
      assert_equal cipher, store.config['signing_secret']
      store.signing_secret = '[FILTERED]'
      store.save!
      assert_equal cipher, store.config['signing_secret']
      store.signing_secret = 'changed-test-secret'
      store.save!
      refute_equal cipher, store.config['signing_secret']
      store.signing_secret = ''
      store.save!
      refute store.config.key?('signing_secret')
    end
  end

  def test_sensitive_payloads_are_scrubbed_before_validation_and_serialization
    store = Store.new(provider_data: { 'authorization' => 'private', 'provider_status' => 'SUCCESS' })
    refute_includes store.serializable_hash.to_json, 'private'
    assert store.valid?
    assert_equal '[FILTERED]', store.provider_data['authorization']
    assert_equal 'SUCCESS', store.provider_data['provider_status']
  end
end
