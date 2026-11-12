# encoding: utf-8

class KeyValidator < ActiveModel::Validator
  def validate(record)
    if record.sha256_fingerprint.blank?
      # Attach to :key so the profile form (which renders per-field errors for
      # title/key only) actually shows it; :sha256_fingerprint has no input.
      record.errors.add(:key, :generate_fail)
    else
      validate_unique_key(record)
    end
  end

  private

  def validate_unique_key(record)
    key = Key.find_by_sha256_fingerprint(record.sha256_fingerprint)
    return if key.blank? || key.id == record.id

    if key.is_a? DeployKey
      message = [ :use_with_repo, repo: key.first_repo.name_with_namespace ] if record.user.manage_deploy_key?(key) && key.first_repo
    elsif record.user_id == key.user_id
      message = [ :use_by_self ]
    end
    message ||= [ :use_by_others ]

    record.errors.add(:key, *message)
  end
end
