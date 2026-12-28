# frozen_string_literal: true

module EventBus
  # Structured, web-inbox view of one delivery payload, modelled on the
  # activity feed: who (actor) did what (sentence) to which object, where
  # (repo / team context), plus a short excerpt.
  #
  # Pure data — rendering lives in InboxHelper. Every URL is reduced to a
  # local path; links pointing at another host are dropped.
  class InboxEntry
    Link  = Struct.new(:label, :path, keyword_init: true)
    Actor = Struct.new(:name, :avatar_url, :path, keyword_init: true)
    # kind: :quote (text = markdown) / :branches (source, target) / :state (text)
    Excerpt = Struct.new(:kind, :text, :source, :target, keyword_init: true)

    attr_reader :event_key

    def initialize(payload, event_key:, recipient_id:)
      @payload      = payload || {}
      @event_key    = event_key.to_s
      @recipient_id = recipient_id
    end

    # Rows written before payloads were fixed carry nothing to show
    def blank? = payload['event'].blank?

    def category = Registry.fetch(event_key)&.dig(:category)

    def actor
      data = payload['actor']
      return if data.blank?

      Actor.new(name: data['name'].presence || data['username'], avatar_url: data['avatar_url'],
                path: self.class.local_path(data['url']))
    end

    # i18n key under inbox.entry (without the _html suffix)
    def sentence_key
      key = event_key == 'pull_request.assigned' ? 'pull_request.review_requested' : event_key # pre-merge rows
      category == 'team' && member_is_recipient? ? "#{key}_you" : key
    end

    # Short reference shown inside the sentence ("PR !4", "Bug #C9XG5A", "v1.2")
    def object
      case category
      when 'ticket'       then Link.new(label: ticket_ref(subject['type_name'], subject['ident']), path: local(subject['url']))
      when 'pull_request' then Link.new(label: "PR !#{subject['iid']}", path: local(subject['url']))
      when 'comment'      then comment_object
      when 'repo'         then Link.new(label: subject['tag'].presence || subject['title'], path: local(subject['url']) || local(repo&.dig('url')))
      when 'sprint'       then Link.new(label: subject['title'], path: local(subject['url']))
      end
    end

    # Full subject title for the card ("Local dev to master")
    def title
      text = case category
             when 'comment' then subject['target_title']
             when 'team'    then nil
             else subject['title'].presence || subject['name']
             end
      Link.new(label: text, path: object&.path) if text.present?
    end

    def member
      data = subject['member_user']
      return if data.blank?

      Link.new(label: data['name'].presence || data['username'], path: self.class.local_path(data['url']))
    end

    def team
      data = payload['team']
      Link.new(label: data['name'], path: self.class.local_path(data['url'])) if data.present?
    end

    # Repo when the subject lives in one, else the team
    def context
      return Link.new(label: repo['name_with_namespace'].presence || repo['name'], path: local(repo['url'])) if repo.present?

      team
    end

    def excerpt
      case category
      when 'comment'
        Excerpt.new(kind: :quote, text: subject['body']) if subject['body'].present?
      when 'pull_request'
        Excerpt.new(kind: :branches, source: subject['source_branch'], target: subject['target_branch']) if subject['source_branch'].present?
      when 'repo'
        Excerpt.new(kind: :quote, text: subject['body']) if subject['body'].present?
      when 'ticket'
        Excerpt.new(kind: :state, text: subject['state_name']) if subject['state_name'].present?
      end
    end

    # Extra plain (non-link) sentence variables
    def sentence_vars
      { state: subject['state_name'].to_s }
    end

    # Where "Open" goes: the object, else its context
    def target_path
      object&.path || title&.path || (category == 'team' ? team&.path : nil) || context&.path
    end

    # Path of a URL on this instance; nil for foreign hosts or garbage
    def self.local_path(url)
      return if url.blank?

      uri = URI.parse(url.to_s)
      return if uri.host.present? && uri.host != Gitskiff.config.gitskiff.host
      return unless uri.path&.match?(Gitskiff::Regex::LOCAL_PATH)

      [ uri.path, (uri.query && "?#{uri.query}"), (uri.fragment && "##{uri.fragment}") ].join
    rescue URI::InvalidURIError
      nil
    end

    private

    attr_reader :payload, :recipient_id

    def subject = payload['subject'] || {}
    def repo    = subject['repo']
    def local(url) = self.class.local_path(url)

    def member_is_recipient?
      recipient_id.present? && subject['member_user_id'].to_s == recipient_id.to_s
    end

    # "Issue ISSUE-12" — the ident is shown bare, no "#" before it
    def ticket_ref(type_name, ident)
      ident.present? ? "#{type_name} #{ident}".strip : type_name.to_s
    end

    def comment_object
      path = local(subject['url'])
      case subject['target_type']
      when 'PullRequest'
        Link.new(label: "PR !#{subject['target_iid']}", path:)
      when 'Ticket'
        label = subject['target_ident'].present? ? ticket_ref(subject['target_type_name'], subject['target_ident']) : subject['target_title']
        Link.new(label:, path:)
      else
        sha = subject['commit_id'].to_s.first(8)
        Link.new(label: sha.present? ? I18n.t('inbox.entry.commit_ref', sha:) : subject['target_title'], path:)
      end
    end
  end
end
