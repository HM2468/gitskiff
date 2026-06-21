# frozen_string_literal: true

module Repos
  module Wikis
    class ExportService < WikiService
      require 'zip'
      include MarkupHelper

      def export_markdown
        return { code: 400, msg: 'Authentication failed' } unless can_export?
        return { code: 400, msg: 'Invalid document, export failed' } if gollum_wiki.blank?

        title  = @params[:wiki_title]
        parent = @params[:parent]

        if title.present?
          filename = "#{title.to_s.gsub('/', '-')}.markdown"
          content  = find_page(title, parent)&.content.to_s
          return { code: 400, msg: 'Unable to export empty document, please add content and try again' } if content.blank?

          file_path = "#{dir_path}/#{filename}"
          FileUtils.mkdir_p(dir_path) unless Dir.exist?(dir_path)
          File.binwrite(file_path, content)
        else
          filename  = "#{wiki_space.path}.zip"
          commit    = gollum_wiki.repository.commit('master')
          return { code: 400, msg: 'Invalid repository' } if commit.blank?

          file_path = gollum_wiki.repository.archive(commit.id, nil, 'zip')
        end

        { code: 200, file_path:, filename: }
      end

      def export_html
        return { code: 400, msg: 'Authentication failed' } unless can_export?

        title    = @params[:wiki_title]
        parent   = @params[:parent]
        extname  = title.present? ? '.html' : '.zip'
        filename = "#{(title || wiki_space.path).gsub('/', '-')}#{extname}"
        file_path = "#{dir_path}/#{filename}"

        return { code: 400, msg: 'Invalid document, export failed' } if gollum_wiki.blank?
        return { code: 200, file_path:, filename: } if File.file?(file_path)

        begin
          content = title.present? ? convert_to_html : convert_to_zip
          FileUtils.mkdir_p(dir_path) unless Dir.exist?(dir_path)
          File.binwrite(file_path, content)
          { code: 200, file_path:, filename: }
        rescue => ex
          { code: 400, msg: ex.message }
        end
      end

      def get_wikis(options = {})
        wikis = ListService.new(@team, current_user, @wiki_space, params).wikis(true)
        return '' unless wikis[:code] == 200

        root_items = wikis[:msg].select { |item| item[:pId] == 0 }
        get_content(wikis[:msg], root_items, options)
      end

      def dir_path
        @dir_path ||= "#{Gitskiff.config.gitskiff.raw_cache_path}/#{[ wiki_space.id, commit ].join('/')}"
      end

      def can_export?
        wiki_space.can?(:read, current_user) || wiki_space.all_public?
      end

      private

      def convert_to_html
        title         = @params[:wiki_title]
        parent        = @params[:parent]
        template_path = Rails.root.join('app/views/wikis/template/single_article.html')
        content       = File.read(template_path)
        wiki_page     = find_page(title, parent)
        raise ValidationError, 'Document not found, please try again later' if wiki_page.blank?

        html_content = markup(wiki_page.filename, wiki_page.content, pipeline: :wiki, not_change_ex_link: true)
        gsub_content = "<div class='title'>#{wiki_page.title}</div><div class='content'>#{html_content}</div>"
        content.sub!(/<wiki-title><\/wiki-title>/, wiki_space.name)
        content.sub!(/<template><\/template>/, gsub_content)
      end

      def convert_to_zip
        template_path       = Rails.root.join('app/views/wikis/template/package')
        wikis_with_content  = ListService.new(@team, current_user, @wiki_space, params).wikis(true)
        if wikis_with_content[:msg].blank?
          raise ValidationError, 'Unable to export empty document, please add content and try again'
        end

        Zip::OutputStream.write_buffer do |zio|
          Dir["#{template_path}/**/*"].each do |file|
            next if File.directory?(file)
            entry  = file.sub(template_path.to_s + '/', '')
            source = File.read(file)
            zio.put_next_entry(entry)

            if entry == 'index_with_tree.html'
              js_data = generate_html(wikis_with_content, wiki_space)
              source << js_data[:tree] if js_data&.dig(:tree)
            elsif entry == 'index.html'
              js_data = generate_html(wikis_with_content, wiki_space)
              source  = source.sub(/<wiki-title><\/wiki-title>/, wiki_space.name)
              source  = source.sub(/<template><\/template>/, js_data[:non_tree]) if js_data&.dig(:non_tree)
            end
            zio.write(source)
          end
        end.string
      end

      def get_content(list, items, options = {})
        @get_content ||= ''
        items = items.sort_by { |w| w[:order].to_i }
        items.each do |item|
          h_level = item[:parent].to_s.split('/').length + 1
          @get_content << "<h#{h_level}>#{item[:name]}</h#{h_level}>\n"
          unless item[:isParent]
            @get_content << "#{item[:content]}\n" if item[:content].present? && item[:content] != CREATE_TOKEN
            @get_content << "<hr>\n" if options[:page_break]
          end
          childs = list.select { |l| l[:pId] == item[:id] }
          get_content(list, childs, options) if childs.present?
        end
        @get_content
      end
    end
  end
end
