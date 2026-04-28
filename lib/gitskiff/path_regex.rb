# frozen_string_literal: true

module Gitskiff
  module PathRegex
    extend self

    # All routes that appear on the top level must be listed here.
    # This will make sure that groups cannot be created with these names
    # as these routes would be masked by the paths already in place.
    #
    # Example:
    #   /api/api-repo
    #
    #  the path "api" shouldn't be allowed because it would be masked by `api/*`
    #
    TOP_LEVEL_ROUTES = %w[
      -
      404.html
      422.html
      500.html
      502.html
      503.html
      deploy.html
      favicon.ico
      favicon-ru.ico
      favicon.png
      sitemap.xml
      sitemap.xml.gz
      m
      contact_us
      2018annual
      2017annual
      graphiql_v1
      businesses
      languages
      gitskiff_login
      clone_way
      pwdauth
      my_collections
      tree_comment
      star_collections
      insert_close_add_email_guide_session
      insert_close_active_email_guide_session
      contributions.js
      upload_real_name_info
      misjudgment_appeal
      newyearsales
      fallback-with-message
      auto_complete_resources
      specify_resources
    ].freeze

    # TODO:
    #
    REGISTERED_TOP_LEVEL_ROUTES = %w[
      explore
      activity
      admin
      api
      appclient
      appdownload
      appeals
      assets
      auth
      bind
      check
      check_captcha
      check_user_captcha
      check_user_login
      complete_info
      dashboard
      education
      teams
      events
      feature_visits
      features
      gists

      gitskiff-stars
      graphiql
      graphql
      gvp
      indexpage
      invitation
      keys
      link
      login
      name_check
      notifications
      oauth
      organizations
      password
      path_check
      private_asset
      repos
      public
      questionnaires
      repositories
      send_email_activation_code
      send_email_captcha
      send_second_verification_captcha
      sessions
      sitemap
      teams
      transfer
      update_feature_state
      upload
      uploads
      user
      user_remarks
      users
      weixin
      cancel
      about_us
      contrast
      edit
      package_comparison
      pro_terms
      feature_notifications
      get_userinfo
      gitskiff_url
      help
      inactive_accounts
      links
      login_state
      logout
      gitskiff_complete_infos
      gitskiff_loginout
      personal_access_tokens
      piracy
      profile
      robots.txt
      rucaptcha
      search
      self_services
      signup
      tours
      user_terms
      verification
      all-about-git
      welcome
      terms
      alipay_auths
      gitskiff_preview_handle
      health_check
      healthz
      unsubscribes
    ].freeze

    REPO_WILDCARD_ROUTES = %w[
      -
      members
      recomm
      un_recomm
      set_private
      update_block
      remove_recomm
      edit
      overview_data
      user_repo_data
      branches_and_tags
      commit_count
      watchers
      stargazers
      user_abilities
      milestone_branch_member
      tree
      blob
      commits
      commit
      tickets
      branch_divergences
      branch_discard
      branch_sync
      notes
      reactions
      pulls
      list
      operate
      bulk_operate
      switch
      set_force_verify
      send
      email_invite
      apply
      accept
      delete
      check_users
      fork_repo
      get_branches_and_tags
      cherry_pick
      cherry_pick_targets
      contributors
      member_contribution
      autocomplete_sources
      preview
      file_list
      file_tree
      blob_size
      update_description
      add_categories
      invite
      invite_link
      clear_repo
      sync_fork
      star
      unstar
      watch
      unwatch
      release_only_watch
      ignoring_watch
      transfer
      transfer_to_group
      transfer_to_team_confirm
      update_tags
      update_import
      comment
      alipay
      wepay
      donates
      comment_list
      check_fetch
      detail
      contributors_count
      fork_repo_info
      force_sync_repo
      get_contribution_for_user
      statistic
      reset_blocked_push
      reset_blocked_limit
      git_gc
      git_gc_cancel
      set_pr_assign
      change_status
      check_gc_finished
      repo_refs
      events
      cared_pull_requests
      cared_tickets
      get_repo_tags
      create_yaml
      update_yaml
      yamls
      yaml_branches
      gitskiffgo_info
      pull_request_targets
      pull_request_branches
      link_label
      mirrors
      github
      open_sca
      sync_tasks
      run
      runs
      repo_radars
      gitskiff_scans
      codecheck
      env_variables
      artifact_repositories
      readonly
      badge
      rename
      raw
      summary
      blob_excerpt
      new
      upload
      upload_process
      edit_submodule
      new_submodule
      delete_submodule
      apks
      compare
      blame
      graph
      pull
      wiki
      wikis
      pages
      access
      board
      ci_jobs
      settings
      repository
      branches
      tags
      releases
      deploy_keys
      refs
      push_config
      hooks
      lfs_files
      services
      team
      members_info
      milestones
      labels
      attach_files
      team_members
      teams
      protection_rules
      badges
      builds
      files
      find_file
      update
      info
      admin
      dashboard
      groups
      help
      profile
      repos
      search
      codes
      fork_code
      teams
      stared_repos
      pull_requests
      following
      followers
      watched
      starred
      git-upload-pack
      git-receive-pack
      HEAD
      event_list
      last_push_event
      contribution_timeline
      custom_featured_repos
      create_pinned_repos
      contribution_in_date
      verify_second_verification
      collections
      collection_endorses
      check_repo_url
      iscan
      forks
      traffic-data
      zipball
      collaborators
      clear
      custom_reviewer
      reviewer
      comments
      check-runs
      notifications
      repo_labels
      subscribers
      custom_assign_pulls
      git
      keys
      remote_mirror
      contents
      readme
      open
    ].freeze

    # NOTE: Do not add new items to this list unless necessary as this will
    # cause conflicts with existing namespaced routes for groups or repos.
    #
    # These are all the paths that follow `/groups/*id/ or `/groups/*group_id`
    # We need to reject these because we have a `/groups/*id` page that is the same
    # as the `/*id`.
    #
    # If we would allow a subgroup to be created with the name "activity" then
    # this group would not be accessible through `/groups/parent/activity` since
    # this would map to the activity-page of its parent.
    GROUP_ROUTES = %w[
      -
      clear_avatar
      edit
      invite
      repos
      tickets
      branch_divergences
      branch_discard
      branch_sync
      pull_requests
      members
      events
      setting
      list
      operate
      bulk_operate
      switch
      set_force_verify
      send
      email_invite
      apply
      accept
      delete
      check_users
      clas
      cla
      credentials
      host_groups
      transfer
      transfer_to_team_confirm
      my_repos
      event_list
      update_logo
      view_data
      collaborators
      custom_featured_repos
      remove_collaborator
      reorder_pinned_repos
      create_pinned_repos
      transfer_group
      transfer_team
      upgrade_team
      remove
      domains
      add_domain
      verify_domain
      remove_domain
      refresh_verification
      followers
      statistic
      notice
      overview
      enabled_overview
      labels
      user_statistics
      repo_statistics
      repo_info
      repo_info_chart
      path_show
      update_path
      repositories
      update_default_branch
      update_sync
      update_mirror_path
      sync_group_repos
      new
      transfers
      path
      get_children
      tile_view
      tree_view
      languages
    ].freeze

    ILLEGAL_REPO_PATH_WORDS = REPO_WILDCARD_ROUTES
    ILLEGAL_GROUP_PATH_WORDS = (REPO_WILDCARD_ROUTES | GROUP_ROUTES).freeze

    # The namespace regex is used in JavaScript to validate usernames in the "Register" form. However, Javascript
    # does not support the negative lookbehind assertion (?<!) that disallows usernames ending in `.git` and `.atom`.
    # Since this is a non-trivial problem to solve in Javascript (heavily complicate the regex, modify view code to
    # allow non-regex validations, etc), "NAMESPACE_FORMAT_REGEX_JS" serves as a Javascript-compatible version of
    # "NAMESPACE_FORMAT_REGEX", with the negative lookbehind assertion removed. This means that the client-side validation
    # will pass for usernames ending in `.atom` and `.git`, but will be caught by the server-side validation.
    #
    # PATH_START_CHAR = '[a-zA-Z0-9_\.]'
    # PATH_REGEX_STR = PATH_START_CHAR + '[a-zA-Z0-9_\-\.]*'
    # NAMESPACE_FORMAT_REGEX_JS = PATH_REGEX_STR + '[a-zA-Z0-9_\-]|[a-zA-Z0-9_]'
    PATH_REGEX_STR = '[a-zA-Z0-9_\-\.]+'

    # NO_SUFFIX_REGEX = /(?<!\.git|\.atom)/.freeze
    # NAMESPACE_FORMAT_REGEX = /(?:#{NAMESPACE_FORMAT_REGEX_JS})#{NO_SUFFIX_REGEX}/.freeze
    # REPO_PATH_FORMAT_REGEX = /(?:#{PATH_REGEX_STR})#{NO_SUFFIX_REGEX}/.freeze
    NAMESPACE_FORMAT_REGEX = /(?:#{PATH_REGEX_STR})/.freeze
    REPO_PATH_FORMAT_REGEX = /(?:#{PATH_REGEX_STR})/.freeze
    # FULL_NAMESPACE_FORMAT_REGEX = %r{(#{NAMESPACE_FORMAT_REGEX}/){,#{::Namespace::NUMBER_OF_ANCESTORS_ALLOWED}}#{NAMESPACE_FORMAT_REGEX}}.freeze

    def root_namespace_route_regex
      @root_namespace_route_regex ||= begin
        illegal_words = Regexp.new(Regexp.union(TOP_LEVEL_ROUTES).source, Regexp::IGNORECASE)

        single_line_regexp %r{
          (?!(#{illegal_words})/)
          #{NAMESPACE_FORMAT_REGEX}
        }x
      end
    end

    def full_namespace_route_regex
      @full_namespace_route_regex ||= begin
        illegal_words = Regexp.new(Regexp.union(ILLEGAL_GROUP_PATH_WORDS).source, Regexp::IGNORECASE)

        single_line_regexp %r{
          #{root_namespace_route_regex}
          (?:
            /
            (?!#{illegal_words}/)
            #{NAMESPACE_FORMAT_REGEX}
          ){,#{Namespace.number_of_ancestors_allowed}}
        }x
      end
    end

    def repo_route_regex
      @repo_route_regex ||= begin
        illegal_words = Regexp.new(Regexp.union(ILLEGAL_REPO_PATH_WORDS).source, Regexp::IGNORECASE)

        single_line_regexp %r{
          (?!(#{illegal_words})/)
          #{REPO_PATH_FORMAT_REGEX}
        }x
      end
    end

    def base_full_repo_regex(separator)
      illegal_words = Regexp.new(Regexp.union(ILLEGAL_GROUP_PATH_WORDS).source, Regexp::IGNORECASE)

      single_line_regexp %r{
        #{root_namespace_route_regex}
        (
          (?:
            #{separator}
            #{REPO_PATH_FORMAT_REGEX}
          )
          |
          (?:
            #{separator}
            (?!#{illegal_words}/)
            #{NAMESPACE_FORMAT_REGEX}
          ){1,#{Namespace.number_of_ancestors_allowed}}
          (?:
            #{separator}
            (#{repo_route_regex})
          )
        )
      }x
    end

    def full_repo_route_regex
      # @full_repo_route_regex ||= single_line_regexp %r{#{full_namespace_route_regex}/#{repo_route_regex}}
      @full_repo_route_regex ||= base_full_repo_regex('/')
    end

    def encode_full_repo_route_regex
      @encode_full_repo_route_regex ||= single_line_regexp(%r{\d+|#{base_full_repo_regex('%2F')}}x)
    end

    def repository_route_regex
      @repository_route_regex ||= /(#{full_namespace_route_regex}|#{personal_snippet_repository_path_regex})\.*/.freeze
    end

    def repository_git_route_regex
      @repository_git_route_regex ||= /#{repository_route_regex}\.git/.freeze
    end

    def repository_git_lfs_route_regex
      @repository_git_lfs_route_regex ||= %r{#{repository_git_route_regex}\/(info\/lfs|gitskiff-lfs)\/}.freeze
    end

    def repository_wiki_git_route_regex
      @repository_wiki_git_route_regex ||= /#{full_namespace_route_regex}\.*\.wiki\.git/.freeze
    end

    def full_namespace_path_regex
      @full_namespace_path_regex ||= %r{\A#{full_namespace_route_regex}/\z}
    end

    def full_repo_path_regex
      # @full_repo_path_regex ||= %r{\A#{full_namespace_route_regex}/#{repo_route_regex}/\z}
      @full_repo_path_regex ||= %r{\A#{full_repo_route_regex}/\z}
    end

    def full_repo_git_path_regex
      @full_repo_git_path_regex ||= %r{\A\/?(?<namespace_path>#{full_namespace_route_regex})\/(?<repo_path>#{repo_route_regex})\.git\z}
    end

    def namespace_format_regex
      @namespace_format_regex ||= /\A#{NAMESPACE_FORMAT_REGEX}\z/.freeze
    end

    def namespace_format_message
      "can contain only letters, digits, '_', '-' and '.'. " \
      "Cannot start with '-' or end in '.', '.git' or '.atom'." \
    end

    def repo_path_format_regex
      @repo_path_format_regex ||= /\A#{REPO_PATH_FORMAT_REGEX}\z/.freeze
    end

    def repo_path_format_message
      "can contain only letters, digits, '_', '-' and '.'. " \
      "Cannot start with '-', end in '.git' or end in '.atom'" \
    end

    def archive_formats_regex
      #                           |zip|tar|    tar.gz    |         tar.bz2         |
      @archive_formats_regex ||= /(zip|tar|tar\.gz|tgz|gz|tar\.bz2|tbz|tbz2|tb2|bz2)/.freeze
    end

    def git_reference_regex
      # Valid git ref regex, see:
      # https://www.kernel.org/pub/software/scm/git/docs/git-check-ref-format.html

      @git_reference_regex ||= single_line_regexp %r{
        (?!
           (?# doesn't begins with)
           \/|                    (?# rule #6)
           (?# doesn't contain)
           .*(?:
              [\/.]\.|            (?# rule #1,3)
              \/\/|               (?# rule #6)
              @\{|                (?# rule #8)
              \\                  (?# rule #9)
           )
        )
        [^\000-\040\177~^:?*\[]+  (?# rule #4-5)
        (?# doesn't end with)
        (?<!\.lock)               (?# rule #1)
        (?<![\/.])                (?# rule #6-7)
      }x
    end

    def full_snippets_repository_path_regex
      %r{\A(#{personal_snippet_repository_path_regex}|#{repo_snippet_repository_path_regex})\z}
    end

    def container_image_regex
      @container_image_regex ||= %r{([\w\.-]+\/){0,4}[\w\.-]+}.freeze
    end

    def container_image_blob_sha_regex
      @container_image_blob_sha_regex ||= %r{[\w+.-]+:?\w+}.freeze
    end

    def dependency_proxy_route_regex
      @dependency_proxy_route_regex ||= %r{\A/v2/#{full_namespace_route_regex}/dependency_proxy/containers/#{container_image_regex}/(manifests|blobs)/#{container_image_blob_sha_regex}\z}
    end

    private

    def personal_snippet_path_regex
      /snippets/
    end

    def personal_snippet_repository_path_regex
      %r{#{personal_snippet_path_regex}/\d+}
    end

    def repo_snippet_path_regex
      %r{#{full_namespace_route_regex}/#{repo_route_regex}/snippets}
    end

    def repo_snippet_repository_path_regex
      %r{#{repo_snippet_path_regex}/\d+}
    end

    def single_line_regexp(regex)
      # Turns a multiline extended regexp into a single line one,
      # because `rake routes` breaks on multiline regexes.
      Regexp.new(regex.source.gsub(/\(\?#.+?\)/, '').gsub(/\s*/, ''), regex.options ^ Regexp::EXTENDED).freeze
    end
  end
end
