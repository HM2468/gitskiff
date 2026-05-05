module CommitsHelper
  include MarkupHelper, BasicJsonHelper

  # Returns a link to the commit author. If the author has a matching user and
  # is a member of the current @repo it will link to the team member page.
  # Otherwise it will link to the author email as specified in the commit.
  #
  # options:
  #  avatar: true will prepend the avatar image
  #  size:   size of the avatar image in px
  def commit_author_link(commit, options = {})
    commit_person_link(commit, options.merge(source: :author))
  end

  def sort_commits(commits)
    if params[:sort] == 'authored_date'
      commits.sort { |a, b| b.authored_date <=> a.authored_date }.chunk { |c| c.authored_date.to_date }
    else
      commits.chunk { |c| c.committed_date.to_date }
    end
  end

  # Just like #author_link but for the committer.
  def commit_committer_link(commit, options = {})
    commit_person_link(commit, options.merge(source: :committer))
  end

  def commit_to_html(commit)
    escape_javascript(render 'commits/commit', commit:, repo: @repo)
  end

  # Breadcrumb links for a Repo and, if applicable, a tree path
  def commits_breadcrumbs
    return unless @repo && @ref

    # Add the root repo link and the arrow icon
    crumbs = content_tag(:li) do
      content_tag(:span, nil, class: 'arrow') +
      link_to(@repo.name, repo_commits_path(@repo, ref: @ref), class: 'repo-name')
    end

    if @path
      parts = @path.split('/')

      parts.each_with_index do |part, i|
        crumbs += content_tag(:span, ' / ', class: 'divider')
        crumbs += content_tag(:li) do
          # The text is just the individual part, but the link needs all the parts before it
          link_to part, repo_commits_path(@repo, ref: tree_join(@ref, parts[0..i].join('/')))
        end
      end
    end

    crumbs.html_safe
  end

  def commit_list_data(commit)
    commit_base_data(commit).merge(
      tree_path: repo_tree_path(@repo, tree_join(commit.id, @path == nil ? '' : @path))
    )
  end

  def commit_detail_data(commit)
    commit_base_data(commit).merge(
      patch_path: repo_commit_path(@repo, commit, format: :patch),
      diff_path: repo_commit_path(@repo, commit, format: :diff),
      commit_branches_path: branches_repo_commit_path(@repo, commit),
      branches_path: repo_branches_path(@repo, format: :json),
      load_more_branches_path: load_more_repo_branches_path(@repo),
      can_push_code: can?(current_user, :push_code, @repo),
      revert_path: revert_repo_commit_path(@repo, commit),
      parents: commit.parent_ids.map do |parent_id|
        {
          id: parent_id,
          short_id: parent_id[0, Gitskiff::Git::Commit::MIN_SHA_LENGTH],
          detail_path: repo_commit_path(@repo, parent_id)
        }
      end
    )
  end

  def commit_base_data(commit)
    {
      id: commit.id,
      short_id: commit.short_id,
      title: commit.title,
      title_markdown: markup_s(commit.title, pipeline: :single_line).html_safe,
      description: commit.description,
      description_markdown: markup_s(commit.description, pipeline: :single_line),
      message: commit.safe_message,
      message_markdown: markup_s(commit.safe_message, pipeline: :single_line).html_safe,
      detail_path: repo_commit_path(@repo, commit),
      commits_path: repo_commits_path(@repo, ref: commit),
      tree_path: repo_tree_path(@repo, commit),
      author: commit_person_data(commit, avatar: true, size: 32, source: :author),
      committer: commit_person_data(commit, avatar: true, size: 32, source: :committer),
      authored_date: commit.authored_date,
      committed_date: commit.committed_date,
      signature: (commit_signature(commit.signature) if commit.signature.present?),
      build_state: commit.build_state
    }
  end

  SIGNATURE_STATUS_TITLES = {
    'other_user'              => "The email in this signature does not match the committer's email.",
    'same_user_different_email' => "No user associated with the committer's email",
    'unknown_key'             => 'Upload your public GPG key to verify your signature',
    'unverified'              => 'This commit is signed with an unverified signature',
    'unverified_key'          => 'This user has not uploaded their public key',
    'verified'                => "This commit is signed with the committer's verified signature",
    'github'                  => "This commit was created on GitHub.com and signed with GitHub's verified signature.",
    'gitskiff'                 => "This commit was created on Gitskiff.com and signed with Gitskiff's verification signature."
  }.freeze

  def commit_signature_title(signature)
    if signature.platform?
      SIGNATURE_STATUS_TITLES[signature.platform] || signature.platform
    else
      SIGNATURE_STATUS_TITLES[signature.verification_status] || signature.verification_status
    end
  end

  def commit_signature(signature)
    {
      is_verified: signature.verified?,
      title: commit_signature_title(signature),
      gpg_key_primary_keyid: signature.gpg_key_primary_keyid,
      is_platform: signature.platform?
    }
  end

  def commit_person_data(commit, options = {})
    source_email = commit.send("safe_#{options[:source]}_email".to_sym)
    user = User.find_by_email(source_email)
    user = nil unless user&.active?
    user_is_manager_gpg_whitelist = user.try(:manager_gpg_whitelist?)
    user = nil if user_is_manager_gpg_whitelist
    team = @repo&.team
    team_user_check =  ->(user) { user && team && team.team_members_with_cache.any? { |member| member.user_id == user.id } }
    is_team_user = team_user_check.call(user)
    source_name = if user
                    (defined?(current_user) && user&.nickname(current_user, team)).presence || user.display_name
                  else
                    commit.send("safe_#{options[:source]}_name".to_sym)
                  end
    image_path = user_is_manager_gpg_whitelist ? User.new(name: source_name).avatar_url : ''
    {
      name: source_name,
      email: source_email,
      username: user&.username,
      user_path: (options[:preview_url] ? user_url(user) : user_path(user) if user),
      team_user_path: (ProUrl.member_stats(team, user) if is_team_user),
      image_path:,
      is_gitskiff_user: !!user,
      is_team_user:
    }
  end

  def commit_wiki_page(commit)
    {
      id: commit.id,
      short_id: commit.short_id,
      message: commit.safe_message,
      author: commit_person_data(commit, avatar: true, size: 32, source: :author),
      committer: commit_person_data(commit, avatar: true, size: 32, source: :committer),
      authored_date: commit.authored_date
    }
  end

  protected

  # Private: Returns a link to a person. If the person has a matching user and
  # is a member of the current @repo it will link to the team member page.
  # Otherwise it will link to the person email as specified in the commit.
  #
  # options:
  #  source: one of :author or :committer
  #  avatar: true will prepend the avatar image
  #  size:   size of the avatar image in px
  def commit_person_link(commit, options = {})
    committer = commit_person_data(commit, options)
    commit_person_link_html(committer, options)
  end

  def commit_person_link_html(committer, options = {})
    text = if options[:avatar] || options[:commit_list]
             avatar = image_tag(committer[:image_path], class: "avatar circular ui image #{"#{options[:size]}" if options[:size]} #{"mini" unless options[:big]}", width: options[:size], alt: '')
             options[:avatar] ? %Q(#{avatar} <span class="commit-#{options[:source]}-name">#{h committer[:name]}</span>) : avatar
           else
             h committer[:name]
           end
    text = text.truncate(options[:truncate]) if options[:truncate]
    if committer[:is_gitskiff_user]
      link_to(
        text.html_safe, committer[:user_path],
        class: "commit-#{options[:source]}-link #{options[:class]} #{"js-popover-card" if options[:popover]} ",
        style: options[:style],
        data: { username: committer[:username] }
      )
    else
      mail_to(
        committer[:email],
        text.html_safe,
        class: "commit-#{options[:source]}-link #{options[:class]} #{"js-popover-card" if options[:popover]}",
        style: options[:style],
        data: { username: committer[:username] }
      )
    end
  end

  def change_to_large?(diff_files)
    diff_files.any? { |diff_file| !diff_file.binary? && (diff_file.too_large? || diff_file.collapsed?) }
  end
end
