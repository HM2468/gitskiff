# encoding: utf-8

module Wikis
  class ImportService < Service::Base
    require 'zip'

    def import
      files = params[:files] || [ params[:file] ]

      Timeout.timeout(60) do
        actions = []
        files.each do |file|
          tmp_path = file.tempfile.path
          original_filename = file.original_filename
          ext = File.extname(original_filename)
          if (File.size(tmp_path).to_f / 2**20) > 6
            raise ValidationError, 'File Too Large, Please Upload a File Smaller Than 6M'

          end

          unless %W[.zip .html .txt .md].include?(ext)
            raise ValidationError.new('Only zip|html|txt|markdown files can be uploaded')
          end

          unless gollum_wiki.exists?
            raise ValidationError, 'Upload failed, the document has been deleted'

          end
          if ext.include?('zip')
            actions = zip_to_actions(tmp_path)
          else
            file_path = action_file_path(original_filename)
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
      # refresh redis key
      @wiki_info.update_column(:last_updated_at, Time.current) if @wiki_info.present?
    end
  end
end
