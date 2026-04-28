# frozen_string_literal: true

module Gitskiff
  module Gpg
    class InvalidGpgSignatureUpdater
      def initialize(gpg_key)
        @gpg_key = gpg_key
      end

      def run
        GpgSignature
          .select([ :id, :commit_sha, :repo_id, :type ])
          .where('gpg_key_id IS NULL OR verification_status <> ?', GpgSignature.verification_status.find_value(:verified).value)
          .where(gpg_key_primary_keyid: @gpg_key.keyids)
          .find_each { |sig| sig.gpg_commit && sig.gpg_commit.update_signature!(sig) }
      end
    end
  end
end
