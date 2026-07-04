# frozen_string_literal: true

# == Schema Information
#
# Table name: gpg_signatures
#
#  id                    :integer          not null, primary key
#  commit_sha            :text
#  gpg_key_primary_keyid :text
#  gpg_key_user_email    :text
#  gpg_key_user_name     :text
#  type                  :string(30)       default("GpgSignatures::Commit"), not null
#  verification_status   :integer          default("unverified"), not null
#  created_at            :datetime
#  updated_at            :datetime
#  gpg_key_id            :integer
#  gpg_key_subkey_id     :integer
#  repo_id               :integer
#
# Indexes
#
#  idx_gpg_sig_key          (gpg_key_id)
#  idx_gpg_sig_primary_key  (gpg_key_primary_keyid)
#  idx_gpg_sig_repo         (repo_id)
#  idx_gpg_sig_subkey       (gpg_key_subkey_id)
#  uq_gpg_sig_commit        (commit_sha) UNIQUE
#

module GpgSignatures
  class Tag < ::GpgSignature
    def commit
      @tag ||= repo.repository.tags_by(oids: [ commit_sha ]).last
    end

    def gpg_commit
      return unless commit

      Gitskiff::Gpg::Signatures::Tag.new(commit, repo)
    end
  end
end
