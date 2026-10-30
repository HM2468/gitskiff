package auth

import (
	"encoding/json"
	"net/http"
	"net/url"
	"strconv"

	internalauth "gitskiff.dev/internalauth"

	"gitgate/internal/gate"
	"github.com/gliderlabs/ssh"
	gossh "golang.org/x/crypto/ssh"
)

// PublicKeyContext resolves an SSH public key against the auth
// server's internal key endpoints.
type PublicKeyContext struct {
	AuthServer    string
	UA            string
	InternalToken string
	Fingerprint   string
}

// PublicKey is the auth server's record for an SSH public key.
type PublicKey struct {
	Username    string `json:"name,omitempty"`
	RawUsername string `json:"username,omitempty"`
	Key         string `json:"key,omitempty"`
	UID         int64  `json:"uid,omitempty"`
	ID          int64  `json:"id"`
	Type        int    `json:"type,omitempty"`    // type 1 deploy key
	Expired     bool   `json:"expired,omitempty"` // is the key expired?
}

// DecodePublicKey builds a PublicKeyContext from a presented SSH key.
func DecodePublicKey(authServer, ua, internalToken string, key ssh.PublicKey) *PublicKeyContext {
	return &PublicKeyContext{
		AuthServer:    authServer,
		UA:            ua,
		InternalToken: internalToken,
		Fingerprint:   gossh.FingerprintSHA256(key),
	}
}

// AuthKey looks up the public key by fingerprint via the
// authorized_keys endpoint.
func (pkc *PublicKeyContext) AuthKey() (*PublicKey, error) {
	queryString := url.Values{}
	queryString.Add("fingerprint", pkc.Fingerprint)
	url := gate.StrCat(pkc.AuthServer, "/api/v1/internal/authorized_keys?", queryString.Encode())
	req, err := newRequest("GET", url, pkc.UA, nil)
	if err != nil {
		return nil, err
	}
	internalauth.SignRequest(req, pkc.InternalToken, nil)
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode == 404 {
		return nil, ErrPublicKeyNotFound
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 399 {
		return nil, ErrRequestAuth
	}
	var pk PublicKey
	if err := json.NewDecoder(resp.Body).Decode(&pk); err != nil {
		return nil, err
	}
	return &pk, nil
}

// DiscoverEx resolves an SSH key id to the owning user via the
// discover endpoint.
func (ac *AccessContext) DiscoverEx(kid int64) (*PublicKey, error) {
	queryString := url.Values{}
	queryString.Add("kid", strconv.FormatInt(kid, 10))
	u := gate.StrCat(ac.AuthServer, "/api/v1/internal/discover?", queryString.Encode())
	req, err := newRequest("GET", u, ac.UA, nil)
	if err != nil {
		return nil, err
	}
	internalauth.SignRequest(req, ac.InternalToken, nil)
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, ErrPublicKeyNotFound
	}
	var pk PublicKey
	if err := json.NewDecoder(resp.Body).Decode(&pk); err != nil {
		return nil, err
	}
	return &pk, nil
}
