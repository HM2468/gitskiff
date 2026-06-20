# frozen_string_literal: true

# Blob is a Rails-specific wrapper around GitObject::Blob
class Blob < SimpleDelegator
  # Repo
  attr_reader :container

  delegate :repository, to: :container, allow_nil: true
  delegate :repo, to: :repository, allow_nil: true

  # Wrap a GitObject::Blob object, or return nil when given nil
  #
  # This method prevents the decorated object from evaluating to "truthy" when
  # given a nil value. For example:
  #
  #     blob = Blob.new(nil)
  #     puts "truthy" if blob # => "truthy"
  #
  #     blob = Blob.decorate(nil)
  #     puts "truthy" if blob # No output
  def self.decorate(blob, container = nil)
    return if blob.nil?

    new(blob, container)
  end

  def self.lazy(repository, commit_id, path, blob_size_limit: GitObject::Blob::MAX_DATA_DISPLAY_SIZE)
    BatchLoader.for([ commit_id, path ]).batch(key: repository) do |items, loader, args|
      args[:key].blobs_at(items, blob_size_limit:).each do |blob|
        loader.call([ blob.commit_id, blob.path ], blob) if blob
      end
    end
  end

  def initialize(blob, container = nil)
    @container = container

    super(blob)
  end

  def inspect
    "#<#{self.class.name} oid:#{id[0..8]} commit:#{commit_id[0..8]} path:#{path}>"
  end

  def load_all_data!
    GitalyClient.allow_n_plus_1_calls do
      super(repository) if container
    end
  end

  def lfs_pointer?
    return @lfs_pointer if defined?(@lfs_pointer)

    @lfs_pointer = super
  end

  def lfs_oid
    return @lfs_oid if defined?(@lfs_oid)
    return @lfs_oid = nil unless lfs_pointer?

    @lfs_oid = super
  end

  def lfs_stored?
    return false unless lfs_pointer?

    ::Teams::Admin::LfsService.new.exists?(repo.id, lfs_oid)
  rescue => e
    info = {
      klass: self.class.name,
      method: __method__,
      repo: repo.id,
      path_with_namespace: repo.path_with_namespace,
      error: e.message
    }
    Gitskiff::AppLogger.info info.to_json
    false
  end
end
