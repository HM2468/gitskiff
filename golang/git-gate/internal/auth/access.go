package auth

import (
	"bytes"
	"context"
	"crypto/sha1"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net/http"
	"os"
	"strings"
	"time"

	internalauth "gitskiff.dev/internalauth"

	"gitgate/internal/gate"
	"gitgate/internal/logging"
)

// AccessContext is a request being authorized against the auth
// server. Its JSON encoding is the wire format of the internal
// authorize API.
type AccessContext struct {
	AuthServer     string         `json:"-"`
	Operate        string         `json:"-"`
	UA             string         `json:"-"`
	Session        string         `json:"-"`
	Cookie         string         `json:"-"`
	LogMsg         logging.LogMsg `json:"-"`
	ErrWrapper     *Wrapper       `json:"-"` // sanitizes err messages for clients
	AcceptLanguage string         `json:"-"` // Accept-Language
	CMD            int            `json:"cmd,omitempty"`
	IsInfo         bool           `json:"is_info"`
	InternalToken  string         `json:"-"` // signed via internalauth headers, not sent in the body
	Username       string         `json:"username,omitempty"`
	Password       string         `json:"password,omitempty"`
	PathNode       string         `json:"pwn,omitempty"`    // user/repo
	Action         string         `json:"action,omitempty"` // download_code push_code
	IPOriginal     string         `json:"src,omitempty"`
	Source         string         `json:"source,omitempty"`
	KeyId          int64          `json:"kid,omitempty"`
	ClientHost     string         `json:"client_host,omitempty"` // domain used by the client

	// raw access
	Referer         string `json:"referer,omitempty"`
	RefWithPath     string `json:"ref_with_path,omitempty"`
	ClientUserAgent string `json:"client_user_agent,omitempty"`
	AccessToken     string `json:"access_token,omitempty"`
}

// AccessResult is the auth server's response to an authorize request.
type AccessResult struct {
	Result                   int      `json:"result"`
	UID                      int      `json:"uid,omitempty"`
	Address                  string   `json:"address"`
	Path                     string   `json:"path"` // repository absolute path
	ProjectID                int      `json:"rid"`
	GlRepository             string   `json:"gl_repository,omitempty"`
	RawIsPublic              bool     `json:"is_public"`
	RawIsVisible             bool     `json:"is_visible"`
	Href                     string   `json:"href"`
	Ref                      string   `json:"ref"`
	FilePath                 string   `json:"file_path"`
	Message                  string   `json:"message,omitempty"`
	DenyNonFastForwards      bool     `json:"dnffs"`
	PushChecks               bool     `json:"push_checks,omitempty"` // update hook push checks enabled
	Writing                  bool     `json:"writing,omitempty"`     // read/write split: being written?
	Super                    bool     `json:"su,omitempty"`          // super user
	Emails                   string   `json:"emails,omitempty"`      // block email exposure
	IsReadOnlyFeatureEnabled bool     `json:"roa,omitempty"`         // enable dir readonly feature
	HiddenRefs               []string `json:"hidden_refs,omitempty"`
	IsPrivate                bool     `json:"is_private,omitempty"`
}

// ParseAuth extracts client-identifying headers from an HTTP request:
// user agent, language, client IP (X-Forwarded-For), cookie, referer
// and Basic-auth credentials.
// X-Forwarded-For reference:
// https://developer.mozilla.org/en-US/docs/Web/HTTP/Headers/X-Forwarded-For
func (ac *AccessContext) ParseAuth(r *http.Request) {
	ac.ClientUserAgent = r.UserAgent()
	ac.AcceptLanguage = r.Header.Get("Accept-Language")

	// client ip
	s := r.Header.Get("X-Forwarded-For")
	if len(s) > 0 {
		svv := gate.StrSplitSkipEmpty(s, ',', 4)
		if len(svv) > 0 {
			ac.IPOriginal = svv[0]
		}
	}

	// cookie, only raw
	cookie := r.Header.Get("Cookie")
	if len(cookie) != 0 {
		ac.Cookie = cookie
	}

	referer := r.Header.Get("Referer")
	if len(referer) != 0 {
		ac.Referer = referer
	}

	// username and password, only git
	cred := r.Header.Get("Authorization")
	if !strings.HasPrefix(cred, BASIC_PREFIX) {
		return
	}
	c, err := base64.StdEncoding.DecodeString(cred[len(BASIC_PREFIX):])
	if err != nil {
		return
	}
	i := bytes.IndexByte(c, ':')
	if i != -1 {
		ac.Username = string(c[:i])
		ac.Password = string(c[i+1:])
	}
}

// ParseLogMsg fills the LogMsg used for access/error logging.
func (ac *AccessContext) ParseLogMsg(r *http.Request, accessType string) {
	ac.LogMsg = logging.LogMsg{
		ClientIP:   ac.IPOriginal,
		AccessType: accessType,
		Operate:    ac.Operate,
		Pwn:        ac.PathNode,
		Session:    ac.Session,
		BeginTime:  time.Now(),
		UrlPath:    r.URL.Path,
		ClientHost: ac.ClientHost,
		UserAgent:  r.UserAgent(),
	}
}

// postAuthorize POSTs this AccessContext to the given auth server
// endpoint and decodes the AccessResult. Transport errors are retried
// up to three times.
func (ac *AccessContext) postAuthorize(url string) (*AccessResult, error) {
	var res *http.Response
	var errReq error
	retryCount := 3

	var buf bytes.Buffer
	if err := json.NewEncoder(&buf).Encode(ac); err != nil {
		return nil, ErrEncodeAuthReq
	}
	body := buf.Bytes()

	for retry := 0; retry < retryCount; retry++ {
		req, err := newRequest("POST", url, ac.UA, bytes.NewReader(body))
		if err != nil {
			return nil, ErrBuildAuthReq
		}
		// Sign fresh per attempt: a retried request is a new request on
		// the wire, and reusing a nonce would make the auth server
		// reject a legitimate retry as a replay if the prior attempt's
		// request actually reached it but its response was lost.
		internalauth.SignRequest(req, ac.InternalToken, body)
		req.Header.Set("X-Forwarded-For", ac.IPOriginal)
		req.Header.Set("Cookie", ac.Cookie)
		if len(ac.AcceptLanguage) > 0 {
			req.Header.Set("Accept-Language", ac.AcceptLanguage)
		}

		res, errReq = httpClient.Do(req)
		if errReq == nil {
			break
		}

		if retry < retryCount-1 {
			time.Sleep(500 * time.Millisecond)
		}
	}
	if errReq != nil {
		return nil, errReq
	}
	defer res.Body.Close()

	var ar AccessResult
	if err := json.NewDecoder(res.Body).Decode(&ar); err != nil {
		return nil, ErrDecodeAuthRes
	}

	return &ar, nil
}

// Auth authorizes the request against the access API and maps the
// result onto an HTTP status code.
func (ac *AccessContext) Auth() (*AccessResult, int, error) {
	url := gate.StrCat(strings.TrimSuffix(ac.AuthServer, "/"), ACCESS_SUFFIX)
	ar, err := ac.postAuthorize(url)
	if err != nil {
		statusCode := http.StatusInternalServerError
		if os.IsTimeout(err) {
			statusCode = http.StatusRequestTimeout
		}
		return nil, statusCode, err
	}
	return ar.filter(ac.Username)
}

// AuthRaw authorizes a raw file request against the raw API.
func (ac *AccessContext) AuthRaw() (*AccessResult, int, error) {
	url := gate.StrCat(strings.TrimSuffix(ac.AuthServer, "/"), RAW_SUFFIX)
	ar, err := ac.postAuthorize(url)
	if err != nil {
		return nil, http.StatusInternalServerError, err
	}
	return ar.filter(ac.Username)
}

func (ac *AccessContext) IsPull() bool {
	return ac.Action == ACTION_DOWNLOAD
}

func (ac *AccessContext) IsAnonymous() bool {
	return ac.IsHttp() && len(ac.Username) == 0
}

func (ac *AccessContext) IsHttp() bool {
	return ac.KeyId == 0
}

func (ac *AccessContext) isCacheable() bool {
	return ac.IsPull() && ac.IsHttp()
}

func (ac *AccessContext) authCachePrivateSubKey() string {
	h := sha1.New()
	h.Write([]byte(ac.Username + ":" + ac.Password))
	return hex.EncodeToString(h.Sum(nil))
}

func (ac *AccessContext) authCacheContent(rdb RedisClient) (string, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 1*time.Second)
	defer cancel()

	if ac.IsAnonymous() {
		cacheKey := CACHE_KEY_PREFIX + ac.PathNode
		return rdb.Get(ctx, cacheKey).Result()
	}

	cacheKey := CACHE_PRIVATE_KEY_PREFIX + ac.PathNode
	cacheSubKey := ac.authCachePrivateSubKey()
	return rdb.HGet(ctx, cacheKey, cacheSubKey).Result()
}

// AuthWithCache authorizes an HTTP pull request, first consulting the
// optional Redis auth cache and falling back to Auth on any miss or
// error.
func (ac *AccessContext) AuthWithCache(rdb RedisClient) (*AccessResult, int, error) {
	if !ac.isCacheable() {
		return ac.Auth()
	}

	result, cacheErr := ac.authCacheContent(rdb)
	if cacheErr != nil {
		return ac.Auth()
	}

	cached := &AccessResult{}
	if err := json.Unmarshal([]byte(result), cached); err != nil {
		return ac.Auth()
	}

	return cached.filter(ac.Username)
}

// filter maps the auth server's result code onto an HTTP status code.
func (ar *AccessResult) filter(username string) (*AccessResult, int, error) {
	if ar.Result == 0 {
		if len(ar.Path) == 0 {
			return nil, http.StatusInternalServerError, ErrIncorrectAuthorizationResult
		}
		return ar, http.StatusOK, nil
	}

	if ar.Result == NeedRedirect {
		return ar, http.StatusMovedPermanently, nil
	}

	status := http.StatusForbidden
	switch ar.Result {
	case NotFound:
		status = http.StatusNotFound
	case Unauthorized:
		status = http.StatusUnauthorized
		if len(username) != 0 {
			ar.Message = gate.StrCat(username, ": ", ar.Message)
		}
	case InternalError:
		status = http.StatusInternalServerError
	case RouteError:
		status = http.StatusNotFound
	case BadRequest:
		status = http.StatusBadRequest
	case ProjectBlocked:
		status = http.StatusLocked
	case ProjectInvisible:
		status = http.StatusUnavailableForLegalReasons
	case AccessDenied:
	case AuthError:
	case MethodNotAllowed:
	case RepoIsBlocked:
	case RepoIsGcing:
	case QuotaLimit:
	case EnterprisePolicyBlock:
	default:
	}
	return nil, status, errors.New(ar.Message)
}

// ParseAuthServerFromEnv expands environment variables in an
// auth_server config value and errors out if the result is empty.
func ParseAuthServerFromEnv(authServer string) (string, error) {
	authFromEnv := os.ExpandEnv(authServer)
	if len(authFromEnv) == 0 {
		return "", errors.New("Missing Env: " + authServer)
	}
	return authFromEnv, nil
}
