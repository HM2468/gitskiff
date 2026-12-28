# frozen_string_literal: true

module Git
  # Handles all post-receive callbacks for a single git push.
  #
  # Responsibilities (in order):
  #   1. Record access log
  #   2. Create push event
  #   3. Classify refs (add/modify/delete per branch/tag)
  #   4. Expire repository caches
  #   5. Enqueue PR refresh worker
  #   6. Initialise protection on new branches
  #   7. Clean up releases and readonly items for deleted refs
  #   8. Process commit messages
  #   9. Post-process default branch changes
  #  10. Update GPG signatures
  #  11. Trigger code-owner checks
  #  12. Update Branch DB records
  #
  # Usage:
  #   Git::PushService.new.call(repo, user, oldrev, newrev, ref, options)
  class PushService
    include PullRequestsHelper

    MAX_SIGN_NUMBER = 100

    attr_reader :repo, :user, :oldrev, :newrev, :ref, :refs

    def call(repo, user, oldrev, newrev, ref, options = {})
      @repo   = repo
      @user   = user
      @oldrev = oldrev
      @newrev = newrev
      @ref    = ref
      @options = options

      return if oldrev == newrev
      return unless branch? || tag? || pull_branch?

      record_access_log(options)
      create_push_event(options) unless pull_branch? || (options[:suppress_activity] && options[:suppress_hooks])

      @refs = classify_refs(options[:batch_refs])
      current_branch_update = !options[:push_receipt] || !branch? || branch_update_current?
      unless current_branch_update
        refs.values_at(:add_branches, :modify_branches, :delete_branches).each(&:clear)
      end

      expire_caches unless options[:skip_cache]
      enqueue_pr_refresh(options) if current_branch_update
      protect_new_branches
      cleanup_deleted_tags
      cleanup_deleted_branches
      if options[:push_receipt]
        if branch? && !removing_branch?
          enqueue(Cicd::PushTriggerJob, options[:push_receipt].id,
            { 'ref' => ref, 'oldrev' => oldrev, 'newrev' => newrev, 'index' => options[:push_receipt].cursor })
        end
      else
        Git::ProcessCommitMessagesJob.perform_later(repo.id, oldrev, newrev, GitObject.ref_name(ref)) unless pull_branch?
      end
      handle_default_branch_change
      update_gpg_signatures
      refresh_code_owner_checks
      sync_branch_db_records unless pull_branch?
    end

    protected

    # Classify the pushed ref(s) into add/modify/delete buckets for branches and tags.
    def classify_refs(batch_refs = nil)
      result = { add_branches: [], add_tags: [], modify_branches: [], modify_tags: [],
                 delete_branches: [], delete_tags: [] }

      add_single_ref_to_buckets(result)
      merge_batch_refs(result, batch_refs) if batch_refs.is_a?(Hash)
      result
    end

    def create_push_event(options = {})
      data = build_push_event_data(options[:batch_refs], options['force_push'])
      if options[:suppress_activity]
        EventBus.publish(tag? ? 'repo.push_tag' : 'repo.push_code', actor: user, subject: options[:push_receipt], team: repo.team,
          metadata: { push_data: data, skip_ci: true, push_receipt_id: options[:push_receipt].id })
      elsif options[:push_receipt]
        # Unlike the legacy convenience factory, failures here must propagate
        # so the ref checkpoint and all DB effects can roll back together.
        Event.create!(repo:, author: user, team_id: repo.team_id, public: repo.visibility_public?,
          created_at: options[:push_receipt].created_at, source_key: "push:#{options[:push_receipt].id}:ref:#{ref}",
          action: Event::PUSHED, data:, options: options.merge(skip_ci: true))
      else
        Events::Factory.push(repo, user.id, data, options)
      end
    end

    def last_push_commits
      @last_push_commits ||= if (receipt = @options[:push_receipt])
                                if GitObject.blank_ref?(newrev)
                                  []
                                else
                                  receipt.commits_since_baseline(repo.repository.raw_repository, [ newrev ])
                                end
                             elsif removing_branch?
                                []
                             elsif creating_branch?
                                repo.repository.raw_repository.log(ref: newrev, limit: 100)
                             else
                                GitObject::Commit.between(repo.repository.raw_repository, oldrev, newrev)
                             end
    end

    def build_push_event_data(batch_refs = nil, force_push = nil)
      if batch_refs.present?
        { ref:, before: oldrev, after: newrev, batch_refs:, user: user.to_hash }
      elsif pull_branch?
        { ref:, before: oldrev, after: newrev, user: user.to_hash }
      else
        build_commit_push_data(tag? ? false : force_push)
      end
    end

    def branch?       = GitObject.branch_ref?(ref)
    def tag?          = GitObject.tag_ref?(ref)
    def pull_branch?  = GitObject.pull_ref?(ref)
    def creating_branch? = branch? && GitObject.blank_ref?(oldrev)
    def removing_branch? = branch? && GitObject.blank_ref?(newrev)

    # Receipts can be retried after a later push has changed or removed the ref.
    # Keep the historical push event and CI trigger, but skip branch state changes.
    def branch_update_current?
      branch = repo.repository.find_branch(GitObject.branch_name(ref))
      removing_branch? ? branch.nil? : branch&.target == newrev
    end

    def update_to_branch?
      branch? && !GitObject.blank_ref?(oldrev) && !GitObject.blank_ref?(newrev)
    end

    private

    def enqueue(job_class, *args)
      if @options[:push_receipt]
        @options[:push_receipt].defer_job(job_class, *args)
      else
        job_class.perform_later(*args)
      end
    end

    def record_access_log(options)
      return unless AccessLog::PUSH_TYPES.include?(options[:access_type].to_s)

      AccessLog.create_access(repo, user, options[:access_type])
    end

    def expire_caches
      if refs[:delete_tags].present? || refs[:add_tags].present? || refs[:modify_tags].present?
        repo.repository.expire_tags_cache
      end
      if refs[:delete_branches].present? || refs[:add_branches].present? || refs[:modify_branches].present?
        repo.repository.expire_branches_cache
        repo.discover_default_branch
      end
    end

    def enqueue_pr_refresh(options)
      return unless update_to_branch?

      enqueue(PullRequests::UpdateJob, repo.id, user.id, oldrev, newrev, ref, options['force_push'])
    end

    def protect_new_branches
      refs[:add_branches].each do |ref_name|
        name = GitObject.ref_name(ref_name)
        protection_state = BranchProtectionPolicy.protection_state_for(repo, name)
        next if protection_state == 'none'

        branch = repo.branches.without_deleted.find_by(name:)
        branch ||= Branch.add_or_recovery_by!(repo, user.id, name, newrev)

        protection_state == 'readonly' ? branch.set_readonly_by_policy : branch.set_protected_by_policy
      end
    end

    def cleanup_deleted_tags
      return if refs[:delete_tags].blank?

      tag_names = refs[:delete_tags].map { |r| GitObject.ref_name(r) }
      repo.releases.where(tag_version: tag_names).destroy_all
    end

    def cleanup_deleted_branches
      refs[:delete_branches].each do |r|
        name = GitObject.ref_name(r)
        PullRequest.close_with_branch_and_repo_id(name, repo.id, user)
        # Protection lives on the Branch row itself. Keep that row for the
        # soft-delete checkpoint below rather than destroying it first.
        repo.fetch_protected_branch_by_name(name)&.update!(protection_state: 'none', protection_source: 'none')
        repo.clean_readonly_items_under_branch(name) if repo.readonly_enabled?
      end
    end

    def handle_default_branch_change
      return unless branch? && GitObject.branch_name(ref) == repo.default_branch

      if @options[:push_receipt]
        enqueue(Git::RefreshDefaultBranchJob, repo.id)
      else
        repo.after_update_default_branch
      end
    end

    def update_gpg_signatures
      update_commit_gpg_signatures unless @options[:push_receipt]
      update_tag_gpg_signatures
    end

    def update_tag_gpg_signatures
      return unless tag?

      if refs[:add_tags].present?
        shas = collect_tag_shas(:add_tags)
        unless shas.empty?
          new_shas = shas - GpgSignatures::Tag.where(commit_sha: shas).pluck(:commit_sha)
          enqueue(Gpg::CreateSignatureJob, new_shas, repo.id, 'tag') if new_shas.present?
        end
      end

      if refs[:delete_tags].present?
        shas = collect_tag_shas(:delete_tags)
        GpgSignatures::Tag.where(commit_sha: shas).delete_all if shas.present?
      end
    end

    def update_commit_gpg_signatures
      return if tag?

      shas = last_push_commits.take(MAX_SIGN_NUMBER).map(&:sha)
      return if shas.empty?

      shas -= GpgSignatures::Commit.where(commit_sha: shas).pluck(:commit_sha)
      return if shas.empty?

      shas = GitObject::Commit.shas_with_signatures(repo.repository, shas)
      Gpg::CreateSignatureJob.perform_later(shas, repo.id, 'commit') if shas.present?
    end

    def collect_tag_shas(type)
      if @options[:push_receipt]
        return [ type == :delete_tags ? oldrev : newrev ]
      end
      raw_tags = repo.repository.raw_repository.tags
      refs[type].take(MAX_SIGN_NUMBER).filter_map do |tag_ref|
        raw_tags.find { |t| t.name == GitObject.tag_name(tag_ref) }&.id
      end
    end

    def refresh_code_owner_checks
      refs[:modify_branches].each do |r|
        name      = GitObject.ref_name(r)
        commit_id = @options[:push_receipt] ? newrev : repo.repository.commit(name).id
        enqueue(Repos::CodeOwnerJob, repo.id, commit_id, name)
      end
    rescue => ex
      raise if @options[:push_receipt]
      Gitskiff::AppLogger.error("Git::PushService#refresh_code_owner_checks error: #{ex}")
    end

    def sync_branch_db_records
      refs[:add_branches].each do |b|
        Branch.add_or_recovery_by!(repo, user.id, GitObject::Ref.extract_branch_name(b), newrev)
      end
      refs[:modify_branches].each do |b|
        Branch.modify!(repo, GitObject::Ref.extract_branch_name(b), newrev, user.id)
      end
      refs[:delete_branches].each do |b|
        name = GitObject::Ref.extract_branch_name(b)
        Branch.delete!(repo, name)
      end
    rescue StandardError => ex
      raise if @options[:push_receipt]
      Gitskiff::AppLogger.warn("Git::PushService#sync_branch_db_records: #{ex.message}")
    end

    def add_single_ref_to_buckets(result)
      if branch?
        if GitObject.blank_ref?(oldrev)   then result[:add_branches] << ref
        elsif GitObject.blank_ref?(newrev) then result[:delete_branches] << ref
        else                                        result[:modify_branches] << ref
        end
      elsif tag?
        if GitObject.blank_ref?(oldrev)   then result[:add_tags] << ref
        elsif GitObject.blank_ref?(newrev) then result[:delete_tags] << ref
        else                                        result[:modify_tags] << ref
        end
      end
    end

    def merge_batch_refs(result, batch_refs)
      (batch_refs[:deleted] || []).each do |r|
        branch? ? result[:delete_branches] << r : result[:delete_tags] << r
      end
      (batch_refs[:modified] || []).each do |r|
        branch? ? result[:modify_branches] << r : result[:modify_tags] << r
      end
      (batch_refs[:added] || []).each do |r|
        branch? ? result[:add_branches] << r : result[:add_tags] << r
      end
    end

    def build_commit_push_data(force_push)
      commits = last_push_commits.first(20).map do |c|
        {
          id:        c.oid,
          message:   c.message,
          timestamp: c.committed_date.xmlschema,
          url:       "#{Gitskiff.config.gitskiff.url}/#{repo.path_with_namespace}/commit/#{c.oid}",
          author:    { name: c.author_name, email: c.author_email, time: c.authored_date }
        }
      end
      raw_force = force_push.nil? ? repo.repository.force_push?(oldrev, newrev) : force_push
      {
        before:              oldrev,
        after:               newrev,
        force_push:          raw_force,
        ref:,
        user_id:             user.id,
        user_name:           user.name,
        user:                user.to_hash,
        repository: {
          name:        repo.name,
          url:         repo.ssh_url_to_repo,
          description: repo.description,
          homepage:    repo.web_url
        },
        commits:,
        total_commits_count:     last_push_commits.length,
        commits_more_than_ten:   last_push_commits.length > Event::COMMITS_LIMIT
      }
    end
  end
end

# Backward-compatibility alias — remove after all callers are updated.
GitPushService = Git::PushService
