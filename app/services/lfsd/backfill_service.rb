# frozen_string_literal: true

module Lfsd
  # Moves lfsd's object links from the owner/repo path they were keyed by
  # before repositories were keyed by id onto the repository ids — what
  # `bin/rails lfsd:backfill` runs once after lfsd was upgraded. Every
  # remaining legacy name is resolved to a repository (by its current path
  # or a recorded path history, then by a manual map — a renamed team or
  # repository that recorded no history resolves to nothing), and the map
  # goes to lfsd in one call: one transaction, in place, so no object
  # passes through repo_count = 0 where the janitor would delete it. The
  # loop repeats until nothing resolves any more; then the repository ids
  # that no longer exist here are reported (and unlinked with prune — a
  # repository deleted between the upgrade and this task left its legacy
  # rows to be moved onto its dead id) and the legacy column is dropped
  # (with finalize). Idempotent: a name already moved is no longer reported.
  # Prints what it does and returns a summary Hash; a dry run prints the
  # same report and changes nothing.
  class BackfillService
    # "owner/repo=id,…" → { 'owner/repo' => id }. Names are lowercased, as
    # lfsd stored them. Raises ArgumentError for an entry of another shape.
    def self.parse_map(raw)
      raw.to_s.split(',').map(&:strip).reject(&:empty?).each_with_object({}) do |entry, map|
        name, id, extra = entry.split('=', 3)
        rid = extra ? nil : Integer(id.to_s, exception: false)
        raise ArgumentError, "invalid LFS_BACKFILL_MAP entry #{entry.inspect} (expected owner/repo=id)" if name.blank? || rid.nil?

        map[name.downcase] = rid
      end
    end

    def initialize(client: Client.new, manual_map: {}, dry_run: false, prune: false, finalize: false, output: $stdout)
      @client     = client
      @manual_map = manual_map.transform_keys(&:downcase)
      @dry_run    = dry_run
      @prune      = prune
      @finalize   = finalize
      @output     = output
    end

    def call
      state = @client.repo_links
      links = legacy_links(state)
      puts "==> lfsd legacy links: #{state['legacy_links']} row(s) under #{links.size} name(s)"
      puts '==> nothing to migrate: lfsd has no legacy column' unless state['legacy_column']

      plan = plan_for(links)
      report(links, plan)

      summary = {
        legacy_column: state['legacy_column'],
        moved: 0, duplicates: 0, recounted: 0,
        unresolved: plan.reject { |_, rid| rid }.keys,
        orphans: [], pruned: 0, finalized: false
      }
      return report_orphans(state, summary) if @dry_run

      until (map = plan.compact).empty?
        result = @client.backfill(map)
        if result['skipped']
          # Someone else finalized meanwhile: nothing is left to move
          plan = {}
          break
        end

        puts "==> moved #{result['moved']}, duplicates #{result['duplicates']}, recounted #{result['recounted']}"
        summary[:moved]      += result['moved']
        summary[:duplicates] += result['duplicates']
        summary[:recounted]  += result['recounted']

        state = @client.repo_links
        plan = plan_for(legacy_links(state))
      end
      summary[:unresolved] = plan.reject { |_, rid| rid }.keys

      report_orphans(state, summary)

      if @finalize && state['legacy_column']
        remaining = legacy_links(state).size
        if remaining.positive?
          puts "==> not finalized: #{remaining} name(s) unresolved"
        else
          result = @client.finalize
          summary[:finalized] = result['dropped']
          puts(result['dropped'] ? '==> legacy column dropped' : "==> not finalized: #{result['reason']}")
        end
      end
      summary
    end

    private

    # The names still keyed by path, with their link counts.
    def legacy_links(state)
      state['unresolved'].to_h { |entry| [ entry['repo_name'], entry['links'] ] }
    end

    # name => repository id: the repository found by the name itself, else
    # the manual map, else nil.
    def plan_for(links)
      links.to_h { |name, _count| [ name, Repo.find_with_namespace(name)&.id || @manual_map[name.downcase] ] }
    end

    def report(links, plan)
      unresolved = []
      plan.each do |name, rid|
        if rid
          repo = Repo.find_by(id: rid)
          puts "==> #{name} (#{links[name]} links): repository ##{rid}#{repo ? " (#{repo.path_with_namespace})" : ', which no longer exists'}"
        else
          puts "==> #{name} (#{links[name]} links): no repository by this name or its path history#{candidates(name)}"
          unresolved << name
        end
      end
      return if unresolved.empty?

      puts "==> #{unresolved.size} name(s) unresolved — map #{unresolved.one? ? 'it' : 'them'} by hand:"
      puts "    LFS_BACKFILL_MAP=#{unresolved.map { |name| "#{name}=<repo id>" }.join(',')} bin/rails lfsd:backfill"
    end

    # Repositories whose path alone matches the legacy name — a renamed
    # namespace keeps the repository's own path, so the id shows up here.
    def candidates(name)
      matches = Repo.where(path: name.split('/').last).order(:id).map { |repo| "##{repo.id} #{repo.path_with_namespace}" }
      matches.empty? ? '' : " — repositories with this path: #{matches.join(', ')}"
    end

    # Repository ids lfsd has links for that no longer exist here; with
    # prune (never in a dry run) their links are removed — the janitor then
    # deletes the objects no other repository has.
    def report_orphans(state, summary)
      orphan_ids(state).each do |rid, links|
        if @prune && !@dry_run
          puts "==> unlinked repository ##{rid}: #{@client.unlink_repo(rid)} link(s)"
          summary[:pruned] += 1
        else
          puts "==> WARNING: repository ##{rid} (#{links} links) no longer exists here — rerun with PRUNE=1 to remove its links"
        end
      end
      summary[:orphans] = orphan_ids(state).keys
      summary
    end

    # Repository ids lfsd has links for that no longer exist here, with
    # their link counts.
    def orphan_ids(state)
      ids = state['repos'].to_h { |entry| [ entry['repo_id'], entry['links'] ] }
      return {} if ids.empty?

      ids.except(*Repo.where(id: ids.keys).pluck(:id))
    end

    def puts(message)
      @output.puts(message)
    end
  end
end
