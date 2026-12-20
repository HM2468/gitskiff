# Every repository gate reads ONE number, the effective repository access
# level (User#repo_access_level: the team role's repository role, an explicit
# repo_members record, the public-repository floor — a member locked by the
# team is a stranger: the floor only). Repository roles and gates:
# docs/repo_permissions.md.
class RepoPolicy < ApplicationPolicy
  attr_reader :user, :repo

  include RepoConcerns::Issue
  include RepoConcerns::PullRequest

  def initialize(user, repo)
    super
    @user = user
    @repo = repo
  end

  # Opening the repository, cloning and reading every resource: Repo Viewer
  # and above; a public repository takes it from anyone it is public to
  # (Repo#public_to?: git clients without credentials only with anonymous git
  # access on)
  def read!
    return true if @repo.public_to?(@user)

    access_at_least?(RepoMember::READER)
  end

  alias :read_repo! :read!

  # Commenting goes with reading (Repo Viewer and above; anyone on a public repository)
  def create_comment!
    return false unless @user.kind_of?(User)
    read!
  end

  alias :write_comment! :create_comment!

  # Deleting somebody else's comment: Repo Maintainer and above; the caller's
  # block may grant it too (the comment's author)
  def destroy_comment!
    access_at_least?(RepoMember::MAINTAINER) || (block_given? && yield)
  end

  alias :delete_comment! :destroy_comment!

  # Submitting a review — approve, request changes, comment, the "Finish your
  # review" form: Repo Developer and above (assigned reviewers only, on an
  # open pull request not of their own — PrReviewable#can_review?). Dismissing
  # somebody else's verdict stays with setting! (Repo Admin)
  def review!
    return false if @repo.archived?

    access_at_least?(RepoMember::DEVELOPER)
  end

  def download_code!
    read!
  end

  # Repository administration tasks above the settings pages: readonly pull
  # requests, deleting an issue that has other participants
  def manage!
    access_at_least?(RepoMember::ADMIN)
  end

  def manage_readonly_pull_request!
    @repo.present? ? RepoPolicy.new(@user, @repo).manage! : false
  end

  def manage_readonly_ticket!
    @repo.present? ? RepoPolicy.new(@user, @repo).manage! : false
  end

  # Editing or deleting a release: Repo Maintainer and above, or its author
  # with Repo Developer. Creating one stays with push_code! (Developer), and
  # tags record no creator, so every Developer manages every tag.
  def release_update!(release = nil)
    return false if @repo.archived?
    return access_at_least?(RepoMember::MAINTAINER) unless release

    access_at_least?(RepoMember::MAINTAINER) ||
      (access_at_least?(RepoMember::DEVELOPER) && release.author_id == @user&.id)
  end

  alias :write_release! :release_update!

  # Deleting the repository (and transferring it): Repo Owner only
  def destroy!
    access_at_least?(RepoMember::OWNER)
  end

  alias :remove_repo! :destroy!

  # Clearing the repository — every ref, release, pull request and issue goes,
  # settings and members stay: Repo Owner, like deleting it
  def clear!
    access_at_least?(RepoMember::OWNER)
  end

  # Archiving and unarchiving, changing the visibility: Repo Admin and above
  def archive!
    access_at_least?(RepoMember::ADMIN)
  end

  def update_visibility!
    access_at_least?(RepoMember::ADMIN)
  end

  # Garbage collection from the danger zone: Repo Admin and above
  def git_gc!
    access_at_least?(RepoMember::ADMIN)
  end

  # Creating a public repository in a team needs Repo Admin and above there
  def open_source!
    access_at_least?(RepoMember::ADMIN)
  end

  # Every repository settings page — general, features, members and roles,
  # webhooks, deploy keys, push rules, branch protection, read-only files:
  # Repo Admin and above. The LFS files list is not a settings page: it is a
  # code page, open to everyone who can read the repository.
  def setting!
    access_at_least?(RepoMember::ADMIN)
  end

  alias :admin_team_member! :setting!
  alias :webhook!           :setting!
  alias :deploy_key!        :setting!

  # Pushing code and tags, creating branches (the default branch included —
  # branch protection rules are the only constraint): Repo Developer and above
  def push_code!
    return false if @repo.archived?

    access_at_least?(RepoMember::DEVELOPER)
  end

  alias :scan_code! :push_code!

  def create_branch!
    push_code! && !in_fetch
  end

  protected

  # The effective repository access level (User#repo_access_level)
  def access_at_least?(level)
    return false unless @user.is_a?(User)

    @user.repo_access_level(@repo) >= level
  end

  def in_fetch
    @in_fetch ||= @repo.import_url.present? && @repo.in_fetch || wait_fetch
  end

  def wait_fetch
    @wait_fetch ||= !@repo.repository.has_visible_content? && @repo.in_fetch
  end
end
