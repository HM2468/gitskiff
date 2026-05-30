# encoding: utf-8

module Wikis
  class Factory
    # params
    # options:
    #     team: @team,
    #     repo: @repo,
    #     current_user: current_user,
    #     wiki_info: wiki_info,
    #     params: params
    def self.create(service_type, repo: nil, team:, wiki_info:, current_user:, params:)
      wiki_info = repo.wiki_info if wiki_info.blank? && repo.present?
      case service_type.to_s
      when 'list'
        ListService.new(team, current_user, wiki_info, params)
      when 'wiki'
        WikiService.new(team, current_user, wiki_info, params)
      when 'import'
        ImportService.new(team, current_user, wiki_info, params)
      when 'export'
        ExportService.new(team, current_user, wiki_info, params)
      when 'file'
        FileService.new(current_user, @team, params)
      when 'doc'
        DocsService.new(@team, current_user, params)
      when 'version'
        VersionService.new(team, current_user, wiki_info, params)
      else
        raise 'Invalid Type type'

      end
    end
  end
end
