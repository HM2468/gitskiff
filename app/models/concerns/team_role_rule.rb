# encoding: utf-8

module TeamRoleRule
  extend ActiveSupport::Concern

  # ---------------------------------------------------------------------------
  # Bit layout (fixed offsets across two bigint columns)
  #
  # Each general_function resource stores N local ("related to me") bits
  # followed by N global ("all team data") bits: local action i sits at
  # offset + i, its global twin at offset + N + i. repo reserves a wider
  # block (16 + 16) so repo settings can grow without shifting other
  # resources; team_setting likewise reserves 16 bits.
  #
  # permissions_1 — team content access (general_function)
  #   [0–9]   ticket        5 + 5: read, create, modify_attr, modify_main, destroy
  #   [10–19] pull_request  5 + 5: read, create, modify, merge, close
  #   [20–29] wiki          5 + 5: read, create, update, destroy, setting
  #   [30–37] sprint        4 + 4: read, create, update, destroy
  #   [38–62] reserved
  #
  # permissions_2 — repo access + team management
  #   [0–31]  repo          16 local + 16 global. Used: read, push, merge_pr,
  #                         setting, destroy, create, webhook, deploy_key,
  #                         lfs (local 0–8, global 16–24); 9–15 / 25–31
  #                         reserved for new repo settings. The first five
  #                         follow the RepoMember ladder (reader → developer
  #                         → maintainer → admin → owner); see
  #                         TeamRole#repo_access_level
  #   [32–39] member        read (resident_function), then add_member,
  #                         destroy, setting, change_role (admin_function);
  #                         37–39 reserved
  #   [40]    team          admin (hide_function) — gates every admin_function bit
  #   [41–56] team_setting  one bit per team settings scope (admin_function):
  #                         general (incl. initial branch), ticket_type,
  #                         ticket_state, ticket_priority, label, role,
  #                         template, webhook, cicd; 50–56 reserved
  #   [57–62] reserved
  # ---------------------------------------------------------------------------

  RESOURCE_OFFSETS = {
    ticket:       { col: :permissions_1, offset: 0  },
    pull_request: { col: :permissions_1, offset: 10 },
    wiki:         { col: :permissions_1, offset: 20 },
    sprint:       { col: :permissions_1, offset: 30 },

    repo:         { col: :permissions_2, offset: 0  },
    member:       { col: :permissions_2, offset: 32 },
    team:         { col: :permissions_2, offset: 40 },
    team_setting: { col: :permissions_2, offset: 41 }
  }.freeze

  RULES = {
    general_function: {
      resources: {
        repo: {
          switch: 'general.read',
          general: {
            rules: {
              read:       { value: 1 << 0 },
              push:       { value: 1 << 1 },
              merge_pr:   { value: 1 << 2 },
              setting:    { value: 1 << 3 },
              destroy:    { value: 1 << 4, rely: :setting },
              create:     { value: 1 << 5 },
              webhook:    { value: 1 << 6 },
              deploy_key: { value: 1 << 7 },
              lfs:        { value: 1 << 8 }
              # 1 << 9 .. 1 << 15 reserved
            }
          },
          global: {
            rules: {
              read:       { value: 1 << 16 },
              push:       { value: 1 << 17, rely: :read },
              merge_pr:   { value: 1 << 18, rely: :read },
              setting:    { value: 1 << 19, rely: :read },
              destroy:    { value: 1 << 20, rely: [ :read, :setting ] },
              create:     { value: 1 << 21 },
              webhook:    { value: 1 << 22, rely: :read },
              deploy_key: { value: 1 << 23, rely: :read },
              lfs:        { value: 1 << 24, rely: :read }
              # 1 << 25 .. 1 << 31 reserved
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
            # 0b100000 .. 0b10000000 reserved
          }
        },
        team_setting: {
          rules: {
            general:         { value: 0b000001 },
            ticket_type:     { value: 0b000010 },
            ticket_state:    { value: 0b000100 },
            ticket_priority: { value: 0b001000 },
            label:           { value: 0b010000 },
            role:            { value: 0b0100000 },
            template:        { value: 0b1000000 },
            webhook:         { value: 0b10000000 },
            cicd:            { value: 1 << 8 }
            # 1 << 9 .. 1 << 15 reserved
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
