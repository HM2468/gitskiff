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
#  index_gpg_signatures_on_commit_sha             (commit_sha) UNIQUE
#  index_gpg_signatures_on_gpg_key_id             (gpg_key_id)
#  index_gpg_signatures_on_gpg_key_primary_keyid  (gpg_key_primary_keyid)
#  index_gpg_signatures_on_gpg_key_subkey_id      (gpg_key_subkey_id)
#  index_gpg_signatures_on_repo_id                (repo_id)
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
