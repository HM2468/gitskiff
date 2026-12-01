module Gitskiff
  module Markdown
    extend self

    def switch_checkbox_status(markdown, target_sep)
      current_seq = 0
      target_sep = target_sep.to_i
      new_markdown = ''

      markdown.each_line do |content|
        index = content.rindex(Gitskiff::Regex::MARKDOWN_TASK_ITEM)

        if index.present?
          if current_seq == target_sep
            index += 3
            content[index] = content[index] == ' ' ? 'x' : ' '
          end
          current_seq += 1
        end

        new_markdown += content
      end

      new_markdown
    end
  end
end
