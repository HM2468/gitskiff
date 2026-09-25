# frozen_string_literal: true

module TeamMembersHelper
  # [badge classes, dot color class] per builtin role; custom roles fall back to gray.
  ROLE_STYLES = {
    TeamRole::OWNER      => [ 'bg-amber-50 text-amber-700 ring-amber-200',       'bg-amber-500' ],
    TeamRole::MANAGER    => [ 'bg-violet-50 text-violet-700 ring-violet-200',    'bg-violet-500' ],
    TeamRole::DEVELOPER  => [ 'bg-sky-50 text-sky-700 ring-sky-200',             'bg-sky-500' ],
    TeamRole::MEMBER     => [ 'bg-emerald-50 text-emerald-700 ring-emerald-200', 'bg-emerald-500' ],
    TeamRole::CONTRACTOR => [ 'bg-gray-100 text-gray-600 ring-gray-200',         'bg-gray-400' ]
  }.freeze
  DEFAULT_ROLE_STYLE = [ 'bg-slate-50 text-slate-600 ring-slate-200', 'bg-slate-400' ].freeze

  def team_role_badge(role)
    return tag.span('-', class: 'text-gray-400') unless role

    tag.span(role.name, class: "inline-flex items-center rounded-full px-2 py-0.5 text-xs font-medium ring-1 ring-inset #{team_role_style(role).first}")
  end

  def team_role_dot_class(role)
    team_role_style(role).last
  end

  private

  def team_role_style(role)
    ROLE_STYLES.fetch(role&.ident, DEFAULT_ROLE_STYLE)
  end
end
