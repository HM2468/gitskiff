# frozen_string_literal: true

# Moves lfsd's object links from the owner/repo path — how repositories were
# keyed before they were keyed by id — onto repository ids. Run it once in
# the Rails app after lfsd was upgraded; a fresh installation has nothing to
# migrate and says so. Nothing runs by itself: lfsd prepares its table at
# startup and logs a reminder until this task finalized the column.
#
#   bin/rails lfsd:backfill
#
#   DRY_RUN=1                         print the plan and change nothing
#   LFS_BACKFILL_MAP=owner/repo=id,…  manual map for names that resolve to no
#                                     repository (a renamed team or repository
#                                     that recorded no path history)
#   PRUNE=1                           also unlink repository ids that no longer
#                                     exist in this Rails app
#   FINALIZE=1                        drop the legacy column once every link
#                                     has its id
namespace :lfsd do
  desc 'Move legacy owner/repo LFS links to repository ids (run once after upgrading lfsd)'
  task backfill: :environment do
    Lfsd::BackfillService.new(
      manual_map: Lfsd::BackfillService.parse_map(ENV['LFS_BACKFILL_MAP']),
      dry_run: ENV['DRY_RUN'] == '1',
      prune: ENV['PRUNE'] == '1',
      finalize: ENV['FINALIZE'] == '1'
    ).call
  rescue ArgumentError => e
    abort e.message
  end
end
