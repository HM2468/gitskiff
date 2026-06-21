# frozen_string_literal: true

module Repos
  module Wikis
    class ImportService < BaseService
      require 'zip'

      def import
        files = params[:files] || [ params[:file] ]

        Timeout.timeout(60) do
          actions = []
          files.each do |file|
            tmp_path          = file.tempfile.path
            original_filename = file.original_filename
            ext               = File.extname(original_filename)

            if (File.size(tmp_path).to_f / 2**20) > 6
              raise ValidationError, 'File Too Large, Please Upload a File Smaller Than 6M'
            end

            unless %w[.zip .html .txt .md].include?(ext)
              raise ValidationError, 'Only zip|html|txt|markdown files can be uploaded'
            end

            unless gollum_wiki.exists?
              raise ValidationError, 'Upload failed, the document has been deleted'
            end

            if ext.include?('zip')
              actions = zip_to_actions(tmp_path)
            else
              file_path    = action_file_path(original_filename)
              file_content = File.read(tmp_path)

              if detect_binary?(file_content)
                raise ValidationError, 'File format is incorrect'
              else
                file_content = '.keep' if file_content.empty?
                actions << { action: :create, file_path:, content: file_content }
              end
            end
          end

          if actions.length > 20
            raise ValidationError, 'Maximum of 20 files can be uploaded at a time'
          end

          if actions.blank?
            raise ValidationError, 'Import content is empty, please check the file'
          end

          gollum_wiki.multi_action(current_user, message: 'Upload files', actions:)
        end

        @wiki_space.update_column(:last_updated_at, Time.now) if @wiki_space.present?
      end
    end
  end
end
