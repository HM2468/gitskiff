# frozen_string_literal: true

module Gitskiff
  module Gpg::Signatures
    class Commit < ::Gitskiff::Gpg::Signature
      delegate :id, to: :@object

      def initialize(commit)
        @object = commit

        repository = commit.repo.repository.raw_repository
        @signature_data = Gitskiff::Git::Commit.extract_signature_lazily(repository, commit.id)
      end

      def signature
        return unless has_signature?

        return @signature if defined?(@signature)

        cached_signature = ::GpgSignatures::Commit.find_by(commit_sha: @object.sha)
        return @signature = cached_signature if cached_signature.present?

        @signature = create_cached_signature
      end


      def attributes(gpg_key)
        super.merge(type: 'GpgSignatures::Commit')
      end
    end
  end
end
