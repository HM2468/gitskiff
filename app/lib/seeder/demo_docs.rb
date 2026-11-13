# frozen_string_literal: true

module Seeder
  # Explicit demo-video preparation, separate from the quiet install seeds.
  # Never resets the database, overwrites edited docs or marks inbox rows unread.
  class DemoDocs
    LOCK_ID = 0x64656d6f646f63

    def run!
      @team = Team.find_by!(path: 'demo-team')
      @alice = User.find_by!(username: 'demo-alice')
      @reviewers = User.where(username: %w[demo-bob demo-carol demo-dave]).order(:username).to_a
      raise 'Seed all three demo reviewers first' unless @reviewers.size == 3
      raise 'Alice must be able to create team documents' unless TeamPolicy.new(@alice, @team).global_create_wiki?

      connection = ActiveRecord::Base.connection
      raise 'Another docs import is running' unless connection.get_advisory_lock(LOCK_ID)

      jobs = [EventBus::FanoutJob, Dispatcher::DeliveryJob]
      previous_adapters = jobs.to_h { |job| [job, job.queue_adapter] }
      # These KB events only deliver to the database. Inline execution uses the
      # current registry and makes the inbox ready without restarting Sidekiq.
      jobs.each { |job| job.queue_adapter = :inline }
      begin
        root = folder('gitskiff-docs', 0)
        count = 0
        @seen_names = Set.new
        imported = {}
        Rails.root.join('docs').glob('**/*').select(&:file?).sort.each do |file|
          relative = file.relative_path_from(Rails.root.join('docs'))
          parent = relative.each_filename.to_a[0...-1].reduce(root) { |dir, name| folder(name, dir.id) }
          entry = document(file, parent)
          imported[relative.to_s] = entry
          review(entry, relative.to_s)
          count += 1
          puts "    imported #{relative}"
        end
        seed_tickets(imported)
        puts "==> #{count} documents ready under demo-team/gitskiff-docs (author: Alice)"
        puts "==> Alice inbox: #{NotifyDelivery.database_inbox(@alice).inbox_mentions.count} mention threads"
      ensure
        previous_adapters.each { |job, adapter| job.queue_adapter = adapter }
        connection.release_advisory_lock(LOCK_ID)
      end
    end

    private

    def seed_tickets(imported)
      subjects = {
        'architecture.md' => 'Review the system architecture walkthrough',
        'development.md' => 'Validate the new developer onboarding steps',
        'deployment.md' => 'Prepare the deployment readiness checklist',
        'repo_permissions.md' => 'Review repository access examples',
        'ticket_system.md' => 'Document our sprint planning workflow',
        'api_design.md' => 'Add practical examples to the API guide'
      }
      type = @team.ticket_types.find_by!(type_name: 'chore')
      subjects.each_with_index do |(source, title), index|
        next if @team.tickets.any? { |ticket| ticket.title == title }
        entry = imported.fetch(source)
        phase = index.even? ? 'open' : 'progressing'
        ticket = @team.tickets.new(
          title:, ticket_type: type, state_id: type.ticket_states.find_by!(phase:).id,
          assignee_id: @alice.id, priority_id: index.even? ? 2 : 3,
          sprint_id: @team.sprints.find_by(title: 'Demo sprint')&.id,
          description: "Review [#{source}](/#{@team.path}/kb/docs/#{entry.id}) and capture the agreed improvements.\n\n" \
                       "- Check that the examples match our current setup.\n- Address the questions in the document discussion.\n- Share the final guide with the team.",
          skip_notify: true
        )
        ticket.author = @reviewers[index % @reviewers.size]
        ticket.updated_by = ticket.author
        ticket.save!
      end
      puts '==> 6 documentation review tickets ready (assigned to Alice; no email/webhook)'
    end

    def folder(name, parent_id)
      @team.wiki_entries.without_deleted.folders.find_by(name:, parent_id:) ||
        KnowledgeBases::EntryService.new(@team, @alice).create_folder(name:, parent_id:)
    end

    def document(file, parent)
      # The same basename occurs in schemas/ and paths/. A stable source-path
      # digest gives each document its own Git subdirectory, even on retries.
      source = file.relative_path_from(Rails.root.join('docs')).to_s
      space_path = "gitskiff-docs-#{Digest::SHA256.hexdigest(source).first(24)}"
      name = file.basename.to_s
      name = "#{name} — #{File.dirname(source).tr('/', '-')}" if @seen_names.include?(name)
      @seen_names << file.basename.to_s
      entry = @team.wiki_entries.without_deleted.spaces.find_by(name:, parent_id: parent.id)
      # Adopt an unsaved entry left by a failed first attempt.
      if entry.nil? && name != file.basename.to_s
        unsaved = @team.wiki_entries.without_deleted.spaces.find_by(name: file.basename.to_s, parent_id: parent.id)
        if unsaved && !unsaved.target.wiki_nodes.where(node_type: 'file').exists?
          unsaved.update!(name:)
          unsaved.target.update!(name:)
          entry = unsaved
        end
      end
      unless entry
        if ENV['DEMO_BROWSER_STATE'].present?
          # The team's already-seeded KB repo exists. Initialize the metadata
          # with an explicit stable path; the server writes its first content.
          raise 'Seed the team knowledge base first' unless @team.knowledge_base
          entry = WikiSpace.init_for_team_kb(@team, name:, path: space_path,
                                           creator: @alice, parent_id: parent.id).reload.wiki_entry
        else
          entry = KnowledgeBases::SpaceService.new(@team, @alice).create_space!(name:, parent_id: parent.id).reload.wiki_entry
        end
      end
      raise "Existing document #{entry.name} is not Alice's; refusing to change its author" unless entry.creator_id == @alice.id
      service = KnowledgeBases::DocService.new(@team, @alice)
      unless entry.target.wiki_nodes.where(node_type: 'file').exists?
        entry.target.update!(path: space_path, space_path: "docs/#{space_path}") if ENV['DEMO_BROWSER_STATE'].present?
        content = file.read(encoding: 'UTF-8')
        # Keep non-Markdown source readable without interpreting YAML as prose.
        content = "\n```#{file.extname.delete_prefix('.')}\n#{content}\n```\n" unless file.extname == '.md'
        if ENV['DEMO_BROWSER_STATE'].present?
          web_request(:put, "/#{@team.path}/kb/docs/#{entry.id}", content:)
        else
          service.update(entry, content:)
        end
      end
      entry
    end

    # Optional local web backend uses an existing dedicated Alice browser
    # session. Git hooks run with the running server's normal configuration;
    # the task never needs to read or copy its environment or service secrets.
    def web_request(method, path, params)
      require 'net/http'
      base = URI(ENV.fetch('DEMO_IMPORT_URL', 'http://gitskiff.test'))
      raise 'Demo import URL must be local HTTP' unless base.scheme == 'http' && %w[gitskiff.test localhost 127.0.0.1].include?(base.host)
      unless @cookie
        state = JSON.parse(File.read(ENV.fetch('DEMO_BROWSER_STATE')))
        cookies = state.fetch('cookies').select { |cookie| cookie['domain'].delete_prefix('.') == base.host }
        @cookie = cookies.map { |cookie| "#{cookie.fetch('name')}=#{cookie.fetch('value')}" }.join('; ')
        request = Net::HTTP::Get.new("/#{@alice.username}/home")
        request['Cookie'] = @cookie
        response = Net::HTTP.start(base.host, base.port, nil) { |http| http.request(request) }
        raise 'Alice recording session has expired; log in first' unless response.code == '200'
        update_cookies(response)
        @csrf = Nokogiri::HTML(response.body).at_css('meta[name="csrf-token"]')&.[]('content')
        raise 'Missing session CSRF token' if @csrf.blank?
      end
      klass = method == :post ? Net::HTTP::Post : Net::HTTP::Put
      request = klass.new(path)
      request['Cookie'] = @cookie
      request['X-CSRF-Token'] = @csrf
      request['Content-Type'] = 'application/json'
      request['Accept'] = 'application/json'
      request.body = params.to_json
      response = Net::HTTP.start(base.host, base.port, nil, read_timeout: 120) { |http| http.request(request) }
      raise "Document web write failed: HTTP #{response.code}" unless response.code.start_with?('2')
      update_cookies(response)
      JSON.parse(response.body)
    end

    def update_cookies(response)
      values = @cookie.split('; ').to_h { |pair| pair.split('=', 2) }
      Array(response.get_fields('set-cookie')).each do |header|
        name, value = header.split(';', 2).first.split('=', 2)
        values[name] = value
      end
      @cookie = values.map { |name, value| "#{name}=#{value}" }.join('; ')
    end

    def review(entry, path)
      index = Digest::SHA256.hexdigest(path).to_i(16) % @reviewers.size
      reviewer = @reviewers[index % @reviewers.size]
      raise "#{reviewer.username} cannot read #{path}" unless entry.can_read?(reviewer)
      notes = [
        "@demo-alice I reviewed `#{path}`. The overview is clear; could you add a short example for new team members?",
        "Thanks @demo-alice for documenting `#{path}`. I checked the steps against our setup. Can we link this from the onboarding guide?",
        "@demo-alice this is useful context for our next sprint. Could you confirm the troubleshooting notes in `#{path}` before we share it?"
      ]
      body = notes[index % notes.size]
      comment = entry.comments.find_by(author_id: @reviewers.map(&:id), body: notes) ||
                entry.comments.create!(author: reviewer, body:)
      # An interrupted after_commit can leave the comment and event persisted.
      # Finish that event rather than creating a second comment/notification.
      event = NotifyEvent.find_by(event_key: 'kb.comment_created', subject: comment)
      EventBus::Fanout.call(event.id) if event && !event.completed?
      ids = comment.notifiable_mention_ids
      comment.update_column(:mention_notified_user_ids, comment.mention_notified_user_ids | ids) if ids.any?
    end
  end
end
