# frozen_string_literal: true

# GitObject::Commit is a wrapper around Gitaly::GitCommit
module GitObject
  class Commit
    include Gitskiff::EncodingHelper
    extend GitObject::WrapsGitalyErrors
    include Gitskiff::Utils::StrongMemoize

    attr_accessor :raw_commit, :head

    MAX_COMMIT_MESSAGE_DISPLAY_SIZE = 1.megabytes
    MIN_SHA_LENGTH = 7
    SERIALIZE_KEYS = [
      :id, :message, :parent_ids,
      :authored_date, :author_name, :author_email,
      :committed_date, :committer_name, :committer_email
    ].freeze

    attr_accessor(*SERIALIZE_KEYS)

    def ==(other)
      return false unless other.is_a?(GitObject::Commit)

      id && id == other.id
    end

    class << self
      # Get commits collection
      #
      # Ex.
      #   Commit.where(
      #     repo: repo,
      #     ref: 'master',
      #     path: 'app/models',
      #     limit: 10,
      #     offset: 5,
      #   )
      #
      def where(options)
        repo = options.delete(:repo)
        raise 'GitObject::Repository is required' unless repo.respond_to?(:log)

        repo.log(options)
      end

      # Get single commit
      #
      # Ex.
      #   Commit.find(repo, '29eda46b')
      #
      #   Commit.find(repo, 'master')
      #
      def find(repo, commit_id = 'HEAD')
        # Already a commit?
        return commit_id if commit_id.is_a?(GitObject::Commit)

        # This saves us an RPC round trip.
        return unless valid?(commit_id)

        commit = find_commit(repo, commit_id)

        decorate(repo, commit) if commit
      rescue GitObject::CommandError, GitObject::Repository::NoRepository, ArgumentError
        nil
      end

      def find_commit(repo, commit_id)
        wrapped_gitaly_errors do
          repo.gitaly_commit_client.find_commit(commit_id)
        end
      end

      # Get last commit for HEAD
      #
      # Ex.
      #   Commit.last(repo)
      #
      def last(repo)
        find(repo)
      end

      # Get last commit for specified path and ref
      #
      # Ex.
      #   Commit.last_for_path(repo, '29eda46b', 'app/models')
      #
      #   Commit.last_for_path(repo, 'master', 'Gemfile')
      #
      def last_for_path(repo, ref, path = nil, literal_pathspec: false)
        # rubocop: disable Rails/FindBy
        # This is not where..first from ActiveRecord
        where(
          repo:,
          ref:,
          path:,
          limit: 1,
          literal_pathspec:
        ).first
        # rubocop: enable Rails/FindBy
      end

      # Get commits between two revspecs
      # See also #repository.commits_between
      #
      # Ex.
      #   Commit.between(repo, '29eda46b', 'master') # all commits, ordered oldest to newest
      #   Commit.between(repo, '29eda46b', 'master', pagination_params: { page_token: commit_oid, limit: 100 })
      #
      def between(repo, base, head, pagination_params = {})
        # In either of these cases, we are guaranteed to return no commits, so
        # shortcut the RPC call
        return [] if GitObject.blank_ref?(base) || GitObject.blank_ref?(head)

        wrapped_gitaly_errors do
          revisions = [ head, "^#{base}" ] # base..head
          repo.gitaly_commit_client.list_commits(revisions, pagination_params:)
        end
      end

      # Returns commits collection
      #
      # Ex.
      #   Commit.find_all(
      #     repo,
      #     ref: 'master',
      #     max_count: 10,
      #     skip: 5,
      #     order: :date
      #   )
      #
      #   +options+ is a Hash of optional arguments to git
      #     :ref is the ref from which to begin (SHA1 or name)
      #     :max_count is the maximum number of commits to fetch
      #     :skip is the number of commits to skip
      #     :order is the commits order and allowed value is :none (default), :date,
      #        :topo, or any combination of them (in an array). Commit ordering types
      #        are documented here: https://git-scm.com/docs/git-log#_commit_ordering
      def find_all(repo, options = {})
        wrapped_gitaly_errors do
          GitalyClient::CommitService.new(repo).find_all_commits(options)
        end
      end

      def decorate(repository, commit, ref = nil)
        GitObject::Commit.new(repository, commit, ref)
      end

      def shas_with_signatures(repository, shas)
        GitalyClient::CommitService.new(repository).filter_shas_with_signatures(shas)
      end

      # Only to be used when the object ids will not necessarily have a
      # relation to each other. The last 10 commits for a branch for example,
      # should go through .where
      def batch_by_oid(repo, oids)
        wrapped_gitaly_errors do
          repo.gitaly_commit_client.list_commits_by_oid(oids)
        end
      end

      def extract_signature_lazily(repository, commit_id)
        BatchLoader.for(commit_id).batch(key: repository) do |commit_ids, loader, args|
          batch_signature_extraction(args[:key], commit_ids).each do |commit_id, signature_data|
            loader.call(commit_id, signature_data)
          end
        end
      end

      def batch_signature_extraction(repository, commit_ids)
        repository.gitaly_commit_client.get_commit_signatures(commit_ids)
      end

      def get_message(repository, commit_id)
        BatchLoader.for(commit_id).batch(key: repository) do |commit_ids, loader, args|
          get_messages(args[:key], commit_ids).each do |commit_id, message|
            loader.call(commit_id, message)
          end
        end
      end

      def get_messages(repository, commit_ids)
        repository.gitaly_commit_client.get_commit_messages(commit_ids)
      end
    end

    def initialize(repository, raw_commit, head = nil, lazy_load_parents: false)
      raise 'Nil as raw commit passed' unless raw_commit

      @repository = repository
      @head = head
      @lazy_load_parents = lazy_load_parents

      init_commit(raw_commit)
    end

    def init_commit(raw_commit)
      case raw_commit
      when Hash
        init_from_hash(raw_commit)
      when Gitaly::GitCommit
        init_from_gitaly(raw_commit)
      else
        raise "Invalid raw commit type: #{raw_commit.class}"
      end
    end

    def sha
      id
    end

    alias_method :oid, :id

    def short_id(length = 7)
      id.to_s[0, length]
    end

    def created_at
      committed_date
    end

    # Was this commit committed by a different person than the original author?
    def different_committer?
      author_name != committer_name || author_email != committer_email
    end

    def parent_ids
      return @parent_ids unless @lazy_load_parents

      @parent_ids ||= @repository.commit(id).parent_ids
    end

    def parent_id
      parent_ids.first
    end

    def committed_date
      strong_memoize(:committed_date) do
        init_date_from_gitaly(raw_commit.committer) if raw_commit
      end
    end

    def authored_date
      strong_memoize(:authored_date) do
        init_date_from_gitaly(raw_commit.author) if raw_commit
      end
    end

    # Returns a diff object for the changes from this commit's first parent.
    # If there is no parent, then the diff is between this commit and an
    # empty repo. See Repository#diff for keys allowed in the +options+
    # hash.
    def diff_from_parent(options = {})
      @repository.gitaly_commit_client.diff_from_parent(self, options)
    end

    def deltas
      @deltas ||= begin
        deltas = @repository.gitaly_commit_client.commit_deltas(self)
        deltas.map { |delta| GitObject::Diff.new(delta) }
      end
    end

    def to_diff
      @repository.diff_text(parent_id || GitObject::EMPTY_TREE_ID, id)
    end

    def to_patch(encode_email_headers = true)
      @repository.format_patch(parent_id || GitObject::EMPTY_TREE_ID, id, encode_email_headers)
    end

    def has_zero_stats?
      stats.total.zero?
    rescue
      true
    end

    def no_commit_message
      'No commit message'
    end

    def to_hash
      serialize_keys.map.with_object({}) do |key, hash|
        hash[key] = send(key) # rubocop:disable GitskiffSecurity/PublicSend
      end
    end

    def date
      committed_date
    end

    def diffs(options = {})
      GitObject::DiffCollection.new(diff_from_parent(options), options)
    end

    def parents
      parent_ids.map { |oid| self.class.find(@repository, oid) }.compact
    end

    def stats
      stats_lazy&.itself || GitObject::CommitStats.new(id:, additions: 0, deletions: 0)
    end

    def stats_lazy
      GitObject::CommitStats.lazy(@repository, self)
    end

    # Get ref names collection
    #
    # Ex.
    #   commit.ref_names(repo)
    #
    def ref_names(repo)
      refs(repo).map do |ref|
        ref.sub(%r{^refs/(heads|remotes|tags)/}, '')
      end
    end

    def message
      encode! @message&.itself
    end

    alias safe_message message

    def author_name
      encode! @author_name
    end

    def author_email
      encode! @author_email
    end

    def committer_name
      encode! @committer_name
    end

    def committer_email
      encode! @committer_email
    end

    alias safe_author_name author_name
    alias safe_author_email author_email
    alias safe_committer_name committer_name
    alias safe_committer_email committer_email

    def merge_commit?
      parent_ids.size > 1
    end

    def gitaly_commit?
      raw_commit.is_a?(Gitaly::GitCommit)
    end

    def tree_id
      raw_commit.tree_id if gitaly_commit?
    end

    def tree_entry(path)
      return unless path.present?

      commit_tree_entry(path)
    end

    def commit_tree_entry(path)
      # We're only interested in metadata, so limit actual data to 1 byte
      # since Gitaly doesn't support "send no data" option.
      entry = @repository.gitaly_commit_client.tree_entry(id, path, 1)
      return unless entry

      entry = entry.to_h
      entry.delete(:data)
      entry[:name] = File.basename(path)
      entry[:type] = entry[:type].downcase

      entry
    end

    def to_gitaly_commit
      return raw_commit if gitaly_commit?

      message_split = raw_commit.message.split("\n", 2)
      Gitaly::GitCommit.new(
        id: raw_commit.oid,
        subject: message_split[0] ? message_split[0].chomp.b : '',
        body: raw_commit.message.b,
        parent_ids: raw_commit.parent_ids,
        author: gitaly_commit_author_from_raw(raw_commit.author),
        committer: gitaly_commit_author_from_raw(raw_commit.committer)
      )
    end

    private

    def init_from_hash(hash)
      raw_commit = hash.symbolize_keys

      serialize_keys.each do |key|
        send("#{key}=", raw_commit[key]) # rubocop:disable GitskiffSecurity/PublicSend
      end
    end

    def init_from_gitaly(commit)
      @raw_commit = commit
      @id = commit.id
      @message = message_from_gitaly_body
      @author_name = commit.author.name.dup
      @author_email = commit.author.email.dup

      @committer_name = commit.committer.name.dup
      @committer_email = commit.committer.email.dup
      @parent_ids = Array(commit.parent_ids)
    end

    # Gitaly provides a UNIX timestamp in author.date.seconds, and a timezone
    # offset in author.timezone. If the latter isn't present, assume UTC.
    def init_date_from_gitaly(author)
      time = if author.timezone.present?
        Time.strptime("#{author.date.seconds} #{author.timezone}", '%s %z')
             else
        Time.strptime("#{author.date.seconds} +0300", '%s %z')
             end
      utc_time_stamp = time.to_datetime.to_i
      Time.at(utc_time_stamp).in_time_zone(ActiveSupport::TimeZone['Europe/Moscow'])
    end

    def serialize_keys
      SERIALIZE_KEYS
    end

    def gitaly_commit_author_from_raw(author_or_committer)
      Gitaly::CommitAuthor.new(
        name: author_or_committer[:name].b,
        email: author_or_committer[:email].b,
        date: Google::Protobuf::Timestamp.new(seconds: author_or_committer[:time].to_i)
      )
    end

    # Get a collection of GitObject::Ref objects for this commit.
    #
    # Ex.
    #   commit.ref(repo)
    #
    def refs(repo)
      repo.refs_hash[id]
    end

    def message_from_gitaly_body
      return @raw_commit.subject.dup if @raw_commit.body_size.zero?
      return @raw_commit.body.dup if full_body_fetched_from_gitaly?

      if @raw_commit.body_size > MAX_COMMIT_MESSAGE_DISPLAY_SIZE
        "#{@raw_commit.subject}\n\n--commit message is too big".strip
      else
        fetch_body_from_gitaly
      end
    end

    def full_body_fetched_from_gitaly?
      @raw_commit.body.bytesize == @raw_commit.body_size
    end

    def fetch_body_from_gitaly
      self.class.get_message(@repository, id)
    end

    def self.valid?(commit_id)
      commit_id.is_a?(String) && !(
        commit_id.start_with?('-') ||
          commit_id.include?(':') ||
          commit_id.include?("\x00") ||
          commit_id.match(/\s/)
      )
    end
  end
end
