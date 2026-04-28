# encoding: utf-8

module TeamRoleRule
  extend ActiveSupport::Concern

  RULES = {
      general_function: {
          resources: {
              ticket: {
                  switch: 'general.read',
                  general: {
                      rules: {
                          read: {
                              value: 0b00001
                          },
                          create: {
                              value: 0b00010
                          },
                          modify_attr: {
                              value: 0b00100
                          },
                          modify_main: {
                              value: 0b01000
                          },
                          destroy: {
                              value: 0b10000
                          }
                      }
                  },
                  global: {
                      rules: {
                          read: {
                              value: 0b0000100000
                          },
                          create: {
                              value: 0b0001000000
                          },
                          modify_attr: {
                              value: 0b0010000000,
                              rely: :read
                          },
                          modify_main: {
                              value: 0b0100000000,
                              rely: :read
                          },
                          destroy: {
                              value: 0b1000000000,
                              rely: :read
                          }
                      }
                  }
              },
              project: {
                  switch: 'general.read',
                  general: {
                      rules: {
                          read: {
                              value: 0b0001
                          },
                          create: {
                              value: 0b0010
                          },
                          destroy: {
                              value: 0b0100
                          },
                          setting: {
                              value: 0b1000
                          }
                      }
                  },
                  global: {
                      rules: {
                          read: {
                              value: 0b00010000
                          },
                          create: {
                              value: 0b00100000
                          },
                          destroy: {
                              value: 0b01000000,
                              rely: :read
                          },
                          setting: {
                              value: 0b10000000,
                              rely: :read
                          }
                      }
                  }
              },
              repo: {
                  switch: 'general.read',
                  general: {
                      rules: {
                          read: {
                              value: 0b0000001
                          },
                          create: {
                              value: 0b0000010
                          },
                          destroy: {
                              value: 0b0000100,
                              rely: :setting
                          },
                          pull: {
                              value: 0b0010000
                          },
                          push: {
                              value: 0b0100000
                          },
                          #   open_source: {
                          #       value: 0b1000000,
                          #       rely: :setting
                          #   },
                          merge_pr: {
                              value: 0b10000000000000000
                          },
                          setting: {
                            value: 0b0001000
                          }
                      }
                  },
                  global: {
                      rules: {
                          read: {
                              value: 0b0000000100000000
                          },
                          create: {
                              value: 0b0000001000000000
                          },
                          destroy: {
                              value: 0b0000010000000000,
                              rely: [ :read, :setting ]
                          },
                          pull: {
                              value: 0b0001000000000000,
                              rely: :read
                          },
                          push: {
                              value: 0b0010000000000000,
                              rely: :read
                          },
                          open_source: {
                              value: 0b0100000000000000,
                              rely: [ :read, :setting ]
                          },
                          read_internal_source: {
                              value: 0b1000000000000000
                          },
                          merge_pr: {
                              value: 0b100000000000000000,
                              rely: :read
                          },
                          setting: {
                            value: 0b0000100000000000,
                            rely: :read
                          }
                      }
                  }
              },
              doc: {
                  switch: 'general.read',
                  general: {
                      rules: {
                          read: {
                              value: 0b00001
                          },
                          create: {
                              value: 0b00010
                          },
                          update: {
                              value: 0b00100
                          },
                          destroy: {
                              value: 0b01000
                          },
                          setting: {
                              value: 0b10000
                          }
                      }
                  },
                  global: {
                      rules: {
                          read: {
                              value: 0b0000100000
                          },
                          create: {
                              value: 0b0001000000
                          },
                          update: {
                              value: 0b0010000000,
                              rely: :read
                          },
                          destroy: {
                              value: 0b0100000000,
                              rely: :read
                          },
                          setting: {
                              value: 0b1000000000,
                              rely: :read
                          }
                      }
                  }
              },

              ip_restrictions: {
                switch: 'general.read',
                general: {
                    rules: {
                      read: {
                        value: 0b00001
                      },
                      read_project: {
                        value: 0b00010
                      },
                      update_project: {
                        value: 0b00100
                      },
                      read_repo: {
                        value: 0b01000
                      },
                      update_repo: {
                        value: 0b10000
                      }
                    }
                },
                global: {
                    rules: {
                      read: {
                        value: 0
                      },
                      read_project: {
                        value: 0
                      },
                      update_project: {
                        value: 0
                      },
                      read_repo: {
                        value: 0
                      },
                      update_repo: {
                        value: 0
                      }
                    }
                }
              }
          }
      },
      resident_function: {
        resources: {
          member: {
            rules: {
              read: {
                value: 0b000001
              }
            }
          },
          statistic: {
            rules: {
              read: {
                value: 0b000001
              }
            }
          },
          access: {
            rules: {
              read: {
                value: 0b000001
              }
            }
          }
        }
      },
      admin_function: {
          resources: {
              member: {
                  rules: {
                      add_member: {
                          value: 0b000010
                      },
                      add_other_team_member: {
                          value: 0b10000000
                      },
                      destroy: {
                          value: 0b000100
                      },
                      setting: {
                          value: 0b001000
                      },
                      create_group: {
                          value: 0b010000
                      },
                      manage_group: {
                          value: 0b100000
                      },
                      change_role: {
                          value: 0b1000000
                      }
                  }
              },
              log: {
                  rules: {
                      read: {
                          value: 0b01
                      }
                  }
              },
              emergency_log: {
                  rules: {
                      read: {
                          value: 0b01
                      }
                  }
              },
              git_lfs: {
                  rules: {
                      read: {
                          value: 0b01
                      }
                  }
              },
              order: {
                  rules: {
                      read: {
                          value: 0b01
                      },
                      setting: {
                          value: 0b10,
                          rely: :read
                      }
                  }
              },
              hook: {
                  rules: {
                      read: {
                          value: 0b01
                      },
                      setting: {
                          value: 0b10,
                          rely: :read
                      }
                  }
              },
              key: {
                  rules: {
                      read: {
                          value: 0b01
                      },
                      setting: {
                          value: 0b10,
                          rely: :read
                      }
                  }
              },
              ticket_type_status: {
                  rules: {
                    read: {
                        value: 0b01
                    },
                    setting: {
                        value: 0b10,
                        rely: :read
                    }
                  }
              },
              automation: {
                  rules: {
                      read: { value: 0b01 },
                      setting: { value: 0b10 }
                  }
              },
              label_manage: {
                  rules: {
                    read: {
                        value: 0b01
                    },
                    setting: {
                        value: 0b10,
                        rely: :read
                    }
                  }
              },
              project_config: {
                rules: {
                  read: {
                    value: 0b01
                  },
                  setting: {
                    value: 0b10,
                    rely: :read
                  }
                }
              },
              info: {
                  rules: {
                    read: {
                        value: 0b01
                    },
                    setting: {
                        value: 0b10,
                        rely: :read
                    }
                  }
              },
              role: {
                  rules: {
                      read: {
                          value: 0b001
                      },
                      setting: {
                          value: 0b010,
                          rely: :read
                      },
                      export: {
                        value: 0b100,
                        rely: :read
                      }
                  }
              },
              emergency: {
                  rules: {
                      read: {
                          value: 0b01
                      },
                      setting: {
                          value: 0b10,
                          rely: :read
                      }
                  }
              },
              security: {
                  rules: {
                      read: {
                          value: 0b01
                      },
                      setting: {
                          value: 0b10,
                          rely: :read
                      }
                  }
              },
              notice: {
                  rules: {
                      read: {
                          value: 0b01
                      },
                      create: {
                          value: 0b10
                      }
                  }
              },
              message: {
                  rules: {
                      read: {
                          value: 0b01
                      },
                      create: {
                          value: 0b10
                      }
                  }
              }
          }
      },
      hide_function: {
          resources: {
              team: {
                  rules: {
                      admin: {
                          value: 0b01
                      }
                  }
              }
          }
      }
  }.freeze
end
