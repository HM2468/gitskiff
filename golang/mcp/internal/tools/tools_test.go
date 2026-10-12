package tools

import (
	"encoding/json"
	"net/http"
	"slices"
	"strings"
	"testing"

	"github.com/modelcontextprotocol/go-sdk/mcp"

	"gitskiff.dev/mcp/internal/gitskiff"
)

func TestBuildRequestPlacesFields(t *testing.T) {
	spec := Spec{Name: "list_commits", Method: http.MethodGet, Path: repoBase + "/commits"}
	r, err := buildRequest(spec, ListCommitsInput{
		RepoRef: RepoRef{Namespace: "acme", Repo: "widget.go"},
		Ref:     "feature/x", Paging: Paging{Page: 2},
	})
	if err != nil {
		t.Fatal(err)
	}
	if r.Path != "/namespaces/acme/repos/widget.go/commits" {
		t.Errorf("path %q", r.Path)
	}
	if got := r.Query.Encode(); got != "page=2&ref=feature%2Fx" {
		t.Errorf("query %q", got)
	}
	if r.Body != nil {
		t.Errorf("GET must not send a body, got %v", r.Body)
	}
}

func TestBuildRequestBodyKeepsExplicitZeroes(t *testing.T) {
	zero := 0
	spec := Spec{Name: "update_team_ticket", Method: http.MethodPatch, Path: ticketBase}
	r, err := buildRequest(spec, UpdateTeamTicketInput{
		TicketRef:    TicketRef{TeamRef: TeamRef{Team: "acme"}, Ident: "PROJ-12"},
		TicketFields: TicketFields{AssigneeID: &zero, FieldValues: map[string]any{"cf_points": 3}},
	})
	if err != nil {
		t.Fatal(err)
	}
	if r.Path != "/teams/acme/tickets/PROJ-12" {
		t.Errorf("path %q", r.Path)
	}
	body, _ := json.Marshal(r.Body)
	if string(body) != `{"assignee_id":0,"field_values":{"cf_points":3}}` {
		t.Errorf("body %s", body)
	}
}

func TestBuildRequestArrays(t *testing.T) {
	spec := Spec{Name: "create_pull_request", Method: http.MethodPost, Path: repoBase + "/pulls"}
	r, err := buildRequest(spec, CreatePullRequestInput{
		RepoRef: RepoRef{Namespace: "acme", Repo: "widget"}, Title: "t", SourceBranch: "f", ReviewerIDs: []int{3, 4},
	})
	if err != nil {
		t.Fatal(err)
	}
	body, _ := json.Marshal(r.Body)
	if string(body) != `{"reviewer_ids":[3,4],"source_branch":"f","title":"t"}` {
		t.Errorf("body %s", body)
	}
}

func TestBuildRequestQueryFieldOnPatch(t *testing.T) {
	spec := Spec{Name: "rename_branch", Method: http.MethodPatch, Path: repoBase + "/branch"}
	r, err := buildRequest(spec, RenameBranchInput{
		RepoRef: RepoRef{Namespace: "acme", Repo: "widget"}, Name: "feature/x", NewName: "feature/y",
	})
	if err != nil {
		t.Fatal(err)
	}
	if got := r.Query.Encode(); got != "name=feature%2Fx" {
		t.Errorf("query %q", got)
	}
	body, _ := json.Marshal(r.Body)
	if string(body) != `{"new_name":"feature/y"}` {
		t.Errorf("body %s", body)
	}
}

func TestBuildRequestNestedObjects(t *testing.T) {
	off := false
	spec := Spec{Name: "create_commit", Method: http.MethodPost, Path: repoBase + "/commits"}
	r, err := buildRequest(spec, CreateCommitInput{
		RepoRef: RepoRef{Namespace: "acme", Repo: "widget"}, Branch: "main", Message: "m",
		Actions: []CommitAction{
			{Action: "create", FilePath: "a.txt", Content: "hi"},
			{Action: "chmod", FilePath: "run.sh", ExecuteFilemode: &off},
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	body, _ := json.Marshal(r.Body)
	want := `{"actions":[{"action":"create","file_path":"a.txt","content":"hi"},` +
		`{"action":"chmod","file_path":"run.sh","execute_filemode":false}],"branch":"main","message":"m"}`
	if string(body) != want {
		t.Errorf("body %s", body)
	}
}

func TestBuildRequestRejectsUnsafeSegments(t *testing.T) {
	spec := Spec{Name: "get_repo", Method: http.MethodGet, Path: repoBase}
	for _, ns := range []string{"", ".", "..", "a/b", "a%2Fb", "a b", "a?x", "名"} {
		if _, err := buildRequest(spec, GetRepoInput{RepoRef: RepoRef{Namespace: ns, Repo: "r"}}); err == nil {
			t.Errorf("namespace %q was accepted", ns)
		}
	}
}

func TestAllows(t *testing.T) {
	cases := []struct {
		granted  []string
		required string
		want     bool
	}{
		{[]string{"repo:read"}, "repo:read", true},
		{[]string{"repo:write"}, "repo:read", true},
		{[]string{"repo:read"}, "repo:write", false},
		{[]string{"ticket:write"}, "repo:read", false},
		{nil, "user:read", false},
	}
	for _, c := range cases {
		if got := allows(c.granted, c.required); got != c.want {
			t.Errorf("allows(%v, %s) = %v", c.granted, c.required, got)
		}
	}
}

func TestCatalogIsConsistent(t *testing.T) {
	names := map[string]bool{}
	for _, spec := range Specs() {
		if names[spec.Name] {
			t.Errorf("duplicate tool %s", spec.Name)
		}
		names[spec.Name] = true
		resource, access, ok := strings.Cut(spec.Scope, ":")
		if !ok || (access != "read" && access != "write") || resource == "" {
			t.Errorf("%s: bad scope %q", spec.Name, spec.Scope)
		}
		if (spec.Method == http.MethodGet) != (access == "read") {
			t.Errorf("%s: %s with a %s scope", spec.Name, spec.Method, access)
		}
	}
	// Registration panics on input types the schema inference rejects
	Register(mcp.NewServer(&mcp.Implementation{Name: "t"}, nil), &Deps{})
	if !slices.IsSorted(Scopes()) {
		t.Error("Scopes() must be sorted")
	}
}

func TestResultTruncates(t *testing.T) {
	d := &Deps{MaxResultBytes: 10}
	res := d.result(&gitskiff.Response{Body: json.RawMessage(`"0123456789abcdef"`)}, nil)
	text := res.Content[0].(*mcp.TextContent).Text
	if !strings.HasPrefix(text, `"012345678`) || !strings.Contains(text, "truncated") {
		t.Errorf("text %q", text)
	}
}
