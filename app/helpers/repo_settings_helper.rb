# Helpers of the repository settings pages.
module RepoSettingsHelper
  # Locale keys of the plain matrix values (:yes / :no in RepoRoleMatrix) —
  # YAML 1.1 reads bare yes / no keys as booleans, so the keys are spelled out
  CELL_LABEL_KEYS = { yes: :allowed, no: :not_allowed }.freeze

  # One cell of the repository roles matrix (repo_settings/roles): a check
  # for :yes, a dash for :no, a pill for a conditional value (RepoRoleMatrix)
  # whose legend sentence is its tooltip. Screen readers get the value's name.
  def repo_role_matrix_cell(value)
    label = t("repos.settings.roles.matrix.cells.#{CELL_LABEL_KEYS.fetch(value, value)}")

    case value
    when :yes
      tag.span(remix_icon(:check, extra_class: 'text-base', aria: { hidden: true }),
               class: 'inline-flex text-(--color-primary)', role: 'img', aria: { label: })
    when :no
      tag.span('—', class: 'text-gray-400', role: 'img', aria: { label: })
    else
      tag.span(label,
               class: 'inline-flex max-w-full items-center whitespace-nowrap rounded-full bg-gray-100 px-2 py-0.5 text-xs text-gray-600',
               title: t("repos.settings.roles.matrix.legend.#{value}"))
    end
  end
end
