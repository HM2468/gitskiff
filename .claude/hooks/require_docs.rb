#!/usr/bin/env ruby
# frozen_string_literal: true

# Refuses an edit until the documents it falls under have been read in this
# session. The rule files in .claude/rules/ are the only configuration: their
# `paths:` say which files a rule covers, their "Read before editing:" line
# which documents to read first.
#
#   require_docs.rb record  # PostToolUse on Read: remembers a document
#   require_docs.rb check   # PreToolUse on Edit / Write: denies or lets pass
#   require_docs.rb reset   # SessionStart after clear / compact: forgets
require 'json'
require 'fileutils'
require 'yaml'

ROOT = ENV['CLAUDE_PROJECT_DIR'] || File.expand_path('../..', __dir__)
STATE = File.join(ROOT, 'tmp', 'claude_docs_read')

input = JSON.parse($stdin.read)
session = input.fetch('session_id').gsub(/[^\w-]/, '')
# A subagent has its own context, so it reads for itself
reader = [ session, input['agent_id'].to_s.gsub(/[^\w-]/, '') ].reject(&:empty?).join('.')
state = File.join(STATE, reader)

if ARGV[0] == 'reset'
  FileUtils.rm_f(Dir[File.join(STATE, "#{session}*")])
  exit
end

file = input.dig('tool_input', 'file_path') || input.dig('tool_input', 'notebook_path')
exit unless file && file.start_with?("#{ROOT}/")

path = file.delete_prefix("#{ROOT}/")
done = File.exist?(state) ? File.readlines(state, chomp: true) : []

if ARGV[0] == 'record'
  # Only a whole read counts
  if path.start_with?('docs/') && !input.dig('tool_input', 'offset') && !input.dig('tool_input', 'limit')
    FileUtils.mkdir_p(STATE)
    File.open(state, 'a') { |f| f.puts(path) }
  end
  exit
end

flags = File::FNM_PATHNAME | File::FNM_EXTGLOB
required = Dir[File.join(ROOT, '.claude', 'rules', '*.md')].sort.flat_map do |rule|
  text = File.read(rule, encoding: 'UTF-8')
  globs = YAML.safe_load(text[/\A---\n(.*?)\n---\n/m, 1].to_s).to_h.fetch('paths', [])
  next [] unless globs.any? { |glob| File.fnmatch?(glob, path, flags) }

  text[/^Read before editing:.*$/].to_s.scan(/`([^`]+)`/).flatten
end

missing = required.uniq - done
exit if missing.empty?

puts JSON.generate(hookSpecificOutput: {
  hookEventName: 'PreToolUse',
  permissionDecision: 'deny',
  permissionDecisionReason: "Before editing #{path}, read in full (Read tool, no offset or limit): " \
                            "#{missing.join(', ')}. Then repeat the edit."
})
