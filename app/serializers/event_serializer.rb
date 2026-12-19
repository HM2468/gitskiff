# frozen_string_literal: true

class EventSerializer
  include Alba::Resource

  attributes :id, :created_at
  attribute :ident,     &:ident
  attribute :action,    &:action_name
  attribute(:is_proper) { |o| o.proper?(params[:current_user]) }
  attribute :author do |o|
    next nil unless o.author

    {
      id:         o.author.id,
      username:   o.author.username,
      name:       o.author.name,
      avatar_url: o.author.avatar_url,
      href:       "/#{o.author.username}"
    }
  end

  attribute :event_repo do |o|
    next nil unless o.repo

    {
      path_with_namespace: o.repo.path_with_namespace,
      path:                "/#{o.repo.path_with_namespace}"
    }
  end

  attribute :team do |o|
    next nil unless o.team

    { name: o.team.name, path: o.team.path }
  end

  attribute :event_action do |o|
    action = serialize_event_action(o)
    next nil unless action
    action.merge(action_text: build_action_text(o, action))
  end

  private

  # A blank action key turns the lookup into "…action_verb." — I18n drops the
  # trailing empty segment and resolves it to the parent subtree, returning the
  # whole verb Hash instead of a String. An unmapped action code must degrade
  # to a plain label, never stringify the locale subtree into the feed.
  def action_verb(action_key)
    fallback = action_key.to_s.humanize.downcase
    return fallback if action_key.blank?

    verb = I18n.t("home.dashboard.feed.action_verb.#{action_key}", default: fallback)
    verb.is_a?(Hash) ? fallback : verb
  end

  def build_action_text(event, event_action)
    return '' unless event_action

    type       = event_action[:type].to_s
    action_key = event.action_name.to_s
    # Label the repo with its routed path, not name_with_namespace — the
    # namespace prefix there is the team display name ("Demo Team"), which
    # is not the namespace segment of the href and reads as a wrong path.
    repo       = event.repo ? { 'path' => "/#{event.repo.path_with_namespace}", 'path_with_namespace' => event.repo.path_with_namespace } : nil

    case type
    when 'push'
      verb = I18n.t('home.dashboard.feed.push_to')
      repo ? "#{verb} <a href=\"#{repo['path']}\" class=\"text-blue-500 hover:underline\">#{repo['path_with_namespace']}</a>"
           : I18n.t('home.dashboard.feed.pushed_code')

    when 'comment'
      comment_target = event_action[:target]
      if comment_target && comment_target[:path]
        I18n.t('home.dashboard.feed.commented_on',
          type: "<a href=\"#{comment_target[:path]}\" class=\"text-blue-500 hover:underline\">#{comment_target[:type]&.to_s&.humanize}</a>")
      else
        I18n.t('home.dashboard.feed.commented')
      end

    else
      verb         = action_verb(action_key)
      target_label = I18n.t("home.dashboard.feed.target_label.#{type}", default: type.humanize.downcase)
      repo ? "#{verb} #{target_label} <a href=\"#{repo['path']}\" class=\"text-blue-500 hover:underline\">#{repo['path_with_namespace']}</a>"
           : "#{verb} #{target_label}"
    end
  end

  def serialize_event_action(event)
    if event.push?
      serialize_push(event)
    elsif event.comment?
      serialize_comment(event)
    elsif event.ticket?
      serialize_ticket_event(event)
    elsif event.pull_request?
      serialize_pull_request_event(event)
    elsif event.target_type == 'WikiEntry'
      entry = event.target
      # Deep link into the team KB page, which loads the doc into its content
      # pane (?doc= → index @open_doc). team_kb_doc itself is a bare turbo-frame
      # fragment (layout: false) — linking there renders the pane standalone.
      # to_param is the routed namespace segment (complete_path); team.path
      # breaks the link for nested teams, whose URL is /parent/child/…
      rename = event.data[:document_rename] if event.data.is_a?(Hash)
      { type: 'knowledge_base', target: { title: entry&.name,
        path: entry && "/#{entry.team.to_param}/kb?doc=#{entry.id}" },
        **(rename ? { rename: } : {}) }
    else
      serialize_repo_event(event)
    end
  end

  def serialize_push(event)
    {
      type:                 'push',
      ref_count:            event.event_data[:ref_count],
      ref:                  event.event_data[:ref],
      commit_title:         nil,
      is_bulk_push:         event.bulk_push?,
      is_new_ref:           event.new_ref?,
      is_rm_ref:            event.rm_ref?,
      is_push_with_commits: event.push_with_commits?,
      is_force_push:        event.force_push?,
      is_tag:               !!event.tag?,
      is_release:           event.release?,
      ref_name:             event.ref_name,
      short_ref_name:       event.ref_name.to_s.truncate(35),
      commit_count:         event.commits_count,
      commit_from:          event.commit_from&.slice(0, 7),
      commit_to:            event.commit_to&.slice(0, 7),
      target:               serialize_target(event),
      commits:              serialize_push_commits(event)
    }
  end

  def serialize_comment(event)
    {
      type:    'comment',
      content: event.target.try(:body),
      target:  serialize_comment_target(event)
    }
  end

  def serialize_ticket_event(event)
    ticket = event.target.is_a?(Ticket) ? event.target : nil
    {
      type:          'ticket',
      target:        serialize_target(event),
      ticket:        ticket ? serialize_ticket_target(ticket) : nil,
      status:        ticket ? serialize_ticket_state(ticket.ticket_state) : nil,
      before_status: event.changed_state? ? serialize_ticket_state(ticket&.ticket_state) : nil
    }
  end

  def serialize_pull_request_event(event)
    pr = event.target.is_a?(PullRequest) ? event.target : nil
    {
      type:         'pull_request',
      target:       serialize_target(event),
      pull_request: pr ? serialize_pr_target(pr) : nil
    }
  end

  def serialize_repo_event(event)
    result = { type: 'repo', title: event.title }

    if event.transfer? && event.event_data_obj.try(:data).is_a?(Hash)
      data = event.event_data_obj.data
      result[:before_repo_path] = data[:before_repo_path]
      result[:after_repo_path]  = data[:after_repo_path]
    end

    if event.created? && event.repo
      result[:repo_meta] = {
        description: event.repo.description,
        updated_at:  event.repo.updated_at
      }
    end

    result
  end

  # Helpers

  def serialize_push_commits(event)
    return [] unless event.push_with_commits?

    repo_path = event.repo&.path_with_namespace
    event.commits.first(Event::COMMITS_LIMIT).map do |c|
      sha    = c[:id].to_s
      author = c[:author] || {}
      {
        id:      sha.slice(0, 7),
        message: c[:message].to_s.lines.first.to_s.strip,
        path:    repo_path ? "/#{repo_path}/commit/#{sha}" : nil,
        author:  {
          name:       author[:name],
          avatar_url: nil
        }
      }
    end
  end

  def serialize_target(event)
    return nil if event.target_type.blank?

    path = build_target_path(event)
    {
      type:    event.target_type.underscore,
      title:   event.target_title,
      pre_iid: event.target_pre_iid,
      path:
    }
  end

  # Link shapes must mirror the routed helpers, not guess from the model:
  #   repo_issues#show resolves params[:id] as the DB id (find_by(id:)), never
  #   the string ident; the PR route segment is singular (pull/:iid, as in
  #   repo_pull_request_path); team namespace segments are Team#to_param
  #   (complete_path), so nested-team links don't 404.
  def build_target_path(event)
    if event.target_type == 'Ticket' && event.repo.blank?
      ticket = event.target
      return ticket && "/#{ticket.team.to_param}/tickets/#{ticket.id}"
    end
    repo_path = event.repo&.path_with_namespace
    return nil unless repo_path

    case event.target_type
    when 'Ticket'
      event.target ? "/#{repo_path}/issues/#{event.target.id}" : nil
    when 'PullRequest'
      iid = event.target&.iid
      iid ? "/#{repo_path}/pull/#{iid}" : nil
    end
  end

  def serialize_comment_target(event)
    comment = event.target
    return nil unless comment

    target = comment.target
    repo_path = event.repo&.path_with_namespace
    path = case target
           when PullRequest then repo_path && "/#{repo_path}/pull/#{target.iid}"
           when Ticket      then repo_path && "/#{repo_path}/issues/#{target.id}"
           end
    {
      type:   target&.class&.name&.underscore,
      title:  target&.try(:title),
      path:
    }
  end

  def serialize_ticket_target(ticket)
    {
      id:    ticket.id,
      title: ticket.title,
      state: ticket.ticket_state&.title
    }
  end

  def serialize_ticket_state(state)
    return nil unless state

    {
      name:  state.to_text,
      color: state.color,
      icon:  state.icon
    }
  end

  def serialize_pr_target(pr)
    repo_path = pr.repo&.path_with_namespace
    {
      id:            pr.id,
      iid:           pr.iid,
      title:         pr.title,
      state:         pr.state,
      source_branch: {
        name: pr.source_branch,
        link: repo_path ? "/#{pr.repo&.path_with_namespace}/tree/#{pr.source_branch}" : nil
      },
      target_branch: {
        name: pr.target_branch,
        link: repo_path ? "/#{repo_path}/tree/#{pr.target_branch}" : nil
      },
      reviewer_users: pr.reviewer_users.map { |u| { id: u.id, name: u.name, avatar_url: u.avatar_url } }
    }
  end

  def serialize_follow_target(record)
    if record.is_a?(User)
      { type: 'user', id: record.id, username: record.username, name: record.name,
        avatar_url: record.avatar_url, href: "/#{record.username}" }
    else
      { type: record.class.name.underscore, id: record.id, name: record.try(:name) }
    end
  end
end
