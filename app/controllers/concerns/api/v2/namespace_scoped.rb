# frozen_string_literal: true

# Loads @namespace from /namespaces/:namespace_path (case-insensitive complete path).
# User namespaces are visible to everyone; team namespaces only to members, so
# team existence is not leaked (404).
module Api::V2::NamespaceScoped
  extend ActiveSupport::Concern

  included do
    before_action :load_namespace
  end

  private

  def load_namespace
    @namespace = find_visible_namespace(params[:namespace_path])
    not_found unless @namespace
  end

  def find_visible_namespace(path)
    return nil if path.blank?

    namespace = Namespace.find_by('lower(complete_path) = ?', path.to_s.downcase)
    namespace if namespace && namespace_visible?(namespace)
  end

  def namespace_visible?(namespace)
    if namespace.team?
      namespace.team.present? && current_user.in_the_team?(namespace.team)
    else
      namespace.user.present?
    end
  end
end
