# frozen_string_literal: true

module Gitskiff
  module Gpg::Signatures
    class Tag < ::Gitskiff::Gpg::Signature
      delegate :id, :committer_email, to: :@object

      attr_reader :repo, :object

      def initialize(tag, repo)
        @object = tag
        @repo = repo

        repository = tag.repository
        @signature_data = GitObject::Tag.extract_signature_lazily(repository, tag.id)
      end

      def has_signature?
        # Tag GPG verification not yet implemented; @signature_data is extracted but not validated
        !!(signature_text && signed_text)
      end

      def signature
        return unless has_signature?

        return @signature if defined?(@signature)

        cached_signature = ::GpgSignatures::Tag.find_by(commit_sha: @object.id)
        return @signature = cached_signature if cached_signature.present?

        @signature = create_cached_signature
      end

      def attributes(gpg_key)
        super.merge(type: 'GpgSignatures::Tag')
      end
    end
  end
end
