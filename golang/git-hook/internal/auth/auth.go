package auth

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"mime"
	"net/http"
	"os"
	"time"

	internalauth "gitskiff.dev/internalauth"
	"pushguard/internal/debug"
	"pushguard/internal/hookbase"
	"pushguard/internal/hookcontext"
)

type HookResponse interface {
	filter(statusCode int) error
	reset()
}

type AuthContext struct {
	AuthServer string
	UserAgent  string
	Token      string
	Timeout    time.Duration
}

func NewAuthContext(authServer, UA, to string, timeout time.Duration) *AuthContext {
	return &AuthContext{
		AuthServer: authServer,
		UserAgent:  UA,
		Token:      to,
		Timeout:    timeout,
	}
}

// encode request to send auth_server
// decode auth_server result to response
func (ac *AuthContext) SendAuth(method, urlPath string, request any, response HookResponse) error {
	if err := hookbase.ValidateAuthTimeout(ac.Timeout); err != nil {
		return err
	}
	var buf bytes.Buffer
	if err := json.NewEncoder(&buf).Encode(request); err != nil {
		return err
	}
	body := buf.Bytes()

	url := ac.AuthServer + urlPath
	req, err := newRequest(method, url, ac.UserAgent, bytes.NewReader(body))
	if err != nil {
		return err
	}
	internalauth.SignRequest(req, ac.Token, body)

	client := &http.Client{
		Timeout: ac.Timeout,
		// Judge the authorization endpoint's response, not a redirect target.
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}

	resp, err := client.Do(req)
	if err != nil {
		return fmt.Errorf("authorization request: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return fmt.Errorf("auth server response status: %d", resp.StatusCode)
	}
	mediaType, _, err := mime.ParseMediaType(resp.Header.Get("Content-Type"))
	if err != nil || mediaType != "application/json" {
		return fmt.Errorf("auth server response must have application/json content type")
	}

	decoder := json.NewDecoder(resp.Body)
	response.reset()
	if err := decoder.Decode(response); err != nil {
		return err
	}
	// A second value or damaged trailing data must not be ignored.
	var trailing any
	if err := decoder.Decode(&trailing); err != io.EOF {
		if err != nil {
			return fmt.Errorf("invalid authorization response: %w", err)
		}
		return fmt.Errorf("authorization response must contain a single JSON value")
	}

	debug.Fprintf(os.Stderr, "[Auth] Send %s response %d\n", url, resp.StatusCode)

	return response.filter(resp.StatusCode)
}

type PreReceiveRequest struct {
	ac             *AuthContext `json:"-"`
	Pwn            string       `json:"pwn"`
	AppSession     string       `json:"app_session,omitempty"`
	Branches       []string     `json:"branches"`
	Tags           []string     `json:"tags"`
	UserId         int          `json:"user_id,omitempty"`
	KeyId          int          `json:"key_id,omitempty"`
	DeleteBranches []string     `json:"delete_branches"`
	CreateBranches []string     `json:"create_branches"`
	DeleteTags     []string     `json:"delete_tags"`
	CreateTags     []string     `json:"create_tags"`
	Protocol       string       `json:"protocol,omitempty"`
}

func NewPreReceiveRequest(hc *hookcontext.HookContext, ac *AuthContext) *PreReceiveRequest {
	return &PreReceiveRequest{
		ac:             ac,
		Branches:       hc.Branches(),
		DeleteBranches: hc.DeleteBranches(),
		CreateBranches: hc.CreateBranches(),
		DeleteTags:     hc.DeleteTags(),
		CreateTags:     hc.CreateTags(),
		Tags:           hc.Tags(),
		Pwn:            hc.PathWithNamespace,
		UserId:         hc.UserId,
		KeyId:          hc.KeyId,
		AppSession:     hc.AppSession,
		Protocol:       hc.Protocol,
	}
}

func (prr *PreReceiveRequest) Auth() (*PreReceiveResult, error) {
	urlPath := "/api/v1/internal/authorize/hook"
	result := &PreReceiveResult{}
	if err := prr.ac.SendAuth("POST", urlPath, prr, result); err != nil {
		return nil, err
	}
	return result, nil
}

func newRequest(method string, url string, ua string, body io.Reader) (*http.Request, error) {
	req, err := http.NewRequest(method, url, body)
	if err != nil {
		return nil, err
	}
	req.Header.Add("Content-Type", "application/json")
	req.Header.Set("User-Agent", ua)
	return req, nil
}

type UpdateRequest struct {
	ac          *AuthContext `json:"-"`
	Pwn         string       `json:"pwn"`
	AppSession  string       `json:"app_session,omitempty"`
	UserId      int          `json:"user_id,omitempty"`
	KeyId       int          `json:"key_id,omitempty"`
	Branch      string       `json:"branch,omitempty"`
	StorageName string       `json:"storage_name,omitempty"`
}

func NewUpdateRequest(hc *hookcontext.HookContext, ac *AuthContext) *UpdateRequest {
	var branch string
	branches := hc.Branches()
	if len(branches) == 1 {
		branch = branches[0]
	}
	return &UpdateRequest{
		ac:          ac,
		Pwn:         hc.PathWithNamespace,
		AppSession:  hc.AppSession,
		UserId:      hc.UserId,
		KeyId:       hc.KeyId,
		Branch:      branch,
		StorageName: hc.StorageName,
	}
}

func (ur *UpdateRequest) Auth() (*UpdateResult, error) {
	urlPath := "/api/v1/internal/authorize/hkupdate"

	result := &UpdateResult{}
	if err := ur.ac.SendAuth("POST", urlPath, ur, result); err != nil {
		return nil, err
	}

	return result, nil
}
