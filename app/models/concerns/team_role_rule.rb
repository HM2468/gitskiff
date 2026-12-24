# encoding: utf-8

module TeamRoleRule
  extend ActiveSupport::Concern

  # ---------------------------------------------------------------------------
  # Bit layout (fixed offsets across two bigint columns)
  #
  # Each general_function resource stores N local ("related to me") bits
  # followed by N global ("all team data") bits: local action i sits at
  # offset + i, its global twin at offset + N + i. team_setting reserves 16
  # bits so team settings can grow without shifting other resources.
  #
  # permissions_1 — team content access (general_function)
  #   [0–9]   ticket        5 + 5: read, create, modify_attr, modify_main, destroy
  #   [10–19] reserved      formerly pull_request 5 + 5 — never read again:
  #                         pull request actions follow the repo access level
  #                         (RepoConcerns::PullRequest)
  #   [20–29] kb            5 + 5: read, create, update, destroy, setting
  #                         (the team knowledge base; named `wiki` until the
  #                         KbEntry / KbEntryPermission rename)
  #   [30–37] sprint        4 + 4: read, create, update, destroy
  #   [38–62] reserved
  #
  # permissions_2 — team management
  #   [0–31]  reserved      formerly repo 16 + 16 — never read again: a team
  #                         role holds one repository role as a whole
  #                         (team_roles.repo_access_level, one RepoMember level)
  #                         and every repository gate follows that level; see
  #                         TeamRole#repo_access_level and docs/repo_permissions.md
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
    kb:           { col: :permissions_1, offset: 20 },
    sprint:       { col: :permissions_1, offset: 30 },

    # Retired: permissions_2[0–31] held the per-action repository bits until
    # the repository role ladder (team_roles.repo_access_level) replaced them.
    # Kept so the offset is not handed out again.
    repo:         { col: :permissions_2, offset: 0, retired: true },
    member:       { col: :permissions_2, offset: 32 },
    team:         { col: :permissions_2, offset: 40 },
    team_setting: { col: :permissions_2, offset: 41 }
  }.freeze

  RULES = {
    general_function: {
      resources: {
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
        kb: {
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

  # Locale key of a resource's labels in the permission matrix
  # (teams.settings.roles.resources / .actions). The knowledge base is the
  # `kb` resource in the bit layout and in the generated TeamPolicy methods;
  # its labels live under the interface's own word for it.
  LABEL_KEYS = { kb: 'knowledge_base' }.freeze

  def self.label_key(resource)
    LABEL_KEYS.fetch(resource.to_sym, resource)
  end
end
