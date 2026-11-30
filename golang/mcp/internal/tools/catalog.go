package tools

import "net/http"

// Shared input fragments. Field descriptions (jsonschema tag) are what the
// model reads, so they name accepted values explicitly.

type RepoRef struct {
	Namespace string `json:"namespace" in:"path" jsonschema:"path of the user or team that owns the repository"`
	Repo      string `json:"repo" in:"path" jsonschema:"repository path"`
}

type TeamRef struct {
	Team string `json:"team" in:"path" jsonschema:"team namespace path"`
}

type Paging struct {
	Page    int `json:"page,omitempty" jsonschema:"page number, starting at 1"`
	PerPage int `json:"per_page,omitempty" jsonschema:"items per page, default 20, at most 100"`
}

type PullRef struct {
	RepoRef
	IID int `json:"iid" in:"path" jsonschema:"pull request number within the repository"`
}

type IssueRef struct {
	RepoRef
	Ident string `json:"ident" in:"path" jsonschema:"issue identifier, as shown in the repository issue list"`
}

type TicketRef struct {
	TeamRef
	Ident string `json:"ident" in:"path" jsonschema:"ticket identifier, e.g. PROJ-12"`
}

// Tool inputs.

type NoInput struct{}

type ListMyTicketsInput struct {
	Scope         string `json:"scope,omitempty" jsonschema:"involved (default), created, assigned or collaborating"`
	State         string `json:"state,omitempty" jsonschema:"filter by state category"`
	Search        string `json:"search,omitempty" jsonschema:"search text matched against ticket titles"`
	Sort          string `json:"sort,omitempty" jsonschema:"sort order"`
	RepoID        int    `json:"repo_id,omitempty" jsonschema:"only tickets of this repository id"`
	NamespacePath string `json:"namespace_path,omitempty" jsonschema:"only tickets of this team namespace"`
	Paging
}

type ListMyPullRequestsInput struct {
	Scope  string `json:"scope,omitempty" jsonschema:"created-by-me (default) or review-by-me"`
	Status string `json:"status,omitempty" jsonschema:"open (default), merged, closed or all"`
	Search string `json:"search,omitempty" jsonschema:"search text matched against titles"`
	Paging
}

type ListNamespacesInput struct {
	Kind string `json:"kind,omitempty" jsonschema:"user or team; omit for both"`
	Paging
}

type ListReposInput struct {
	Namespace  string `json:"namespace" in:"path" jsonschema:"path of the user or team"`
	Visibility string `json:"visibility,omitempty" jsonschema:"all (default), public or private"`
	Search     string `json:"search,omitempty" jsonschema:"search text matched against repository names"`
	Sort       string `json:"sort,omitempty" jsonschema:"name, created, updated or pushed"`
	Direction  string `json:"direction,omitempty" jsonschema:"asc or desc"`
	Paging
}

type GetRepoInput struct {
	RepoRef
	Ref string `json:"ref,omitempty" jsonschema:"branch, tag or commit; defaults to the default branch"`
}

type GetTreeInput struct {
	RepoRef
	Ref  string `json:"ref,omitempty" jsonschema:"branch, tag or commit; defaults to the default branch"`
	Path string `json:"path,omitempty" jsonschema:"directory path; omit for the repository root"`
}

type GetFileContentsInput struct {
	RepoRef
	Path string `json:"path" jsonschema:"file path within the repository"`
	Ref  string `json:"ref,omitempty" jsonschema:"branch, tag or commit; defaults to the default branch"`
}

type SearchFilesInput struct {
	RepoRef
	Q   string `json:"q" jsonschema:"file name or path fragment to search for"`
	Ref string `json:"ref,omitempty" jsonschema:"branch, tag or commit; defaults to the default branch"`
}

type ListBranchesInput struct {
	RepoRef
	Scope string `json:"scope,omitempty" jsonschema:"all (default), active or stale"`
	Q     string `json:"q,omitempty" jsonschema:"branch name filter"`
	Sort  string `json:"sort,omitempty" jsonschema:"updated_desc, updated_asc, name_asc or name_desc"`
	Paging
}

type ListTagsInput struct {
	RepoRef
	Q string `json:"q,omitempty" jsonschema:"tag name filter"`
	Paging
}

type ListCommitsInput struct {
	RepoRef
	Ref    string `json:"ref,omitempty" jsonschema:"branch, tag or commit to list history from; defaults to the default branch"`
	Path   string `json:"path,omitempty" jsonschema:"only commits touching this path"`
	Author string `json:"author,omitempty" jsonschema:"filter by author name or email"`
	Since  string `json:"since,omitempty" jsonschema:"only commits after this ISO 8601 date"`
	Until  string `json:"until,omitempty" jsonschema:"only commits before this ISO 8601 date"`
	Paging
}

type GetCommitInput struct {
	RepoRef
	SHA string `json:"sha" in:"path" jsonschema:"commit SHA"`
}

type CompareRefsInput struct {
	RepoRef
	Base     string `json:"base" jsonschema:"base branch, tag or commit"`
	Head     string `json:"head" jsonschema:"head branch, tag or commit"`
	Straight bool   `json:"straight,omitempty" jsonschema:"compare the two refs directly instead of from their merge base"`
}

type ListPullRequestsInput struct {
	RepoRef
	State     string `json:"state,omitempty" jsonschema:"open (default), closed, merged or all"`
	Author    string `json:"author,omitempty" jsonschema:"author username"`
	Reviewer  string `json:"reviewer,omitempty" jsonschema:"reviewer username"`
	Label     string `json:"label,omitempty" jsonschema:"label name"`
	Search    string `json:"search,omitempty" jsonschema:"search text matched against titles"`
	Sort      string `json:"sort,omitempty" jsonschema:"created (default) or updated"`
	Direction string `json:"direction,omitempty" jsonschema:"asc or desc (default)"`
	Paging
}

type PullPageInput struct {
	PullRef
	Paging
}

type CreatePullRequestInput struct {
	RepoRef
	Title              string `json:"title" jsonschema:"pull request title"`
	SourceBranch       string `json:"source_branch" jsonschema:"branch with the changes"`
	TargetBranch       string `json:"target_branch,omitempty" jsonschema:"branch to merge into; defaults to the default branch"`
	Body               string `json:"body,omitempty" jsonschema:"description in Markdown"`
	Draft              bool   `json:"draft,omitempty" jsonschema:"open as a draft"`
	PruneBranch        bool   `json:"prune_branch,omitempty" jsonschema:"delete the source branch after merging"`
	CloseRelatedTicket bool   `json:"close_related_ticket,omitempty" jsonschema:"close linked tickets after merging"`
	ReviewerIDs        []int  `json:"reviewer_ids,omitempty" jsonschema:"user ids of requested reviewers"`
	LabelIDs           []int  `json:"label_ids,omitempty" jsonschema:"label ids"`
	RelatedTicketIDs   []int  `json:"related_ticket_ids,omitempty" jsonschema:"ticket ids to link; only the repository's issues and the team tickets bound to it (422 otherwise)"`
}

type CommentOnPullRequestInput struct {
	PullRef
	Body      string `json:"body" jsonschema:"comment in Markdown"`
	ReplyToID int    `json:"reply_to_id,omitempty" jsonschema:"id of the comment to reply to"`
	Path      string `json:"path,omitempty" jsonschema:"file path for an inline diff comment; not combinable with reply_to_id"`
	NewLine   int    `json:"new_line,omitempty" jsonschema:"line in the new file version, for inline comments"`
	OldLine   int    `json:"old_line,omitempty" jsonschema:"line in the old file version, for inline comments on removed lines"`
}

type ReviewPullRequestInput struct {
	PullRef
	Event    string `json:"event" jsonschema:"comment, approve or request_changes"`
	Body     string `json:"body,omitempty" jsonschema:"review summary in Markdown"`
	CommitID string `json:"commit_id,omitempty" jsonschema:"head commit sha the review is for (omit for the current head); approving or requesting changes for an older head is refused with 409"`
}

type ListTeamTicketsInput struct {
	TeamRef
	Sub          string `json:"sub,omitempty" jsonschema:"all (default), my_tickets, assigned or created"`
	TicketTypeID int    `json:"ticket_type_id,omitempty" jsonschema:"filter by ticket type id (see list_ticket_types)"`
	AssigneeID   int    `json:"assignee_id,omitempty" jsonschema:"filter by assignee user id"`
	Priority     int    `json:"priority,omitempty" jsonschema:"filter by priority level (see list_ticket_priorities)"`
	StateID      int    `json:"state_id,omitempty" jsonschema:"filter by state id (see list_ticket_states)"`
	Q            string `json:"q,omitempty" jsonschema:"search text"`
	RepoID       int    `json:"repo_id,omitempty" jsonschema:"only tickets linked to this repository id"`
	Paging
}

type ListTicketStatesInput struct {
	TeamRef
	TicketTypeID int `json:"ticket_type_id,omitempty" jsonschema:"states of this ticket type only"`
}

// TicketFields are the writable ticket attributes shared by create and
// update. Pointers let an update send an explicit 0 / empty value.
type TicketFields struct {
	Description     *string        `json:"description,omitempty" jsonschema:"description in Markdown"`
	StateID         *int           `json:"state_id,omitempty" jsonschema:"state id (see list_ticket_states)"`
	PriorityLevel   *int           `json:"priority_level,omitempty" jsonschema:"priority level (see list_ticket_priorities)"`
	AssigneeID      *int           `json:"assignee_id,omitempty" jsonschema:"assignee user id; 0 unassigns"`
	CollaboratorIDs []int          `json:"collaborator_ids,omitempty" jsonschema:"collaborator user ids; replaces the current list"`
	SprintID        *int           `json:"sprint_id,omitempty" jsonschema:"sprint id"`
	FieldValues     map[string]any `json:"field_values,omitempty" jsonschema:"custom field values keyed by the field api key (cf_xxx or field_<id>) from list_ticket_types"`
}

type CreateTeamTicketInput struct {
	TeamRef
	Title        string `json:"title" jsonschema:"ticket title"`
	TicketTypeID int    `json:"ticket_type_id" jsonschema:"ticket type id (see list_ticket_types)"`
	ParentIdent  string `json:"parent_ident,omitempty" jsonschema:"identifier of the parent ticket, to create a sub-ticket"`
	TicketFields
}

type UpdateTeamTicketInput struct {
	TicketRef
	Title *string `json:"title,omitempty" jsonschema:"new title"`
	TicketFields
}

type ListRepoIssuesInput struct {
	RepoRef
	AssigneeID int    `json:"assignee_id,omitempty" jsonschema:"filter by assignee user id"`
	Priority   int    `json:"priority,omitempty" jsonschema:"filter by priority level"`
	StateID    int    `json:"state_id,omitempty" jsonschema:"filter by state id"`
	Q          string `json:"q,omitempty" jsonschema:"search text"`
	Paging
}

type CreateRepoIssueInput struct {
	RepoRef
	Title string `json:"title" jsonschema:"issue title"`
	TicketFields
}

type IssuePageInput struct {
	IssueRef
	Paging
}

type CommentOnIssueInput struct {
	IssueRef
	Body      string `json:"body" jsonschema:"comment in Markdown"`
	ReplyToID int    `json:"reply_to_id,omitempty" jsonschema:"id of the comment to reply to"`
}

type ListKBEntriesInput struct {
	TeamRef
	ParentID int    `json:"parent_id,omitempty" jsonschema:"folder id; omit for the top level"`
	Type     string `json:"type,omitempty" jsonschema:"folder, doc or attachment"`
	Paging
}

type SearchKBInput struct {
	TeamRef
	Q string `json:"q" jsonschema:"English full-text search in document titles and body (first 262144 characters); CJK and stop-word queries use literal substrings. Folders and attachments match names. Results include escaped mark-tag headlines. Maximum 200 characters."`
	Paging
}

type GetKBDocInput struct {
	TeamRef
	ID int `json:"id" in:"path" jsonschema:"knowledge base document id"`
}

type NamespaceRef struct {
	Namespace string `json:"namespace" in:"path" jsonschema:"path of the user or team"`
}

type ListMyEventsInput struct {
	Scope   string `json:"scope,omitempty" jsonschema:"all (default), my, or a team id"`
	PrevID  int    `json:"prev_id,omitempty" jsonschema:"only events older than this event id, for the next page"`
	Limit   int    `json:"limit,omitempty" jsonschema:"maximum events, default 20, at most 100"`
	EndTime string `json:"end_time,omitempty" jsonschema:"only events before this ISO 8601 time (scope my or a team)"`
}

type CreateRepoInput struct {
	NamespaceRef
	Path        string `json:"path" jsonschema:"URL path, unique within the namespace: 2-191 letters, digits, '-', '_' or '.'"`
	Name        string `json:"name,omitempty" jsonschema:"display name; defaults to path"`
	Description string `json:"description,omitempty" jsonschema:"repository description"`
	Visibility  string `json:"visibility,omitempty" jsonschema:"private or public"`
	Readme      bool   `json:"readme,omitempty" jsonschema:"create an initial commit with a README.md; otherwise the repository is empty"`
}

type RepoPageInput struct {
	RepoRef
	Paging
}

type ListRefNamesInput struct {
	RepoRef
	Type string `json:"type,omitempty" jsonschema:"branches (default) or tags"`
	Q    string `json:"q,omitempty" jsonschema:"name filter (substring)"`
}

type RefNameInput struct {
	RepoRef
	Name string `json:"name" jsonschema:"branch or tag name, may contain slashes"`
}

type GetTreeCommitsInput struct {
	RepoRef
	Ref    string `json:"ref,omitempty" jsonschema:"branch, tag or commit; defaults to the default branch"`
	Path   string `json:"path,omitempty" jsonschema:"directory path without a leading slash; omit for the repository root"`
	Offset int    `json:"offset,omitempty" jsonschema:"entry offset, for large directories"`
}

type CreateBranchInput struct {
	RepoRef
	Name string `json:"name" jsonschema:"new branch name"`
	Ref  string `json:"ref,omitempty" jsonschema:"branch, tag or commit to start from; defaults to the default branch"`
}

type RenameBranchInput struct {
	RepoRef
	Name    string `json:"name" in:"query" jsonschema:"current branch name"`
	NewName string `json:"new_name" jsonschema:"new branch name"`
}

type CreateTagInput struct {
	RepoRef
	Name    string `json:"name" jsonschema:"new tag name"`
	Ref     string `json:"ref,omitempty" jsonschema:"branch, tag or commit to tag; defaults to the default branch"`
	Message string `json:"message,omitempty" jsonschema:"annotation message; omit for a lightweight tag"`
}

type UpdateTagInput struct {
	RepoRef
	Name    string `json:"name" in:"query" jsonschema:"tag name"`
	Message string `json:"message" jsonschema:"new annotation message; empty makes it a lightweight tag"`
}

type CommitAction struct {
	Action          string `json:"action" jsonschema:"create, update, move, delete or chmod"`
	FilePath        string `json:"file_path" jsonschema:"file path relative to the repository root (the target path for move)"`
	PreviousPath    string `json:"previous_path,omitempty" jsonschema:"source path; required for move"`
	Content         string `json:"content,omitempty" jsonschema:"new file content in the given encoding; required for create and update"`
	Encoding        string `json:"encoding,omitempty" jsonschema:"text (default, UTF-8) or base64 for binary files"`
	LastCommitID    string `json:"last_commit_id,omitempty" jsonschema:"SHA of the commit at which the file was last read; the commit fails if the file changed since"`
	ExecuteFilemode *bool  `json:"execute_filemode,omitempty" jsonschema:"set (true) or clear (false) the executable bit; required for chmod"`
}

type CreateCommitInput struct {
	RepoRef
	Branch  string         `json:"branch" jsonschema:"existing branch to commit to; create it first with create_branch"`
	Message string         `json:"message" jsonschema:"commit message"`
	Actions []CommitAction `json:"actions" jsonschema:"file changes, applied in order in a single commit"`
}

type ReleaseRef struct {
	RepoRef
	ID int `json:"id" in:"path" jsonschema:"release id"`
}

// ReleaseFields are the writable release attributes shared by create and
// update.
type ReleaseFields struct {
	Ref        string `json:"ref,omitempty" jsonschema:"branch, tag or commit a new tag is created at; defaults to the default branch"`
	Prerelease *bool  `json:"prerelease,omitempty" jsonschema:"mark as pre-release"`
}

type CreateReleaseInput struct {
	RepoRef
	TagVersion  string `json:"tag_version" jsonschema:"tag of the release; created at ref when it does not exist"`
	Title       string `json:"title" jsonschema:"release title"`
	Description string `json:"description" jsonschema:"release notes in Markdown"`
	ReleaseFields
}

type UpdateReleaseInput struct {
	ReleaseRef
	TagVersion  *string `json:"tag_version,omitempty" jsonschema:"new tag; created at ref when it does not exist"`
	Title       *string `json:"title,omitempty" jsonschema:"new title"`
	Description *string `json:"description,omitempty" jsonschema:"new release notes in Markdown"`
	ReleaseFields
}

type UpdatePullRequestInput struct {
	PullRef
	Title              *string `json:"title,omitempty" jsonschema:"new title"`
	Body               *string `json:"body,omitempty" jsonschema:"new description in Markdown"`
	TargetBranch       *string `json:"target_branch,omitempty" jsonschema:"branch to merge into"`
	State              *string `json:"state,omitempty" jsonschema:"closed closes the pull request, open reopens a closed one"`
	Draft              *bool   `json:"draft,omitempty" jsonschema:"mark as draft or ready for review"`
	PruneBranch        *bool   `json:"prune_branch,omitempty" jsonschema:"delete the source branch after merging"`
	CloseRelatedTicket *bool   `json:"close_related_ticket,omitempty" jsonschema:"close linked tickets after merging"`
	ReviewerIDs        []int   `json:"reviewer_ids,omitempty" jsonschema:"user ids of requested reviewers; replaces the current list"`
	LabelIDs           []int   `json:"label_ids,omitempty" jsonschema:"label ids; replaces the current labels"`
	RelatedTicketIDs   []int   `json:"related_ticket_ids,omitempty" jsonschema:"ticket ids; replaces the linked tickets (full set: a linked id left out is unlinked). Only the repository's issues and the team tickets bound to it (422 otherwise); unchanged on a merged pull request"`
}

type EditCommentInput struct {
	Body string `json:"body" jsonschema:"new comment text in Markdown"`
}

type EditPullRequestCommentInput struct {
	PullRef
	ID int `json:"id" in:"path" jsonschema:"comment id"`
	EditCommentInput
}

type UpdateRepoIssueInput struct {
	IssueRef
	Title *string `json:"title,omitempty" jsonschema:"new title"`
	TicketFields
}

type EditIssueCommentInput struct {
	IssueRef
	ID int `json:"id" in:"path" jsonschema:"comment id"`
	EditCommentInput
}

type TicketPageInput struct {
	TicketRef
	Paging
}

type TeamPageInput struct {
	TeamRef
	Paging
}

type WikiPageRef struct {
	RepoRef
	ID int `json:"id" in:"path" jsonschema:"wiki page id (id in list_wiki_pages)"`
}

type WikiPageHistoryInput struct {
	WikiPageRef
	Paging
}

type GetWikiPageVersionInput struct {
	WikiPageRef
	SHA string `json:"sha" in:"path" jsonschema:"commit SHA from list_wiki_page_history"`
}

type SearchWikiInput struct {
	RepoRef
	Q string `json:"q" jsonschema:"search keyword"`
	Paging
}

type CreateWikiPageInput struct {
	RepoRef
	Title   string `json:"title" jsonschema:"page name; must not contain '/'"`
	Content string `json:"content,omitempty" jsonschema:"page content in Markdown"`
	Message string `json:"message,omitempty" jsonschema:"commit message"`
}

type UpdateWikiPageInput struct {
	WikiPageRef
	Title         *string `json:"title,omitempty" jsonschema:"new page name (renames the page)"`
	Content       *string `json:"content,omitempty" jsonschema:"new content in Markdown; replaces the current one"`
	Message       string  `json:"message,omitempty" jsonschema:"commit message"`
	LastUpdatedAt string  `json:"last_updated_at,omitempty" jsonschema:"last_updated_at from the last read; the update fails with 409 if the page changed since"`
}

type ListSprintsInput struct {
	TeamRef
	Status string `json:"status,omitempty" jsonschema:"all (default), active, planned or completed"`
	Paging
}

type SprintRef struct {
	TeamRef
	ID int `json:"id" in:"path" jsonschema:"sprint id"`
}

// SprintFields are the writable sprint attributes shared by create and
// update.
type SprintFields struct {
	Description *string `json:"description,omitempty" jsonschema:"sprint goal or description"`
	StartDate   *string `json:"start_date,omitempty" jsonschema:"start date, YYYY-MM-DD"`
	EndDate     *string `json:"end_date,omitempty" jsonschema:"end date, YYYY-MM-DD, not before start_date"`
}

type CreateSprintInput struct {
	TeamRef
	Title string `json:"title" jsonschema:"sprint title"`
	SprintFields
}

type UpdateSprintInput struct {
	SprintRef
	Title *string `json:"title,omitempty" jsonschema:"new title, not blank"`
	SprintFields
}

type CreateKBFolderInput struct {
	TeamRef
	Name     string `json:"name" jsonschema:"folder name"`
	ParentID int    `json:"parent_id,omitempty" jsonschema:"folder to create in; omit for the top level"`
}

type KBEntryUpdate struct {
	TeamRef
	ID       int     `json:"id" in:"path" jsonschema:"folder or document id (id in list_kb_entries)"`
	Name     *string `json:"name,omitempty" jsonschema:"new name"`
	ParentID *int    `json:"parent_id,omitempty" jsonschema:"move into this folder id; 0 is the top level"`
}

type CreateKBDocInput struct {
	TeamRef
	Name     string `json:"name" jsonschema:"document name"`
	ParentID int    `json:"parent_id,omitempty" jsonschema:"folder to create in; omit for the top level"`
	Content  string `json:"content,omitempty" jsonschema:"initial content in Markdown"`
}

type UpdateKBDocInput struct {
	KBEntryUpdate
	Content *string `json:"content,omitempty" jsonschema:"new content in Markdown; replaces the current one"`
}

const (
	repoBase   = "/namespaces/{namespace}/repos/{repo}"
	pullBase   = repoBase + "/pulls/{iid}"
	issueBase  = repoBase + "/issues/{ident}"
	teamBase   = "/teams/{team}"
	ticketBase = teamBase + "/tickets/{ident}"
	wikiBase   = repoBase + "/wiki/pages/{id}"
	sprintBase = teamBase + "/sprints/{id}"

	get   = http.MethodGet
	post  = http.MethodPost
	patch = http.MethodPatch
)

// catalog lists every tool. Delete operations are deliberately absent: an
// agent acting on a user's behalf should not destroy data.
func catalog() []entry {
	return []entry{
		// User
		tool[NoInput](Spec{Name: "get_me", Title: "Get current user", Method: get, Path: "/user", Scope: "user:read",
			Description: "Returns the profile of the user the access token belongs to."}),
		tool[ListMyTicketsInput](Spec{Name: "list_my_tickets", Title: "List my tickets", Method: get, Path: "/user/tickets", Scope: "ticket:read",
			Description: "Lists tickets across all teams that involve the current user."}),
		tool[ListMyPullRequestsInput](Spec{Name: "list_my_pull_requests", Title: "List my pull requests", Method: get, Path: "/user/pull_requests", Scope: "pull_request:read",
			Description: "Lists pull requests the current user created or is asked to review, across all repositories."}),
		tool[ListNamespacesInput](Spec{Name: "list_namespaces", Title: "List namespaces", Method: get, Path: "/namespaces", Scope: "user:read",
			Description: "Lists the user and team namespaces the current user can access. Namespace paths are the first segment of repository paths."}),
		tool[NamespaceRef](Spec{Name: "get_namespace", Title: "Get namespace", Method: get, Path: "/namespaces/{namespace}", Scope: "user:read",
			Description: "Returns a user or team namespace."}),
		tool[ListMyEventsInput](Spec{Name: "list_my_events", Title: "List activity events", Method: get, Path: "/user/events", Scope: "user:read",
			Description: "Lists recent activity (pushes, pull requests, tickets, comments) visible to the current user, newest first. Page with prev_id."}),

		// Repositories
		tool[ListReposInput](Spec{Name: "list_repos", Title: "List repositories", Method: get, Path: "/namespaces/{namespace}/repos", Scope: "repo:read",
			Description: "Lists repositories of a user or team namespace."}),
		tool[GetRepoInput](Spec{Name: "get_repo", Title: "Get repository", Method: get, Path: repoBase, Scope: "repo:read",
			Description: "Returns repository details, including the default branch."}),
		tool[GetTreeInput](Spec{Name: "get_tree", Title: "List directory", Method: get, Path: repoBase + "/tree", Scope: "repo:read",
			Description: "Lists the files and directories at a path of the repository."}),
		tool[GetFileContentsInput](Spec{Name: "get_file_contents", Title: "Read file", Method: get, Path: repoBase + "/contents", Scope: "repo:read",
			Description: "Returns the contents of a file in the repository."}),
		tool[SearchFilesInput](Spec{Name: "search_files", Title: "Search files", Method: get, Path: repoBase + "/files/search", Scope: "repo:read",
			Description: "Finds files whose path matches the query."}),
		tool[ListBranchesInput](Spec{Name: "list_branches", Title: "List branches", Method: get, Path: repoBase + "/branches", Scope: "repo:read",
			Description: "Lists branches of the repository."}),
		tool[ListTagsInput](Spec{Name: "list_tags", Title: "List tags", Method: get, Path: repoBase + "/tags", Scope: "repo:read",
			Description: "Lists tags of the repository."}),
		tool[ListCommitsInput](Spec{Name: "list_commits", Title: "List commits", Method: get, Path: repoBase + "/commits", Scope: "repo:read",
			Description: "Lists commit history, newest first."}),
		tool[GetCommitInput](Spec{Name: "get_commit", Title: "Get commit", Method: get, Path: repoBase + "/commits/{sha}", Scope: "repo:read",
			Description: "Returns a commit with its changed files and diff."}),
		tool[CompareRefsInput](Spec{Name: "compare_refs", Title: "Compare refs", Method: get, Path: repoBase + "/compare", Scope: "repo:read",
			Description: "Compares two branches, tags or commits and returns the commits and diff between them."}),
		tool[GetTreeCommitsInput](Spec{Name: "get_tree_commits", Title: "Latest commits per entry", Method: get, Path: repoBase + "/logs_tree", Scope: "repo:read",
			Description: "Returns the latest commit of each file and directory at a path."}),
		tool[ListRefNamesInput](Spec{Name: "list_ref_names", Title: "List ref names", Method: get, Path: repoBase + "/refs", Scope: "repo:read",
			Description: "Lists branch or tag names only; lighter than list_branches / list_tags."}),
		tool[RefNameInput](Spec{Name: "get_branch", Title: "Get branch", Method: get, Path: repoBase + "/branch", Scope: "repo:read",
			Description: "Returns a branch with its latest commit."}),
		tool[RefNameInput](Spec{Name: "get_tag", Title: "Get tag", Method: get, Path: repoBase + "/tag", Scope: "repo:read",
			Description: "Returns a tag with its commit and annotation."}),
		tool[RepoPageInput](Spec{Name: "list_repo_members", Title: "List repository members", Method: get, Path: repoBase + "/members", Scope: "repo:read",
			Description: "Lists the members of a repository with their roles; their ids can be used as assignees and reviewers."}),
		tool[RepoPageInput](Spec{Name: "list_releases", Title: "List releases", Method: get, Path: repoBase + "/releases", Scope: "repo:read",
			Description: "Lists releases of the repository, newest first."}),
		tool[ReleaseRef](Spec{Name: "get_release", Title: "Get release", Method: get, Path: repoBase + "/releases/{id}", Scope: "repo:read",
			Description: "Returns a release with its notes."}),
		tool[CreateRepoInput](Spec{Name: "create_repo", Title: "Create repository", Method: post, Path: "/namespaces/{namespace}/repos", Scope: "repo:write",
			Description: "Creates a repository in a user or team namespace."}),
		tool[CreateBranchInput](Spec{Name: "create_branch", Title: "Create branch", Method: post, Path: repoBase + "/branches", Scope: "repo:write",
			Description: "Creates a branch from a branch, tag or commit."}),
		tool[RenameBranchInput](Spec{Name: "rename_branch", Title: "Rename branch", Method: patch, Path: repoBase + "/branch", Scope: "repo:write",
			Description: "Renames a branch."}),
		tool[CreateTagInput](Spec{Name: "create_tag", Title: "Create tag", Method: post, Path: repoBase + "/tags", Scope: "repo:write",
			Description: "Creates a lightweight or annotated tag."}),
		tool[UpdateTagInput](Spec{Name: "update_tag", Title: "Update tag message", Method: patch, Path: repoBase + "/tag", Scope: "repo:write",
			Description: "Changes the annotation message of a tag."}),
		tool[CreateCommitInput](Spec{Name: "create_commit", Title: "Commit files", Method: post, Path: repoBase + "/commits", Scope: "repo:write", Destructive: true,
			Description: "Creates one commit on an existing branch that creates, updates, moves, deletes or chmods files. To propose changes, commit to a new branch (create_branch) and open a pull request."}),
		tool[CreateReleaseInput](Spec{Name: "create_release", Title: "Create release", Method: post, Path: repoBase + "/releases", Scope: "repo:write",
			Description: "Creates a release, and its tag when it does not exist yet."}),
		tool[UpdateReleaseInput](Spec{Name: "update_release", Title: "Update release", Method: patch, Path: repoBase + "/releases/{id}", Scope: "repo:write",
			Description: "Updates a release; only the given fields change."}),

		// Pull requests
		tool[ListPullRequestsInput](Spec{Name: "list_pull_requests", Title: "List pull requests", Method: get, Path: repoBase + "/pulls", Scope: "pull_request:read",
			Description: "Lists pull requests of the repository."}),
		tool[PullRef](Spec{Name: "get_pull_request", Title: "Get pull request", Method: get, Path: pullBase, Scope: "pull_request:read",
			Description: "Returns a pull request with its description, state, branches and reviewers."}),
		tool[PullPageInput](Spec{Name: "get_pull_request_files", Title: "Get pull request files", Method: get, Path: pullBase + "/files", Scope: "pull_request:read",
			Description: "Returns the files a pull request changes, with their diffs."}),
		tool[PullPageInput](Spec{Name: "list_pull_request_commits", Title: "List pull request commits", Method: get, Path: pullBase + "/commits", Scope: "pull_request:read",
			Description: "Lists the commits of a pull request."}),
		tool[PullPageInput](Spec{Name: "list_pull_request_comments", Title: "List pull request comments", Method: get, Path: pullBase + "/comments", Scope: "pull_request:read",
			Description: "Lists the comments of a pull request, including inline diff comments."}),
		tool[PullPageInput](Spec{Name: "list_pull_request_reviews", Title: "List pull request reviews", Method: get, Path: pullBase + "/reviews", Scope: "pull_request:read",
			Description: "Lists the reviews of a pull request: approvals, change requests and review comments."}),
		tool[CreatePullRequestInput](Spec{Name: "create_pull_request", Title: "Create pull request", Method: post, Path: repoBase + "/pulls", Scope: "pull_request:write",
			Description: "Opens a pull request from an existing branch."}),
		tool[CommentOnPullRequestInput](Spec{Name: "comment_on_pull_request", Title: "Comment on pull request", Method: post, Path: pullBase + "/comments", Scope: "pull_request:write",
			Description: "Adds a comment to a pull request: a general comment, a reply, or an inline comment on a diff line (path plus new_line or old_line)."}),
		tool[ReviewPullRequestInput](Spec{Name: "review_pull_request", Title: "Review pull request", Method: post, Path: pullBase + "/reviews", Scope: "pull_request:write",
			Description: "Submits a review on a pull request: comment, approve or request changes."}),
		tool[UpdatePullRequestInput](Spec{Name: "update_pull_request", Title: "Update pull request", Method: patch, Path: pullBase, Scope: "pull_request:write",
			Description: "Updates a pull request (title, description, target branch, reviewers, labels, draft) or closes / reopens it; only the given fields change."}),
		tool[EditPullRequestCommentInput](Spec{Name: "edit_pull_request_comment", Title: "Edit pull request comment", Method: patch, Path: pullBase + "/comments/{id}", Scope: "pull_request:write",
			Description: "Replaces the text of one of the current user's pull request comments."}),

		// Team tickets
		tool[ListTeamTicketsInput](Spec{Name: "list_team_tickets", Title: "List team tickets", Method: get, Path: teamBase + "/tickets", Scope: "ticket:read",
			Description: "Lists tickets of a team."}),
		tool[TicketRef](Spec{Name: "get_team_ticket", Title: "Get team ticket", Method: get, Path: ticketBase, Scope: "ticket:read",
			Description: "Returns a team ticket with its description and field values."}),
		tool[TeamRef](Spec{Name: "list_ticket_types", Title: "List ticket types", Method: get, Path: teamBase + "/ticket_types", Scope: "ticket:read",
			Description: "Lists the ticket types of a team and their custom fields; needed to create tickets."}),
		tool[ListTicketStatesInput](Spec{Name: "list_ticket_states", Title: "List ticket states", Method: get, Path: teamBase + "/ticket_states", Scope: "ticket:read",
			Description: "Lists the ticket states of a team."}),
		tool[TeamRef](Spec{Name: "list_ticket_priorities", Title: "List ticket priorities", Method: get, Path: teamBase + "/ticket_priorities", Scope: "ticket:read",
			Description: "Lists the ticket priority levels of a team."}),
		tool[TicketPageInput](Spec{Name: "list_ticket_children", Title: "List sub-tickets", Method: get, Path: ticketBase + "/children", Scope: "ticket:read",
			Description: "Lists the sub-tickets of a team ticket."}),
		tool[TeamPageInput](Spec{Name: "list_team_labels", Title: "List team labels", Method: get, Path: teamBase + "/labels", Scope: "ticket:read",
			Description: "Lists the labels of a team; their ids are used for pull request labels."}),
		tool[CreateTeamTicketInput](Spec{Name: "create_team_ticket", Title: "Create team ticket", Method: post, Path: teamBase + "/tickets", Scope: "ticket:write",
			Description: "Creates a ticket in a team. Look up ticket_type_id with list_ticket_types first."}),
		tool[UpdateTeamTicketInput](Spec{Name: "update_team_ticket", Title: "Update team ticket", Method: patch, Path: ticketBase, Scope: "ticket:write",
			Description: "Updates a team ticket; only the given fields change."}),

		// Repository issues
		tool[ListRepoIssuesInput](Spec{Name: "list_repo_issues", Title: "List repository issues", Method: get, Path: repoBase + "/issues", Scope: "ticket:read",
			Description: "Lists issues of a repository."}),
		tool[IssueRef](Spec{Name: "get_repo_issue", Title: "Get repository issue", Method: get, Path: issueBase, Scope: "ticket:read",
			Description: "Returns a repository issue with its description."}),
		tool[IssuePageInput](Spec{Name: "list_issue_comments", Title: "List issue comments", Method: get, Path: issueBase + "/comments", Scope: "ticket:read",
			Description: "Lists the comments of a repository issue."}),
		tool[CreateRepoIssueInput](Spec{Name: "create_repo_issue", Title: "Create repository issue", Method: post, Path: repoBase + "/issues", Scope: "ticket:write",
			Description: "Creates an issue in a repository."}),
		tool[CommentOnIssueInput](Spec{Name: "comment_on_issue", Title: "Comment on issue", Method: post, Path: issueBase + "/comments", Scope: "ticket:write",
			Description: "Adds a comment to a repository issue."}),
		tool[UpdateRepoIssueInput](Spec{Name: "update_repo_issue", Title: "Update repository issue", Method: patch, Path: issueBase, Scope: "ticket:write",
			Description: "Updates a repository issue; only the given fields change."}),
		tool[EditIssueCommentInput](Spec{Name: "edit_issue_comment", Title: "Edit issue comment", Method: patch, Path: issueBase + "/comments/{id}", Scope: "ticket:write",
			Description: "Replaces the text of one of the current user's issue comments."}),

		// Repository wiki
		tool[RepoRef](Spec{Name: "list_wiki_pages", Title: "List wiki pages", Method: get, Path: repoBase + "/wiki/pages", Scope: "wiki:read",
			Description: "Returns the page tree of the repository wiki."}),
		tool[WikiPageRef](Spec{Name: "get_wiki_page", Title: "Read wiki page", Method: get, Path: wikiBase, Scope: "wiki:read",
			Description: "Returns a wiki page with its Markdown content."}),
		tool[SearchWikiInput](Spec{Name: "search_wiki", Title: "Search wiki", Method: get, Path: repoBase + "/wiki/search", Scope: "wiki:read",
			Description: "Searches the pages of the repository wiki."}),
		tool[WikiPageHistoryInput](Spec{Name: "list_wiki_page_history", Title: "List wiki page versions", Method: get, Path: wikiBase + "/history", Scope: "wiki:read",
			Description: "Lists the versions of a wiki page, newest first."}),
		tool[GetWikiPageVersionInput](Spec{Name: "get_wiki_page_version", Title: "Read wiki page version", Method: get, Path: wikiBase + "/history/{sha}", Scope: "wiki:read",
			Description: "Returns a wiki page as it was at a version from list_wiki_page_history."}),
		tool[CreateWikiPageInput](Spec{Name: "create_wiki_page", Title: "Create wiki page", Method: post, Path: repoBase + "/wiki/pages", Scope: "wiki:write",
			Description: "Creates a page in the repository wiki."}),
		tool[UpdateWikiPageInput](Spec{Name: "update_wiki_page", Title: "Update wiki page", Method: patch, Path: wikiBase, Scope: "wiki:write",
			Description: "Renames a wiki page or replaces its content. Pass last_updated_at from get_wiki_page to avoid overwriting someone else's change."}),

		// Team sprints
		tool[ListSprintsInput](Spec{Name: "list_sprints", Title: "List sprints", Method: get, Path: teamBase + "/sprints", Scope: "team:read",
			Description: "Lists the sprints of a team."}),
		tool[SprintRef](Spec{Name: "get_sprint", Title: "Get sprint", Method: get, Path: sprintBase, Scope: "team:read",
			Description: "Returns a sprint with its dates and progress."}),
		tool[CreateSprintInput](Spec{Name: "create_sprint", Title: "Create sprint", Method: post, Path: teamBase + "/sprints", Scope: "team:write",
			Description: "Creates a sprint in a team. Assign tickets to it with update_team_ticket (sprint_id)."}),
		tool[UpdateSprintInput](Spec{Name: "update_sprint", Title: "Update sprint", Method: patch, Path: sprintBase, Scope: "team:write",
			Description: "Updates a sprint; only the given fields change."}),

		// Team knowledge base
		tool[ListKBEntriesInput](Spec{Name: "list_kb_entries", Title: "List knowledge base entries", Method: get, Path: teamBase + "/kb/entries", Scope: "team:read",
			Description: "Lists folders, documents and attachments of a team knowledge base folder."}),
		tool[SearchKBInput](Spec{Name: "search_kb", Title: "Search knowledge base", Method: get, Path: teamBase + "/kb/search", Scope: "team:read",
			Description: "Searches the documents of a team knowledge base."}),
		tool[GetKBDocInput](Spec{Name: "get_kb_doc", Title: "Read knowledge base document", Method: get, Path: teamBase + "/kb/docs/{id}", Scope: "team:read",
			Description: "Returns a knowledge base document with its Markdown content."}),
		tool[CreateKBFolderInput](Spec{Name: "create_kb_folder", Title: "Create knowledge base folder", Method: post, Path: teamBase + "/kb/folders", Scope: "team:write",
			Description: "Creates a folder in a team knowledge base."}),
		tool[KBEntryUpdate](Spec{Name: "update_kb_folder", Title: "Rename or move knowledge base folder", Method: patch, Path: teamBase + "/kb/folders/{id}", Scope: "team:write",
			Description: "Renames a knowledge base folder or moves it into another folder."}),
		tool[CreateKBDocInput](Spec{Name: "create_kb_doc", Title: "Create knowledge base document", Method: post, Path: teamBase + "/kb/docs", Scope: "team:write",
			Description: "Creates a Markdown document in a team knowledge base."}),
		tool[UpdateKBDocInput](Spec{Name: "update_kb_doc", Title: "Update knowledge base document", Method: patch, Path: teamBase + "/kb/docs/{id}", Scope: "team:write",
			Description: "Renames, moves or replaces the content of a knowledge base document; only the given fields change."}),
	}
}
