# encoding: utf-8

module TeamRoleRule
  extend ActiveSupport::Concern

  # ---------------------------------------------------------------------------
  # Bit layout (fixed offsets across two bigint columns)
  #
  # Each general_function resource stores N local ("related to me") bits
  # followed by N global ("all team data") bits: local action i sits at
  # offset + i, its global twin at offset + N + i.
  #
  # permissions_1 — team access (general_function)
  #   [0–11]  repo          6 local + 6 global: read, push, merge_pr, setting,
  #                         destroy, create. The first five follow the
  #                         RepoMember ladder (reader → developer → maintainer
  #                         → admin → owner); see TeamRole#repo_access_level
  #   [12–21] ticket        5 + 5: read, create, modify_attr, modify_main, destroy
  #   [22–31] pull_request  5 + 5: read, create, modify, merge, close
  #   [32–41] wiki          5 + 5: read, create, update, destroy, setting
  #   [42–49] sprint        4 + 4: read, create, update, destroy
  #   [50–62] reserved
  #
  # permissions_2 — team management
  #   [0–4]   member        read (resident_function), then add_member,
  #                         destroy, setting, change_role (admin_function)
  #   [5]     team          admin (hide_function) — gates every admin_function bit
  #   [6–62]  reserved
  # ---------------------------------------------------------------------------

  RESOURCE_OFFSETS = {
    repo:         { col: :permissions_1, offset: 0  },
    ticket:       { col: :permissions_1, offset: 12 },
    pull_request: { col: :permissions_1, offset: 22 },
    wiki:         { col: :permissions_1, offset: 32 },
    sprint:       { col: :permissions_1, offset: 42 },

    member:       { col: :permissions_2, offset: 0 },
    team:         { col: :permissions_2, offset: 5 }
  }.freeze

  RULES = {
    general_function: {
      resources: {
        repo: {
          switch: 'general.read',
          general: {
            rules: {
              read:     { value: 0b000001 },
              push:     { value: 0b000010 },
              merge_pr: { value: 0b000100 },
              setting:  { value: 0b001000 },
              destroy:  { value: 0b010000, rely: :setting },
              create:   { value: 0b100000 }
            }
          },
          global: {
            rules: {
              read:     { value: 0b000001000000 },
              push:     { value: 0b000010000000, rely: :read },
              merge_pr: { value: 0b000100000000, rely: :read },
              setting:  { value: 0b001000000000, rely: :read },
              destroy:  { value: 0b010000000000, rely: [ :read, :setting ] },
              create:   { value: 0b100000000000 }
            }
          }
        },
        ticket: {
          switch: 'general.read',
          general: {
            rules: {
              read:        { value: 0b00001 },
              create:      { value: 0b00010 },
              modify_attr: { value: 0b00100 },
              modify_main: { value: 0b01000 },
              destroy:     { value: 0b10000 }
            }
          },
          global: {
            rules: {
              read:        { value: 0b0000100000 },
              create:      { value: 0b0001000000 },
              modify_attr: { value: 0b0010000000, rely: :read },
              modify_main: { value: 0b0100000000, rely: :read },
              destroy:     { value: 0b1000000000, rely: :read }
            }
          }
        },
        pull_request: {
          switch: 'general.read',
          general: {
            rules: {
              read:   { value: 0b00001 },
              create: { value: 0b00010 },
              modify: { value: 0b00100, rely: :read },
              merge:  { value: 0b01000, rely: :read },
              close:  { value: 0b10000, rely: :read }
            }
          },
          global: {
            rules: {
              read:   { value: 0b0000100000 },
              create: { value: 0b0001000000 },
              modify: { value: 0b0010000000, rely: :read },
              merge:  { value: 0b0100000000, rely: :read },
              close:  { value: 0b1000000000, rely: :read }
            }
          }
        },
        wiki: {
          switch: 'general.read',
          general: {
            rules: {
              read:    { value: 0b00001 },
              create:  { value: 0b00010 },
              update:  { value: 0b00100 },
              destroy: { value: 0b01000 },
              setting: { value: 0b10000 }
            }
          },
          global: {
            rules: {
              read:    { value: 0b0000100000 },
              create:  { value: 0b0001000000 },
              update:  { value: 0b0010000000, rely: :read },
              destroy: { value: 0b0100000000, rely: :read },
              setting: { value: 0b1000000000, rely: :read }
            }
          }
        },
        sprint: {
          switch: 'general.read',
          general: {
            rules: {
              read:    { value: 0b0001 },
              create:  { value: 0b0010 },
              update:  { value: 0b0100, rely: :read },
              destroy: { value: 0b1000, rely: :read }
            }
          },
          global: {
            rules: {
              read:    { value: 0b00010000 },
              create:  { value: 0b00100000 },
              update:  { value: 0b01000000, rely: :read },
              destroy: { value: 0b10000000, rely: :read }
            }
          }
        }
      }
    },
    resident_function: {
      resources: {
        member: { rules: { read: { value: 0b00001 } } }
      }
    },
    admin_function: {
      resources: {
        member: {
          rules: {
            add_member:  { value: 0b00010 },
            destroy:     { value: 0b00100 },
            setting:     { value: 0b01000 },
            change_role: { value: 0b10000 }
          }
        }
      }
    },
    hide_function: {
      resources: {
        team: { rules: { admin: { value: 0b1 } } }
      }
    }
  }.freeze

  # Returns [col_name, offset] for a given resource symbol.
  def self.column_and_offset_for(resource)
    entry = RESOURCE_OFFSETS[resource.to_sym]
    raise ArgumentError, "Unknown resource: #{resource}" unless entry
    [ entry[:col], entry[:offset] ]
  end
end
