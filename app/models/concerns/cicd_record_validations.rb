# frozen_string_literal: true

module CicdRecordValidations
  extend ActiveSupport::Concern

  SOURCE_PATTERN = /\A(?:cicd_integration|reporter):[1-9][0-9]*\z/
  SHA_PATTERN = /\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z/

  class_methods do
    def team_cicd_repository
      validate do
        next unless new_record?

        repository = respond_to?(:repo) ? repo : run&.repo
        errors.add(:base, I18n.t('cicd.errors.unconfigured')) unless Cicd::RepositoryAccess.enabled?(repository)
      end
    end

    def same_owner(association, attribute, owner_attribute: attribute)
      validate do
        record = public_send(association)
        next unless record
        actual, expected = record.public_send(attribute), public_send(owner_attribute)
        same = actual == expected
        if actual.nil? && expected.nil? && attribute.to_s.end_with?('_id') && owner_attribute.to_s.end_with?('_id')
          same = record.public_send(attribute.to_s.delete_suffix('_id')) == public_send(owner_attribute.to_s.delete_suffix('_id'))
        end
        errors.add(association, :invalid) unless same
      end
    end

    def valid_expiry
      validate do
        origin = created_at || Time.current
        errors.add(:expires_at, :invalid) if expires_at && expires_at <= origin
        errors.add(:revoked_at, :invalid) if revoked_at && revoked_at < origin
      end
    end

    def source_identity
      validates :source_key, presence: true, length: { maximum: 128 }, format: { with: SOURCE_PATTERN }
      validate do
        errors.add(:source_key, :invalid) unless valid_source_identity?
        errors.add(:external_id, :blank) if external_id.blank? && idempotency_key.blank?
        errors.add(:external_id, :too_long, count: 1536) if external_id && external_id.bytesize > 1536
      end
      validates :external_id, length: { maximum: 512 }, allow_nil: true
      validates :idempotency_key, length: { maximum: 128 }, allow_nil: true
      validates :external_id, :idempotency_key, format: { with: /\S/ }, allow_nil: true
    end

    def acyclic_parent(association)
      validate do
        current = public_send(association)
        seen = Set.new
        while current
          identity = current.persisted? ? [ current.class.name, current.id ] : current.object_id
          if current.equal?(self) || (persisted? && current.class == self.class && current.id == id) || !seen.add?(identity)
            errors.add(association, :invalid)
            break
          end
          current = current.public_send(association)
        end
      end
    end
  end

  private

  def valid_source_identity?
    if integration_id
      source_key == "cicd_integration:#{integration_id}"
    else
      source_key.to_s.match?(/\Areporter:[1-9][0-9]*\z/)
    end
  end
end
