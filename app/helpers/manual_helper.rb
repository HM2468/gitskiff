# frozen_string_literal: true

module ManualHelper
  MANUAL_INLINE_TAGS = %w[code strong em a br].freeze

  # A link to a page of the current user's manual (Manual), always in a new
  # tab so the page being worked on stays open; the label defaults to the
  # page's title. query: the page's own parameters (repo_roles: repo, role);
  # icon: false drops the leading manual icon when the link sits inside a sentence
  def manual_link_to(doc, label = nil, extra_class: nil, icon: true, **query)
    link_to manual_path_for(doc, **query),
            target: '_blank', rel: 'noopener',
            class: "inline-flex items-center gap-1 text-sm text-(--color-primary) hover:underline #{extra_class}" do
      safe_join([
        (remix_icon(:manual, extra_class: 'text-base') if icon),
        tag.span(label || t("manuals.#{doc}.title")),
        remix_icon(:external_link, extra_class: 'text-xs')
      ].compact)
    end
  end

  # The current user's manual page; a link to it opens in a new tab
  # (manual_link_to, or target: '_blank' where the link has its own look)
  def manual_path_for(doc, **query)
    user_home_manual_path(current_user.username, doc:, **query)
  end

  # The viewer's effective role on a repository (User#repo_access_level, the
  # one every gate reads) as a RepoMember level key; nil without access
  def repo_role_key(repo)
    return unless current_user

    level = current_user.repo_access_level(repo)
    RepoMember.access_levels.key(level) unless level == RepoMember::NO_ACCESS
  end

  # Text of a manual article (config/locales/manuals.*.yml) with its few
  # inline tags kept; anything else is stripped
  def manual_inline(text)
    sanitize(text.to_s, tags: MANUAL_INLINE_TAGS, attributes: %w[href])
  end
end
