module OperateLogs
  module ActionCode
    # Ticket action codes (1000-1099)

    TICKET_CREATE                  = 1000

    # scalar attribute changes
    TICKET_SET_TOP_LEVEL           = 1001
    TICKET_CHANGE_TOP_LEVEL        = 1002
    TICKET_SET_BRANCH              = 1003
    TICKET_CHANGE_BRANCH           = 1004
    TICKET_SET_PLAN_STARTED_AT     = 1005
    TICKET_CHANGE_PLAN_STARTED_AT  = 1006
    TICKET_SET_DEADLINE            = 1007
    TICKET_CHANGE_DEADLINE         = 1008
    TICKET_CHANGE_TITLE            = 1009
    TICKET_CHANGE_DESCRIPTION      = 1010
    TICKET_SET_STARTED_AT          = 1011
    TICKET_CHANGE_STARTED_AT       = 1012
    TICKET_SET_FINISHED_AT         = 1013
    TICKET_CHANGE_FINISHED_AT      = 1014

    # belongs_to association changes
    TICKET_SET_ASSIGNEE            = 1015
    TICKET_CHANGE_ASSIGNEE         = 1016
    TICKET_CHANGE_STATE            = 1017
    TICKET_CHANGE_TYPE             = 1018
    TICKET_SET_REPO                = 1019
    TICKET_CHANGE_REPO             = 1020
    TICKET_SET_SPRINT              = 1021
    TICKET_CHANGE_SPRINT           = 1022
    TICKET_SET_PRIORITY            = 1023
    TICKET_CHANGE_PRIORITY         = 1024
    TICKET_SET_PARENT              = 1025
    TICKET_CHANGE_PARENT           = 1026

    # many-to-many / has_many changes
    TICKET_ADD_LABEL               = 1027
    TICKET_REMOVE_LABEL            = 1028
    TICKET_LINK_PR                 = 1029
    TICKET_UNLINK_PR               = 1030
    TICKET_ADD_COLLABORATOR        = 1031
    TICKET_REMOVE_COLLABORATOR     = 1032
    TICKET_LINK_COMMIT             = 1033
    TICKET_LINK_TICKET             = 1034
    TICKET_UNLINK_TICKET           = 1035
    TICKET_CHANGE_LINK_TICKET      = 1036
    TICKET_UPLOAD_ATTACH           = 1037
    TICKET_DELETE_ATTACH           = 1038
    # 1039 / 1040 were the ticket ↔ knowledge base document link, removed with its table

    # copy / lifecycle
    TICKET_COPY                    = 1041
    TICKET_COPIED                  = 1042
    TICKET_MOVE_TO_TRASH           = 1043
    TICKET_RECOVER                 = 1044

    # custom field changes
    TICKET_SET_CUSTOM_VALUE        = 1045
    TICKET_CHANGE_CUSTOM_VALUE     = 1046
    TICKET_ADD_CUSTOM_OPTION       = 1047
    TICKET_REMOVE_CUSTOM_OPTION    = 1048
    TICKET_CHANGE_CUSTOM_MULTILINE = 1049

    # PullRequest action codes (2000-2999)

    # PR lifecycle
    PR_CLOSE                       = 2000
    PR_REOPEN                      = 2001
    PR_MERGE                       = 2002
    PR_CHANGE_TITLE                = 2003
    PR_CHANGE_BODY                 = 2004
    PR_CHANGE_TARGET_BRANCH        = 2005
    PR_CHANGE_DRAFT                = 2006
    PR_CANCEL_DRAFT                = 2007

    # reviewer changes
    PR_SET_REVIEWER                = 2008
    PR_UNSET_REVIEWER              = 2009
    # 2010 was PR_RESET_REVIEWER_RESULT (reviews are appended, never reset); do not reuse
    PR_SET_CODEOWNER               = 2011
    PR_UNSET_CODEOWNER             = 2012
    PR_SET_CODEOWNER_WITH_ASSIGN   = 2013

    # review results
    PR_CHECK_PASS                  = 2014
    PR_FORCE_CHECK_PASS            = 2015
    PR_CHECK_OVER                  = 2016

    # code push
    PR_PUSH_CODE                   = 2017
    PR_FORCE_PUSH_CODE             = 2018

    # association changes
    PR_ADD_LABEL                   = 2019
    PR_REMOVE_LABEL                = 2020
    PR_LINK_TICKET                 = 2021
    PR_UNLINK_TICKET               = 2022
    PR_ADD_BLOCK_PR                = 2023
    PR_REMOVE_BLOCK_PR             = 2024
    PR_DISMISS_REVIEW              = 2025
    PR_REVIEW_CHANGES_REQUESTED    = 2026
    PR_REVIEW_COMMENTED            = 2027

    # Repo action codes (3000-3999)

    # 3000-3007: basic settings and the danger zone
    REPO_CHANGE_NAME               = 3000
    REPO_CHANGE_DESCRIPTION        = 3001
    REPO_CHANGE_DEFAULT_BRANCH     = 3002
    REPO_CHANGE_VISIBILITY         = 3003
    REPO_ARCHIVE                   = 3004
    REPO_UNARCHIVE                 = 3005
    REPO_CHANGE_PATH               = 3006
    REPO_CLEAR                     = 3007

    # 3008-3009: garbage collection (the danger zone)
    REPO_GIT_GC                    = 3008
    REPO_GIT_GC_CANCEL             = 3009

    # 3010-3029: feature toggles
    REPO_TOGGLE_SQUASH             = 3010
    REPO_TOGGLE_REBASE             = 3011
    REPO_TOGGLE_FORBID_PUSH        = 3016
    REPO_TOGGLE_READONLY_FILES     = 3017
    REPO_TOGGLE_WEB_EDIT           = 3018
    REPO_TOGGLE_PR_REREVIEW        = 3020
    REPO_TOGGLE_COMMIT_TICKET_LINK = 3021

    # KB doc (WikiEntry) action codes (4000-4099)

    KB_DOC_CREATE                  = 4000
    KB_DOC_UPDATE_CONTENT          = 4001
    KB_DOC_RENAME                  = 4002
    KB_DOC_MOVE                    = 4003
    KB_DOC_MOVE_TO_TRASH           = 4004
    KB_DOC_RESTORE                 = 4005
    KB_DOC_UPLOAD_ATTACH           = 4006
    KB_DOC_DELETE_ATTACH           = 4007

    # Reverse lookup: integer code → lowercased constant name
    NAME_MAP = constants(false)
      .reject { |c| c == :NAME_MAP }
      .each_with_object({}) { |c, h|
        v = const_get(c)
        h[v] = c.to_s.downcase if v.is_a?(Integer)
      }.freeze

    def self.name_for(code)
      NAME_MAP[code]
    end
  end
end
