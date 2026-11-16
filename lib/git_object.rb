# frozen_string_literal: true

module GitObject
  # The ID of empty tree.
  # See http://stackoverflow.com/a/40884093/1856239 and
  # https://github.com/git/git/blob/3ad8b5bf26362ac67c9020bf8c30eee54a84f56d/cache.h#L1011-L1012
  EMPTY_TREE_ID = '4b825dc642cb6eb9a060e54bf8d69288fbee4904'
  BLANK_SHA = ('0' * 40).freeze
  COMMIT_ID = /\A[0-9a-f]{40}\z/.freeze
  TAG_REF_PREFIX = 'refs/tags/'
  BRANCH_REF_PREFIX = 'refs/heads/'
  PULL_REF_PREFIX = 'refs/pull/'
  DEFAULT_REF_NAME = 'refs/heads/master'
  DEFAULT_BRANCH_NAME = 'master'

  MODE_TREE            = '40000'
  MODE_BLOB            = '100644'
  MODE_BLOB_EXECUTABLE = '100755'
  MODE_LINK            = '120000'
  MODE_COMMIT          = '160000'

  CommandError = Class.new(BaseError)
  CommitError = Class.new(BaseError)
  OSError = Class.new(BaseError)
  UnknownRef = Class.new(BaseError)
  CommandTimedOut = Class.new(CommandError)
  InvalidRefFormatError = Class.new(BaseError)
  ReferencesLockedError = Class.new(BaseError)

  # Raised when a reference update is refused because an existing reference
  # occupies part of its path, e.g. `refs/foo` and `refs/foo/bar`.
  class ReferenceConflictError < BaseError
    attr_reader :existing_reference_name, :conflicting_reference_name

    def initialize(existing_reference_name:, conflicting_reference_name:)
      @existing_reference_name = existing_reference_name
      @conflicting_reference_name = conflicting_reference_name
      super("reference #{conflicting_reference_name} conflicts with existing reference #{existing_reference_name}")
    end
  end

  PRUNE_EXPIRE = [
    '10.minutes.ago',
    '30.minutes.ago',
    '1.hour.ago',
    '1.day.ago',
    '1.week.ago'
  ]

  class << self
    include Gitskiff::EncodingHelper

    def ref_name(ref)
      encode!(ref).sub(%r{\Arefs/(tags|heads|remotes)/}, '')
    end

    def gitskiff_committer
      {
        name: 'Gitskiff',
        email: 'noreply@gitskiff.com',
        time: Time.current
      }
    end

    def committer_hash(email:, name:)
      return if email.nil? || name.nil?
      {
        email:,
        name:,
        time: Time.current
      }
    end

    def branch_name(ref)
      ref = ref.to_s
      if self.branch_ref?(ref)
        self.ref_name(ref)
      else
        nil
      end
    end

    def tag_name(ref)
      ref = ref.to_s
      if self.tag_ref?(ref)
        self.ref_name(ref)
      else
        nil
      end
    end

    def tag_ref?(ref)
      ref.start_with?(TAG_REF_PREFIX)
    end

    def branch_ref?(ref)
      ref.start_with?(BRANCH_REF_PREFIX)
    end

    def blank_ref?(ref)
      ref == BLANK_SHA
    end

    def commit_id?(ref)
      COMMIT_ID.match?(ref)
    end

    def commit_id!(ref)
      raise ArgumentError, "invalid commit_id: #{ref}" unless COMMIT_ID.match?(ref)
    end

    def pull_ref?(ref)
      ref&.start_with?(PULL_REF_PREFIX)
    end

    def diff_line_code(file_path, new_line_position, old_line_position)
      "#{Digest::SHA1.hexdigest(file_path)}_#{old_line_position}_#{new_line_position}"
    end

    def shas_eql?(sha1, sha2)
      return true if sha1.nil? && sha2.nil?
      return false if sha1.nil? || sha2.nil?
      return false unless sha1.class == sha2.class

      # If either of the shas is below the minimum length, we cannot be sure
      # that they actually refer to the same commit because of hash collision.
      length = [ sha1.length, sha2.length ].min
      return false if length < GitObject::Commit::MIN_SHA_LENGTH

      sha1[0, length] == sha2[0, length]
    end
  end
end
